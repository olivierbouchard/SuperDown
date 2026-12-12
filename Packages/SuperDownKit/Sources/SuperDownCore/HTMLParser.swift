import Foundation

/// Un nœud du HTML collé : un élément (nom en minuscules, attributs, enfants), un texte (entités décodées) ou un
/// commentaire conditionnel de Word (`<![if !supportLists]>`, gardé pour retrouver les puces de ses listes).
public final class HTMLNode {
    public enum Kind: Sendable { case element, text, comment }

    public let kind: Kind
    public let name: String
    public var attributes: [String: String]
    public var text: String
    public var children: [HTMLNode] = []
    /// L'élément contient un bloc (paragraphe, liste…) : calculé une fois après l'analyse (`HTMLParser.parse`).
    public internal(set) var containsBlock = false

    init(element name: String, attributes: [String: String] = [:]) {
        kind = .element
        self.name = name
        self.attributes = attributes
        text = ""
    }

    init(text: String) {
        kind = .text
        name = ""
        attributes = [:]
        self.text = text
    }

    init(comment: String) {
        kind = .comment
        name = ""
        attributes = [:]
        text = comment
    }

    /// Libéré sans récursion : un HTML imbriqué sur des milliers de niveaux ne fait pas déborder la pile.
    deinit {
        guard !children.isEmpty else { return }
        var pending = children
        children.removeAll()
        while let node = pending.popLast() {
            pending.append(contentsOf: node.children)
            node.children.removeAll()
        }
    }

    public subscript(attribute: String) -> String? { attributes[attribute] }

    /// Pour construire un arbre ailleurs (le RTF, `RichPasteReading`) ; `updateBlocks()` une fois fini.
    public static func element(_ name: String) -> HTMLNode { HTMLNode(element: name) }
    public static func textNode(_ text: String) -> HTMLNode { HTMLNode(text: text) }
    public func updateBlocks() { HTMLParser.markBlocks(self) }

    /// Le texte de tous les descendants, tel quel (sans récursion).
    public var textContent: String {
        var out = ""
        var todo: [HTMLNode] = [self]
        while let n = todo.popLast() {
            switch n.kind {
            case .text: out += n.text
            case .comment: break
            case .element: todo.append(contentsOf: n.children.reversed())
            }
        }
        return out
    }
}

/// Analyseur HTML tolérant, écrit pour le presse-papiers : le HTML de Safari, Chrome, Notion, Google Docs ou Word
/// n'est pas du XML valide (balises jamais fermées, `<p>` dans `<b>`, attributs sans guillemets, commentaires
/// conditionnels de Word). Pas de WebKit ni de `NSAttributedString(html:)` : lents, sur le fil principal, gourmands.
/// On garde ce qu'il faut pour en tirer du markdown (`RichPaste`) : les éléments, leurs attributs, le texte.
public enum HTMLParser {
    /// Les éléments qui n'ont jamais d'enfants.
    static let voidElements: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta",
                                            "param", "source", "track", "wbr", "basefont", "frame", "keygen"]
    /// Les éléments dont le contenu n'est pas du HTML : on saute jusqu'à leur balise de fin.
    static let rawTextElements: Set<String> = ["script", "style", "title", "textarea", "xmp", "noscript", "template",
                                               "iframe", "noembed", "noframes"]
    /// Les éléments de bloc : un `<p>` ouvert se ferme devant eux.
    public static let blockElements: Set<String> = [
        "address", "article", "aside", "blockquote", "center", "dd", "details", "dialog", "dir", "div", "dl", "dt",
        "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hgroup",
        "hr", "li", "main", "menu", "nav", "ol", "p", "pre", "section", "summary", "table", "tbody", "thead", "tfoot",
        "tr", "td", "th", "caption", "ul", "body", "html", "listing", "plaintext",
    ]

    public static func parse(_ html: String) -> HTMLNode {
        var builder = TreeBuilder()
        let bytes = Array(html.utf8)
        let n = bytes.count
        var i = 0
        var textStart = 0

        func flushText(_ end: Int) {
            if end > textStart { builder.text(decodeEntities(bytes[textStart..<end])) }
        }

        while i < n {
            guard bytes[i] == 0x3C, i + 1 < n else { i += 1; continue }   // <
            let c = bytes[i + 1]
            if c == 0x21 {                                                // <!
                flushText(i)
                if i + 3 < n, bytes[i + 2] == 0x2D, bytes[i + 3] == 0x2D {  // <!--
                    let end = find(bytes, [0x2D, 0x2D, 0x3E], from: i + 4) ?? n
                    keepConditional(bytes[(i + 4)..<min(end, n)], &builder)
                    i = min(end + 3, n)
                } else {
                    let end = find(bytes, [0x3E], from: i + 2) ?? n
                    keepConditional(bytes[(i + 2)..<min(end, n)], &builder)
                    i = min(end + 1, n)
                }
                textStart = i
            } else if c == 0x3F {                                         // <?xml … ?>
                flushText(i)
                i = min((find(bytes, [0x3E], from: i + 2) ?? n) + 1, n)
                textStart = i
            } else if c == 0x2F {                                         // </
                flushText(i)
                let end = find(bytes, [0x3E], from: i + 2) ?? n
                if i + 2 < n, isLetter(bytes[i + 2]) {
                    var j = i + 2
                    while j < end, isNameByte(bytes[j]) { j += 1 }
                    builder.end(lowercasedName(bytes[(i + 2)..<j]))
                }
                i = min(end + 1, n)
                textStart = i
            } else if isLetter(c) {
                flushText(i)
                var tag = StartTag()
                i = parseStartTag(bytes, from: i + 1, into: &tag)
                builder.start(tag.name, tag.attributes, selfClosing: tag.selfClosing)
                if rawTextElements.contains(tag.name), !tag.selfClosing {
                    // Contenu sauté (script, style…) : rien n'en sort, la balise de fin ferme l'élément.
                    let close = Array("</\(tag.name)".utf8)
                    i = findCaseInsensitive(bytes, close, from: i) ?? n
                }
                textStart = i
            } else {
                i += 1   // un « < » seul est du texte
            }
        }
        flushText(n)
        let root = builder.finish()
        markBlocks(root)
        return root
    }

    // MARK: Balises

    struct StartTag {
        var name = ""
        var attributes: [String: String] = [:]
        var selfClosing = false
    }

    /// Lit `nom attr="v" attr2=v attr3 />` à partir du nom ; rend la position après `>`.
    static func parseStartTag(_ b: [UInt8], from start: Int, into tag: inout StartTag) -> Int {
        let n = b.count
        var i = start
        while i < n, isNameByte(b[i]) { i += 1 }
        tag.name = lowercasedName(b[start..<i])
        while i < n {
            while i < n, isSpace(b[i]) { i += 1 }
            guard i < n else { break }
            if b[i] == 0x3E { return i + 1 }
            if b[i] == 0x2F {
                if i + 1 < n, b[i + 1] == 0x3E { tag.selfClosing = true; return i + 2 }
                i += 1
                continue
            }
            let nameStart = i
            while i < n, !isSpace(b[i]), b[i] != 0x3D, b[i] != 0x3E, !(b[i] == 0x2F && i + 1 < n && b[i + 1] == 0x3E) { i += 1 }
            let name = lowercasedName(b[nameStart..<i])
            while i < n, isSpace(b[i]) { i += 1 }
            var value = ""
            if i < n, b[i] == 0x3D {
                i += 1
                while i < n, isSpace(b[i]) { i += 1 }
                if i < n, b[i] == 0x22 || b[i] == 0x27 {
                    let quote = b[i]
                    let end = find(b, [quote], from: i + 1) ?? n
                    value = decodeEntities(b[(i + 1)..<end])
                    i = min(end + 1, n)
                } else {
                    let vs = i
                    while i < n, !isSpace(b[i]), b[i] != 0x3E { i += 1 }
                    value = decodeEntities(b[vs..<i])
                }
            }
            if !name.isEmpty, tag.attributes[name] == nil { tag.attributes[name] = value }
        }
        return n
    }

    /// Les commentaires conditionnels de Word (`[if !supportLists]`, `[endif]`) restent : ils encadrent la puce
    /// écrite d'un élément de liste. Les autres commentaires disparaissent.
    static func keepConditional(_ content: ArraySlice<UInt8>, _ builder: inout TreeBuilder) {
        guard content.first == 0x5B else { return }   // [
        let s = String(decoding: content, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        if s.lowercased().hasPrefix("[if !supportlists]") { builder.comment("[if !supportLists]") }
        else if s.lowercased().hasPrefix("[endif]") { builder.comment("[endif]") }
    }

    // MARK: Arbre

    /// Construit l'arbre en réparant les fautes courantes, comme un navigateur (en plus simple).
    struct TreeBuilder {
        let root = HTMLNode(element: "#root")
        var stack: [HTMLNode]

        init() { stack = [root] }

        mutating func text(_ s: String) {
            guard !s.isEmpty else { return }
            let top = stack[stack.count - 1]
            if let last = top.children.last, last.kind == .text { last.text += s } else { top.children.append(HTMLNode(text: s)) }
        }

        mutating func comment(_ s: String) {
            stack[stack.count - 1].children.append(HTMLNode(comment: s))
        }

        /// Ferme l'élément `name` s'il est ouvert avant l'une des `limits`.
        mutating func close(_ names: Set<String>, before limits: Set<String>) {
            var k = stack.count - 1
            while k > 0 {
                let name = stack[k].name
                if names.contains(name) {
                    stack.removeLast(stack.count - k)
                    return
                }
                if limits.contains(name) { return }
                k -= 1
            }
        }

        mutating func start(_ name: String, _ attributes: [String: String], selfClosing: Bool) {
            if HTMLParser.blockElements.contains(name) {
                close(["p"], before: ["td", "th", "table", "caption", "button", "li", "blockquote", "#root"])
            }
            switch name {
            case "li": close(["li"], before: ["ul", "ol", "menu", "dir", "table", "#root"])
            case "dt", "dd": close(["dt", "dd"], before: ["dl", "table", "#root"])
            case "tr": close(["tr"], before: ["table", "tbody", "thead", "tfoot", "#root"])
            case "td", "th": close(["td", "th"], before: ["tr", "table", "#root"])
            case "thead", "tbody", "tfoot": close(["thead", "tbody", "tfoot"], before: ["table", "#root"])
            case "h1", "h2", "h3", "h4", "h5", "h6":
                if ["h1", "h2", "h3", "h4", "h5", "h6"].contains(stack[stack.count - 1].name) { stack.removeLast() }
            case "a": close(["a"], before: ["td", "th", "table", "#root"])
            default: break
            }
            let node = HTMLNode(element: name, attributes: attributes)
            stack[stack.count - 1].children.append(node)
            if !selfClosing, !HTMLParser.voidElements.contains(name) { stack.append(node) }
        }

        mutating func end(_ name: String) {
            if name == "br" {
                start("br", [:], selfClosing: true)
                return
            }
            var k = stack.count - 1
            while k > 0 {
                if stack[k].name == name {
                    stack.removeLast(stack.count - k)
                    return
                }
                k -= 1
            }
        }

        func finish() -> HTMLNode { root }
    }

    /// Marque chaque élément qui contient un bloc (sans récursion profonde : un HTML très imbriqué ne fait pas
    /// déborder la pile).
    static func markBlocks(_ root: HTMLNode) {
        var order: [HTMLNode] = []
        var todo = [root]
        while let node = todo.popLast() {
            guard node.kind == .element else { continue }
            order.append(node)
            todo.append(contentsOf: node.children)
        }
        for node in order.reversed() {
            node.containsBlock = node.children.contains { $0.kind == .element && (blockElements.contains($0.name) || $0.containsBlock) }
        }
    }

    // MARK: Octets

    static func isLetter(_ c: UInt8) -> Bool { (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) }
    static func isSpace(_ c: UInt8) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C }
    static func isNameByte(_ c: UInt8) -> Bool { !isSpace(c) && c != 0x3E && c != 0x2F && c != 0x3D && c != 0x3C }

    static func lowercasedName(_ s: ArraySlice<UInt8>) -> String {
        String(decoding: s.map { $0 >= 0x41 && $0 <= 0x5A ? $0 + 0x20 : $0 }, as: UTF8.self)
    }

    static func find(_ b: [UInt8], _ pattern: [UInt8], from start: Int) -> Int? {
        let n = b.count, m = pattern.count
        guard m > 0, start <= n - m else { return nil }
        var i = start
        while i <= n - m {
            if b[i] == pattern[0] {
                var k = 1
                while k < m, b[i + k] == pattern[k] { k += 1 }
                if k == m { return i }
            }
            i += 1
        }
        return nil
    }

    static func findCaseInsensitive(_ b: [UInt8], _ pattern: [UInt8], from start: Int) -> Int? {
        let n = b.count, m = pattern.count
        guard m > 0, start <= n - m else { return nil }
        func lower(_ c: UInt8) -> UInt8 { c >= 0x41 && c <= 0x5A ? c + 0x20 : c }
        var i = start
        while i <= n - m {
            if b[i] == pattern[0] {
                var k = 1
                while k < m, lower(b[i + k]) == pattern[k] { k += 1 }
                if k == m { return i }
            }
            i += 1
        }
        return nil
    }

    // MARK: Entités

    /// Décode `&amp;`, `&#233;`, `&#xE9;` et les entités nommées courantes ; une entité inconnue reste telle quelle.
    static func decodeEntities(_ s: ArraySlice<UInt8>) -> String {
        guard s.contains(0x26) else { return String(decoding: s, as: UTF8.self) }
        var out = [UInt8]()
        out.reserveCapacity(s.count)
        var i = s.startIndex
        let end = s.endIndex
        while i < end {
            let c = s[i]
            guard c == 0x26 else { out.append(c); i += 1; continue }
            var j = i + 1
            while j < end, j - i <= 32, s[j] != 0x3B, s[j] != 0x26, !isSpace(s[j]), s[j] != 0x3C { j += 1 }
            let hasSemicolon = j < end && s[j] == 0x3B
            let body = String(decoding: s[(i + 1)..<j], as: UTF8.self)
            var decoded: String?
            if body.hasPrefix("#") {
                let digits = body.dropFirst()
                let value = digits.first == "x" || digits.first == "X" ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                if let value, let scalar = Unicode.Scalar(value == 0 ? 0xFFFD : value) {
                    decoded = String(Character(scalar))
                }
            } else {
                decoded = namedEntities[body]
            }
            if let decoded, hasSemicolon || body.hasPrefix("#") || ["amp", "lt", "gt", "quot", "nbsp"].contains(body) {
                out.append(contentsOf: Array(decoded.utf8))
                i = hasSemicolon ? j + 1 : j
            } else {
                out.append(c)
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "ensp": "\u{2002}",
        "emsp": "\u{2003}", "thinsp": "\u{2009}", "zwnj": "\u{200C}", "zwj": "\u{200D}", "shy": "\u{AD}",
        "copy": "©", "reg": "®", "trade": "™", "hellip": "…", "mdash": "—", "ndash": "–", "minus": "−",
        "lsquo": "‘", "rsquo": "’", "sbquo": "‚", "ldquo": "“", "rdquo": "”", "bdquo": "„", "laquo": "«",
        "raquo": "»", "lsaquo": "‹", "rsaquo": "›", "bull": "•", "middot": "·", "euro": "€", "pound": "£",
        "yen": "¥", "cent": "¢", "deg": "°", "times": "×", "divide": "÷", "plusmn": "±", "para": "¶",
        "sect": "§", "dagger": "†", "Dagger": "‡", "permil": "‰", "prime": "′", "Prime": "″", "larr": "←",
        "rarr": "→", "uarr": "↑", "darr": "↓", "harr": "↔", "rArr": "⇒", "lArr": "⇐", "hArr": "⇔",
        "le": "≤", "ge": "≥", "ne": "≠", "asymp": "≈", "infin": "∞", "sup1": "¹", "sup2": "²", "sup3": "³",
        "frac12": "½", "frac14": "¼", "frac34": "¾", "iexcl": "¡", "iquest": "¿", "ordf": "ª", "ordm": "º",
        "micro": "µ", "not": "¬", "check": "✓", "star": "☆",
        "Agrave": "À", "Aacute": "Á", "Acirc": "Â", "Atilde": "Ã", "Auml": "Ä", "Aring": "Å", "AElig": "Æ",
        "Ccedil": "Ç", "Egrave": "È", "Eacute": "É", "Ecirc": "Ê", "Euml": "Ë", "Igrave": "Ì", "Iacute": "Í",
        "Icirc": "Î", "Iuml": "Ï", "Ntilde": "Ñ", "Ograve": "Ò", "Oacute": "Ó", "Ocirc": "Ô", "Otilde": "Õ",
        "Ouml": "Ö", "Oslash": "Ø", "Ugrave": "Ù", "Uacute": "Ú", "Ucirc": "Û", "Uuml": "Ü", "Yacute": "Ý",
        "szlig": "ß", "agrave": "à", "aacute": "á", "acirc": "â", "atilde": "ã", "auml": "ä", "aring": "å",
        "aelig": "æ", "ccedil": "ç", "egrave": "è", "eacute": "é", "ecirc": "ê", "euml": "ë", "igrave": "ì",
        "iacute": "í", "icirc": "î", "iuml": "ï", "ntilde": "ñ", "ograve": "ò", "oacute": "ó", "ocirc": "ô",
        "otilde": "õ", "ouml": "ö", "oslash": "ø", "ugrave": "ù", "uacute": "ú", "ucirc": "û", "uuml": "ü",
        "yacute": "ý", "yuml": "ÿ", "OElig": "Œ", "oelig": "œ", "Scaron": "Š", "scaron": "š", "Yuml": "Ÿ",
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "pi": "π", "sigma": "σ", "mu": "μ",
        "lambda": "λ", "omega": "ω", "Omega": "Ω", "Delta": "Δ",
    ]
}
