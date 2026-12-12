import Foundation

/// Coller du texte riche (Q152, audit MD-7) : le HTML du presse-papiers (Safari, Chrome, Notion, Google Docs, Word)
/// devient le markdown équivalent. Titres, gras, italique, barré, souligné, code, blocs de code, liens, images,
/// listes (imbriquées, numérotées, cases à cocher), citations, tableaux simples, séparateurs, paragraphes et `<br>`.
/// Le reste (styles, scripts, balises inconnues) donne son texte seul.
///
/// Le texte venu de la source est marqué « littéral » (`Fragment.literals`) : au collage, ses signes qui feraient
/// une mise en forme reçoivent une barre oblique, selon les règles d'échappement (Q98, `EditRules.pasteRich`).
public enum RichPaste {

    // MARK: Résultat

    /// Un morceau de markdown et les passages (UTF-16) qui viennent du texte de la source.
    public struct Fragment: Equatable, Sendable {
        public var text = ""
        public var literals: [NSRange] = []
        public var length = 0

        public init() {}

        public init(_ markup: String) { append(markup) }

        public var isEmpty: Bool { length == 0 }

        /// Du balisage markdown (`**`, `# `, `](url)`…), jamais protégé.
        public mutating func append(_ markup: String) {
            text += markup
            length += (markup as NSString).length
        }

        /// Du texte de la source : protégé au collage s'il ferait une mise en forme.
        public mutating func appendLiteral(_ s: String) {
            let n = (s as NSString).length
            guard n > 0 else { return }
            if let last = literals.last, last.upperBound == length {
                literals[literals.count - 1].length += n
            } else {
                literals.append(NSRange(location: length, length: n))
            }
            text += s
            length += n
        }

        /// Du texte de la source dont certains signes sont toujours protégés (`]` dans un texte de lien, `|` dans
        /// une cellule) : la barre oblique est du balisage, le signe reste littéral.
        mutating func appendLiteral(_ s: String, forcing signs: Set<Character>) {
            var run = ""
            for ch in s {
                if signs.contains(ch) {
                    appendLiteral(run)
                    run = ""
                    append("\\")
                    appendLiteral(String(ch))
                } else {
                    run.append(ch)
                }
            }
            appendLiteral(run)
        }

        public mutating func append(_ f: Fragment) {
            for r in f.literals {
                let shifted = NSRange(location: r.location + length, length: r.length)
                if let last = literals.last, last.upperBound == shifted.location {
                    literals[literals.count - 1].length += shifted.length
                } else {
                    literals.append(shifted)
                }
            }
            text += f.text
            length += f.length
        }

        func prepending(_ markup: String) -> Fragment {
            var f = Fragment(markup)
            f.append(self)
            return f
        }

        /// Le fragment sans ses `n` premiers caractères (UTF-16), qui sont du balisage.
        func droppingPrefix(_ n: Int) -> Fragment {
            guard n > 0 else { return self }
            var f = Fragment()
            f.text = (text as NSString).substring(from: n)
            f.length = length - n
            f.literals = literals.compactMap {
                let lo = max($0.location, n), hi = $0.upperBound
                return hi > lo ? NSRange(location: lo - n, length: hi - lo) : nil
            }
            return f
        }
    }

    /// Un bloc de markdown : ses lignes (sans fin de ligne) et la longueur de son début de bloc (`## `, `- [ ] `,
    /// `> `) sur la première ligne.
    public struct Block: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case paragraph, heading(Int), listItem, quote, code, table, rule }
        public var kind: Kind
        public var lines: [Fragment]
        public var prefixLength = 0
        /// Collé au bloc suivant sans ligne vide (éléments d'une même liste).
        public var tight = false
        /// Un espace au début de la première ligne, à la fin de la dernière, dans la source : retiré du bloc, remis
        /// quand le bloc se colle au milieu d'une ligne (« mot » puis espace copiés ensemble).
        public var leadingSpace = false
        public var trailingSpace = false

        /// La première ligne peut se fondre dans une ligne de texte existante (début de bloc retiré).
        var mergesInline: Bool {
            switch kind {
            case .paragraph, .heading, .listItem: return true
            default: return false
            }
        }
    }

    /// Le markdown des blocs, lignes séparées par `ending`, blocs par une ligne vide.
    public static func render(_ blocks: [Block], ending: String = "\n") -> Fragment {
        var out = Fragment()
        for (i, line) in flatten(blocks).enumerated() {
            if i > 0 { out.append(ending) }
            out.append(line)
        }
        return out
    }

    /// Les lignes des blocs, avec une ligne vide entre deux blocs qui ne se suivent pas de près.
    static func flatten(_ blocks: [Block]) -> [Fragment] {
        var lines: [Fragment] = []
        for (i, b) in blocks.enumerated() {
            if i > 0, !blocks[i - 1].tight { lines.append(Fragment()) }
            lines.append(contentsOf: b.lines)
        }
        return lines
    }

    // MARK: Entrées

    /// Le markdown d'un HTML, ou `nil` s'il faut coller le texte brut (HTML d'un éditeur de code, rien d'utile).
    public static func blocks(fromHTML html: String) -> [Block]? {
        let root = HTMLParser.parse(html)
        if looksLikeCodeEditor(root) { return nil }
        let blocks = Converter().blocks(of: root.children, Context())
        return blocks.isEmpty ? nil : blocks
    }

    /// Le markdown d'un arbre déjà construit (le RTF, `RichPasteReading`).
    public static func blocks(fromDocument root: HTMLNode) -> [Block] {
        Converter().blocks(of: root.children, Context())
    }

    /// Le HTML principal d'une archive web de Safari (`com.apple.webarchive`).
    public static func html(fromWebArchive data: Data) -> String? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let main = plist["WebMainResource"] as? [String: Any],
              let bytes = main["WebResourceData"] as? Data else { return nil }
        let encodingName = (main["WebResourceTextEncodingName"] as? String)?.lowercased() ?? "utf-8"
        if encodingName == "utf-8" || encodingName == "utf8" { return String(decoding: bytes, as: UTF8.self) }
        let cf = CFStringConvertIANACharSetNameToEncoding(encodingName as CFString)
        guard cf != kCFStringEncodingInvalidId else { return String(decoding: bytes, as: UTF8.self) }
        return String(data: bytes, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf)))
    }

    /// HTML copié d'un éditeur de code (VS Code, Xcode) : que des `<div>` et des `<span>` colorés, tout le texte en
    /// police à chasse fixe (`font-family`). On colle alors le texte brut. Un vrai `<pre>` ou `<code>` (exemple de
    /// code d'une page web, JetBrains) donne un bloc de code ou du code en ligne.
    public static func looksLikeCodeEditor(_ root: HTMLNode) -> Bool {
        let allowed: Set<String> = ["#root", "html", "body", "head", "meta", "style", "title", "link",
                                    "div", "span", "br", "font"]
        var sawText = false
        var todo: [(HTMLNode, Bool)] = [(root, false)]
        while let (node, mono) = todo.popLast() {
            switch node.kind {
            case .comment: continue
            case .text:
                if node.text.contains(where: { !$0.isWhitespace }) {
                    if !mono { return false }
                    sawText = true
                }
            case .element:
                guard allowed.contains(node.name) else { return false }
                if ["head", "style", "title", "meta", "link"].contains(node.name) { continue }
                let style = Style.css(node["style"])
                let family = (style["font-family"] ?? node["face"] ?? "").lowercased()
                let isMono = mono || Style.isMonospaceFamily(family)
                for child in node.children { todo.append((child, isMono)) }
            }
        }
        return sawText
    }

    // MARK: Mise en forme dans le texte

    /// Un fond de texte qui compte comme surlignage au collage : ni blanc ou presque (le fond de la page), ni
    /// foncé (le fond d'une page sombre) ; luminance perçue entre 0,35 et le blanc.
    public static func isHighlight(red r: Double, green g: Double, blue b: Double) -> Bool {
        guard min(r, g, b) < 0.95 else { return false }
        return 0.2126 * r + 0.7152 * g + 0.0722 * b >= 0.35
    }

    /// Les mises en forme d'un passage de texte.
    struct Style: Equatable {
        var bold = false
        var italic = false
        var strike = false
        var underline = false
        /// `<mark>` : le surlignage `==texte==` (Q152 5/11).
        var highlight = false
        var code = false
        var link: String?

        /// Les propriétés CSS d'un attribut `style`, noms et valeurs en minuscules.
        static func css(_ attribute: String?) -> [String: String] {
            guard let attribute, !attribute.isEmpty else { return [:] }
            var out: [String: String] = [:]
            for decl in attribute.split(separator: ";") {
                guard let colon = decl.firstIndex(of: ":") else { continue }
                let name = decl[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let value = decl[decl.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !name.isEmpty { out[name] = value }
            }
            return out
        }

        static let monospaceFamilies = ["monospace", "menlo", "monaco", "consolas", "courier", "sf mono", "sfmono",
                                        "source code", "fira code", "fira mono", "jetbrains mono", "roboto mono",
                                        "ubuntu mono", "dejavu sans mono", "andale mono", "lucida console", "cascadia",
                                        "ibm plex mono", "inconsolata", "hack"]

        static func isMonospaceFamily(_ family: String) -> Bool {
            !family.isEmpty && monospaceFamilies.contains { family.contains($0) }
        }

        /// La mise en forme dans l'élément `node`, à partir de celle de son parent.
        func applying(_ node: HTMLNode) -> Style {
            var s = self
            switch node.name {
            case "b", "strong": s.bold = true
            case "i", "em", "cite", "dfn", "var": s.italic = true
            case "s", "strike", "del": s.strike = true
            case "u", "ins": s.underline = true
            case "mark": s.highlight = true
            case "code", "kbd", "samp", "tt": s.code = true
            default: break
            }
            let css = Style.css(node["style"])
            if let w = css["font-weight"] {
                if w.hasPrefix("bold") { s.bold = true }
                else if w == "normal" || w == "lighter" { s.bold = false }
                else if let n = Int(w) { s.bold = n >= 600 }
            }
            if let f = css["font-style"] {
                if f.hasPrefix("italic") || f.hasPrefix("oblique") { s.italic = true } else if f == "normal" { s.italic = false }
            }
            for key in ["text-decoration", "text-decoration-line"] {
                guard let d = css[key] else { continue }
                if d.contains("line-through") { s.strike = true }
                if d.contains("underline") { s.underline = true }
            }
            // Le fond coloré d'un passage (Google Docs `background-color`, Word `background` et `mso-highlight`) :
            // un surlignage. Le fond d'un bloc (paragraphe, cellule, page) n'en est pas un.
            if Style.inlineElements.contains(node.name) {
                if let h = css["mso-highlight"] {
                    // Le surligneur de Word : toute couleur nommée sauf `none`.
                    if h != "none" && !h.isEmpty { s.highlight = true }
                } else {
                    for key in ["background-color", "background"] {
                        guard let value = css[key] else { continue }
                        if let colored = Style.isHighlightBackground(value) { s.highlight = colored; break }
                    }
                }
            }
            return s
        }

        static let inlineElements: Set<String> = ["span", "font", "b", "strong", "i", "em", "u", "s", "strike", "del",
                                                  "ins", "a", "mark", "sub", "sup", "small", "big", "cite"]

        /// Un fond CSS : vrai s'il surligne, faux s'il ne surligne pas (blanc, presque blanc, foncé comme le fond
        /// d'une page sombre que Chrome copie sur chaque passage), nil s'il ne dit rien (transparent, hérité,
        /// inconnu) et laisse donc voir celui du parent.
        static func isHighlightBackground(_ value: String) -> Bool? {
            let v = value.trimmingCharacters(in: .whitespaces)
            // `background: #ff0 url(…)` : la couleur est le premier mot (une fonction rgb(…) garde ses espaces).
            let color: String
            if let paren = v.firstIndex(of: "("), !v[..<paren].contains(" "), let close = v.firstIndex(of: ")") {
                color = String(v[...close])
            } else {
                color = String(v.split(separator: " ").first ?? "")
            }
            guard let (r, g, b, a) = rgba(color.replacingOccurrences(of: " ", with: "")), a > 0.05 else { return nil }
            return RichPaste.isHighlight(red: r, green: g, blue: b)
        }

        /// Une couleur CSS en composantes de 0 à 1 : `#rgb`, `#rrggbb`, `#rrggbbaa`, `rgb(…)`, `rgba(…)` ou un nom
        /// courant ; nil pour le reste.
        static func rgba(_ c: String) -> (Double, Double, Double, Double)? {
            if c.hasPrefix("#") {
                var hex = String(c.dropFirst())
                if hex.count == 3 || hex.count == 4 { hex = hex.map { "\($0)\($0)" }.joined() }
                guard hex.count == 6 || hex.count == 8, let n = UInt64(hex, radix: 16) else { return nil }
                let v = hex.count == 8 ? n : n << 8 | 0xFF
                return (Double(v >> 24 & 0xFF) / 255, Double(v >> 16 & 0xFF) / 255, Double(v >> 8 & 0xFF) / 255,
                        Double(v & 0xFF) / 255)
            }
            if c.hasPrefix("rgb"), let open = c.firstIndex(of: "("), c.hasSuffix(")") {
                let parts = c[c.index(after: open)..<c.index(before: c.endIndex)].split(separator: ",").map(String.init)
                guard parts.count == 3 || parts.count == 4 else { return nil }
                let rgb = parts.prefix(3).compactMap { Double($0) }.map { $0 / 255 }
                guard rgb.count == 3 else { return nil }
                let a = parts.count == 4 ? Double(parts[3]) ?? 1 : 1
                return (rgb[0], rgb[1], rgb[2], a)
            }
            return namedColors[c].flatMap { rgba($0) }
        }

        static let namedColors: [String: String] = [
            "white": "#ffffff", "black": "#000000", "yellow": "#ffff00", "lime": "#00ff00", "green": "#008000",
            "cyan": "#00ffff", "aqua": "#00ffff", "magenta": "#ff00ff", "fuchsia": "#ff00ff", "red": "#ff0000",
            "blue": "#0000ff", "orange": "#ffa500", "pink": "#ffc0cb", "gold": "#ffd700", "lightyellow": "#ffffe0",
            "lightgreen": "#90ee90", "lightblue": "#add8e6", "lightgray": "#d3d3d3", "lightgrey": "#d3d3d3",
            "silver": "#c0c0c0", "gray": "#808080", "grey": "#808080", "olive": "#808000", "teal": "#008080",
            "navy": "#000080", "maroon": "#800000", "purple": "#800080", "darkblue": "#00008b", "darkred": "#8b0000",
        ]
    }

    /// Un morceau d'une ligne de texte.
    enum Item {
        case text(String, Style)
        case image(alt: String, src: String, link: String?)
        case lineBreak
    }

    // MARK: Adresses

    /// Seuls `http`, `https` et `mailto` restent des liens (Q99, SEC-1) : `javascript:`, `data:`, `file:`, les
    /// autres schémas et les adresses relatives (sans page d'origine) donnent leur texte seul.
    public static func safeLinkURL(_ href: String?) -> String? {
        guard let raw = href?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let lower = raw.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:") else { return nil }
        return encodeURL(raw)
    }

    /// Une image n'est gardée que si elle vient du web (`http`, `https`) : son affichage suit le réglage Load Remote
    /// Images (Q100, Q115). `data:` (souvent énorme), `file:`, `cid:` ne sont pas gardés.
    public static func safeImageURL(_ src: String?) -> String? {
        guard let raw = src?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let lower = raw.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return nil }
        return encodeURL(raw)
    }

    /// Une adresse sûre dans `(…)` : espaces, parenthèses et chevrons encodés.
    static func encodeURL(_ s: String) -> String {
        var out = ""
        for ch in s {
            switch ch {
            case " ": out += "%20"
            case "(": out += "%28"
            case ")": out += "%29"
            case "<": out += "%3C"
            case ">": out += "%3E"
            case "\n", "\r", "\t": continue
            default: out.append(ch)
            }
        }
        return out
    }

    // MARK: Conversion

    struct Context {
        var style = Style()
        var inHeading = false
        /// Profondeur d'imbrication : au-delà de `maxDepth`, le texte seul (la pile du fil principal est limitée).
        var depth = 0
    }

    static let maxDepth = 48

    /// Les éléments dont rien ne sort.
    static let skipped: Set<String> = ["script", "style", "head", "title", "meta", "link", "noscript", "template",
                                       "svg", "math", "button", "select", "option", "iframe", "object", "embed",
                                       "canvas", "video", "audio", "map", "area", "textarea", "input", "base",
                                       "datalist", "source", "track", "param", "frame", "frameset", "noembed"]

    struct Converter {
        // MARK: Blocs

        func blocks(of nodes: [HTMLNode], _ ctx: Context) -> [Block] {
            var out: [Block] = []
            var inline: [HTMLNode] = []
            func flush() {
                if !inline.isEmpty { out += paragraphs(inline, ctx) }
                inline.removeAll()
            }
            var i = 0
            while i < nodes.count {
                let n = nodes[i]
                if msoListLevel(n) != nil {
                    flush()
                    var group: [HTMLNode] = []
                    while i < nodes.count {
                        let m = nodes[i]
                        if msoListLevel(m) != nil { group.append(m) }
                        else if !(m.kind == .text && m.text.allSatisfy(\.isWhitespace)) && m.kind != .comment { break }
                        i += 1
                    }
                    out += msoList(group, ctx)
                    continue
                }
                if n.kind == .element, HTMLParser.blockElements.contains(n.name) || n.containsBlock {
                    flush()
                    out += block(n, ctx)
                } else if n.kind != .comment {
                    inline.append(n)
                }
                i += 1
            }
            flush()
            return out
        }

        func block(_ n: HTMLNode, _ ctx: Context) -> [Block] {
            if skipped.contains(n.name) { return [] }
            var inner = ctx
            inner.style = ctx.style.applying(n)
            inner.depth += 1
            if inner.depth > maxDepth { return paragraphs([HTMLNode(text: n.textContent)], ctx) }
            switch n.name {
            case "h1", "h2", "h3", "h4", "h5", "h6":
                return heading(n, level: Int(String(n.name.dropFirst()))!, inner)
            case "ul", "ol", "menu", "dir":
                return list(n, ordered: n.name == "ol", inner)
            case "li":
                return listItem(n, marker: "- ", inner).map { [$0] } ?? []
            case "blockquote":
                let content = RichPaste.flatten(blocks(of: n.children, inner))
                guard !content.isEmpty else { return [] }
                return [Block(kind: .quote, lines: content.map { $0.isEmpty ? Fragment(">") : $0.prepending("> ") }, prefixLength: 2)]
            case "pre", "listing", "plaintext", "xmp":
                return codeBlock(n).map { [$0] } ?? []
            case "table":
                return table(n, inner)
            case "hr":
                return [Block(kind: .rule, lines: [Fragment("---")])]
            case "a":
                inner.style.link = safeLinkURL(n["href"])
                return blocks(of: n.children, inner)
            default:
                return blocks(of: n.children, inner)
            }
        }

        /// Des nœuds en ligne : un ou plusieurs paragraphes (deux `<br>` de suite coupent le paragraphe).
        func paragraphs(_ nodes: [HTMLNode], _ ctx: Context) -> [Block] {
            var items: [Item] = []
            for n in nodes { collect(n, ctx, into: &items) }
            var out: [Block] = []
            var current: [Fragment] = []
            var lead = false
            let lines = emitLines(items)
            for (i, line) in lines.enumerated() {
                if i == 0 { lead = line.lead }
                if line.text.isEmpty {
                    if !current.isEmpty { out.append(Block(kind: .paragraph, lines: current)) }
                    current = []
                } else {
                    current.append(line.text)
                }
            }
            if !current.isEmpty { out.append(Block(kind: .paragraph, lines: current)) }
            if !out.isEmpty {
                out[0].leadingSpace = lead && lines.first?.text.isEmpty == false
                out[out.count - 1].trailingSpace = lines.last?.trail == true && lines.last?.text.isEmpty == false
            }
            return out
        }

        func heading(_ n: HTMLNode, level: Int, _ ctx: Context) -> [Block] {
            var inner = ctx
            inner.inHeading = true
            var items: [Item] = []
            for c in n.children { collect(c, inner, into: &items) }
            let text = emit(items.map { if case .lineBreak = $0 { return .text(" ", Style()) } else { return $0 } })
            guard let line = text.first(where: { !$0.isEmpty }) else { return [] }
            let prefix = String(repeating: "#", count: level) + " "
            return [Block(kind: .heading(level), lines: [line.prepending(prefix)], prefixLength: (prefix as NSString).length)]
        }

        // MARK: Listes

        func list(_ n: HTMLNode, ordered: Bool, _ ctx: Context) -> [Block] {
            var items: [Block] = []
            var number = Int(n["start"] ?? "") ?? 1
            var lastWidth = 2
            for child in n.children {
                if child.kind == .text, child.text.allSatisfy(\.isWhitespace) { continue }
                if child.kind == .comment { continue }
                if child.kind == .element, ["ul", "ol", "menu", "dir"].contains(child.name) {
                    // Liste directement dans une liste (Google Docs) : elle appartient à l'élément précédent.
                    let nested = list(child, ordered: child.name == "ol", ctx)
                    if items.isEmpty { items += nested; continue }
                    items[items.count - 1].lines += RichPaste.flatten(nested).map(indent(lastWidth))
                    continue
                }
                let marker = ordered ? "\(number). " : "- "
                let node = child.kind == .element && child.name == "li" ? child : wrap(child)
                var inner = ctx
                inner.style = ctx.style.applying(node)
                if let item = listItem(node, marker: marker, inner) {
                    items.append(item)
                    lastWidth = (marker as NSString).length
                    number += 1
                }
            }
            for i in items.indices { items[i].tight = i < items.count - 1 }
            return items
        }

        func wrap(_ n: HTMLNode) -> HTMLNode {
            let li = HTMLNode(element: "li")
            li.children = [n]
            li.containsBlock = n.kind == .element && (HTMLParser.blockElements.contains(n.name) || n.containsBlock)
            return li
        }

        func indent(_ width: Int) -> (Fragment) -> Fragment {
            let pad = String(repeating: " ", count: width)
            return { $0.isEmpty ? $0 : $0.prepending(pad) }
        }

        /// Un élément de liste : `marker` devant la première ligne, ses autres lignes alignées sur son texte.
        func listItem(_ li: HTMLNode, marker: String, _ ctx: Context) -> Block? {
            var marker = marker
            var children = li.children
            if let checked = checkbox(in: li, removingFrom: &children) {
                marker = checked ? "- [x] " : "- [ ] "
            }
            var content = blocks(of: children, ctx)
            // Un titre dans un élément de liste devient son texte.
            for i in content.indices {
                if case .heading = content[i].kind {
                    content[i] = Block(kind: .paragraph, lines: [content[i].lines[0].droppingPrefix(content[i].prefixLength)])
                }
            }
            // Le texte puis sa sous-liste : sans ligne vide.
            for i in content.indices where i + 1 < content.count && content[i + 1].kind == .listItem { content[i].tight = true }
            guard !content.isEmpty else { return nil }
            let width = (marker.hasPrefix("- [") ? 2 : (marker as NSString).length)
            var lines: [Fragment] = []
            var rest = RichPaste.flatten(content)
            if content[0].kind == .paragraph {
                lines.append(rest.removeFirst().prepending(marker))
            } else {
                lines.append(Fragment(String(marker.dropLast())))
            }
            lines += rest.map(indent(width))
            return Block(kind: .listItem, lines: lines, prefixLength: (marker as NSString).length)
        }

        /// La case à cocher d'un élément de liste : `<input type="checkbox">` (GitHub), `role="checkbox"` et
        /// `aria-checked` (Google Docs), classe `checkbox-on` / `checkbox-off` (Notion). `nil` sans case.
        func checkbox(in li: HTMLNode, removingFrom children: inout [HTMLNode]) -> Bool? {
            if li["role"] == "checkbox" { return li["aria-checked"] == "true" }
            if let c = li["class"], c.contains("checked") || c.contains("task-list-item") {
                if let found = findCheckbox(li, removing: &children) { return found }
                if c.split(separator: " ").contains("checked") { return true }
            }
            return findCheckbox(li, removing: &children)
        }

        func findCheckbox(_ li: HTMLNode, removing children: inout [HTMLNode]) -> Bool? {
            // Seulement en tête de l'élément (avant tout texte).
            var todo = Array(children.prefix(3).reversed())
            var depth = 0
            while let n = todo.popLast(), depth < 12 {
                depth += 1
                if n.kind == .text {
                    if n.text.contains(where: { !$0.isWhitespace }) { return nil }
                    continue
                }
                guard n.kind == .element else { continue }
                if n.name == "input", n["type"]?.lowercased() == "checkbox" {
                    children.removeAll { $0 === n }
                    remove(n, from: children)
                    return n["checked"] != nil
                }
                if let cls = n["class"], cls.contains("checkbox") {
                    children.removeAll { $0 === n }
                    remove(n, from: children)
                    return cls.contains("checkbox-on") || cls.contains("checked") && !cls.contains("unchecked")
                }
                todo.append(contentsOf: n.children.prefix(3).reversed())
            }
            return nil
        }

        func remove(_ target: HTMLNode, from nodes: [HTMLNode], depth: Int = 0) {
            guard depth < 12 else { return }
            for n in nodes.prefix(3) where n.kind == .element {
                n.children.removeAll { $0 === target }
                remove(target, from: n.children, depth: depth + 1)
            }
        }

        // MARK: Listes de Word

        /// Un paragraphe de liste de Word (`style="mso-list:l0 level2 lfo1"`) : son niveau (1 en haut).
        func msoListLevel(_ n: HTMLNode) -> Int? {
            guard n.kind == .element, n.name == "p" || n.name.hasPrefix("h"),
                  let style = n["style"]?.lowercased(), let r = style.range(of: "mso-list:") else { return nil }
            let rest = style[r.upperBound...].prefix(40)
            guard !rest.trimmingCharacters(in: .whitespaces).hasPrefix("ignore") else { return nil }
            guard let lr = rest.range(of: "level") else { return 1 }
            let digits = rest[lr.upperBound...].prefix(while: \.isNumber)
            return max(1, Int(digits) ?? 1)
        }

        /// Les paragraphes de liste de Word : la puce écrite (entre `[if !supportLists]` et `[endif]`, ou dans un
        /// `mso-list:Ignore`) dit si la liste est numérotée ; elle est retirée du texte.
        func msoList(_ group: [HTMLNode], _ ctx: Context) -> [Block] {
            var items: [Block] = []
            var stack: [(level: Int, width: Int, number: Int)] = []
            for p in group {
                let level = msoListLevel(p) ?? 1
                var children = p.children
                let markerText = takeMsoMarker(&children).trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: "\u{A0}")))
                let ordered = markerText.range(of: #"^[0-9A-Za-z]{1,5}[.)]$"#, options: .regularExpression) != nil
                while let last = stack.last, last.level > level { stack.removeLast() }
                var number = 1
                if let last = stack.last, last.level == level {
                    number = last.number + 1
                    stack.removeLast()
                }
                let marker = ordered ? "\(number). " : "- "
                let pad = stack.reduce(0) { $0 + $1.width }
                var inner = ctx
                inner.style = ctx.style.applying(p)
                let content = paragraphs(children, inner)
                stack.append((level, (marker as NSString).length, number))
                guard !content.isEmpty else { continue }
                var lines = RichPaste.flatten(content)
                let first = lines.removeFirst().prepending(String(repeating: " ", count: pad) + marker)
                let rest = lines.map(indent(pad + (marker as NSString).length))
                items.append(Block(kind: .listItem, lines: [first] + rest, prefixLength: pad + (marker as NSString).length))
            }
            for i in items.indices { items[i].tight = i < items.count - 1 }
            return items
        }

        func takeMsoMarker(_ children: inout [HTMLNode]) -> String {
            // `<![if !supportLists]>…<![endif]>`
            if let start = children.firstIndex(where: { $0.kind == .comment && $0.text.hasPrefix("[if") }),
               let end = children[start...].firstIndex(where: { $0.kind == .comment && $0.text.hasPrefix("[endif") }) {
                let text = children[(start + 1)..<end].map(\.textContent).joined()
                children.removeSubrange(start...end)
                return text
            }
            // `<span style="mso-list:Ignore">` (parfois dans un autre `<span>`).
            for (i, c) in children.enumerated() where c.kind == .element {
                if let found = takeIgnored(c) {
                    if c.textContent.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: "\u{A0}"))).isEmpty {
                        children.remove(at: i)
                    }
                    return found
                }
                if c.textContent.contains(where: { !$0.isWhitespace && $0 != "\u{A0}" }) { break }
            }
            return ""
        }

        func takeIgnored(_ n: HTMLNode, depth: Int = 0) -> String? {
            guard depth < 6 else { return nil }
            if n["style"]?.lowercased().replacingOccurrences(of: " ", with: "").contains("mso-list:ignore") == true {
                let t = n.textContent
                n.children = []
                return t
            }
            for c in n.children where c.kind == .element {
                if let t = takeIgnored(c, depth: depth + 1) { return t }
            }
            return nil
        }

        // MARK: Code

        func codeBlock(_ n: HTMLNode) -> Block? {
            var text = ""
            rawText(n, into: &text, depth: 0)
            text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
                .replacingOccurrences(of: "\u{A0}", with: " ")
            if text.hasPrefix("\n") { text.removeFirst() }
            while text.hasSuffix("\n") { text.removeLast() }
            guard text.contains(where: { !$0.isWhitespace }) else { return nil }
            var longest = 0, run = 0
            for ch in text {
                if ch == "`" { run += 1; longest = max(longest, run) } else { run = 0 }
            }
            let fence = String(repeating: "`", count: max(3, longest + 1))
            let lines = [Fragment(fence + language(of: n))]
                + text.components(separatedBy: "\n").map { Fragment($0) }
                + [Fragment(fence)]
            return Block(kind: .code, lines: lines)
        }

        func rawText(_ n: HTMLNode, into out: inout String, depth: Int) {
            guard depth < maxDepth else {
                out += n.textContent
                return
            }
            for c in n.children {
                switch c.kind {
                case .text: out += c.text
                case .comment: break
                case .element:
                    if c.name == "br" { out += "\n" }
                    else if !skipped.contains(c.name) {
                        rawText(c, into: &out, depth: depth + 1)
                        // Une ligne par `<div>` (éditeurs de code dans le navigateur).
                        if (c.name == "div" || c.name == "p"), !out.hasSuffix("\n") { out += "\n" }
                    }
                }
            }
        }

        /// Le langage d'un bloc de code : classe `language-x` ou `lang-x` (sur `<pre>` ou son `<code>`),
        /// `highlight-source-x` (GitHub), ou `data-language`.
        func language(of pre: HTMLNode) -> String {
            var candidates = [pre]
            candidates += pre.children.filter { $0.kind == .element && $0.name == "code" }
            for n in candidates {
                if let lang = n["data-language"] ?? n["data-lang"], let clean = cleanLanguage(lang) { return clean }
                for cls in (n["class"] ?? "").split(separator: " ") {
                    for prefix in ["language-", "lang-", "highlight-source-"] where cls.hasPrefix(prefix) {
                        if let clean = cleanLanguage(String(cls.dropFirst(prefix.count))) { return clean }
                    }
                }
            }
            return ""
        }

        func cleanLanguage(_ s: String) -> String? {
            let ok = s.lowercased().filter { $0.isLetter || $0.isNumber || "+#-_.".contains($0) }
            return ok.isEmpty || ok.count > 30 ? nil : ok
        }

        // MARK: Tableaux

        func table(_ n: HTMLNode, _ ctx: Context) -> [Block] {
            var rows: [[HTMLNode]] = []
            func gather(_ node: HTMLNode) {
                for c in node.children where c.kind == .element {
                    switch c.name {
                    case "tr": rows.append(c.children.filter { $0.kind == .element && ($0.name == "td" || $0.name == "th") })
                    case "thead", "tbody", "tfoot": gather(c)
                    default: break
                    }
                }
            }
            gather(n)
            rows.removeAll { $0.isEmpty }
            guard !rows.isEmpty else { return blocks(of: n.children, ctx) }
            let columns = rows.map(\.count).max() ?? 0
            let simple = columns > 1 && rows.count > 1 && rows.allSatisfy { row in
                row.allSatisfy { cell in
                    (Int(cell["colspan"] ?? "1") ?? 1) <= 1 && (Int(cell["rowspan"] ?? "1") ?? 1) <= 1 && !hasStructure(cell)
                }
            }
            guard simple else {
                // Tableau de mise en page ou trop riche : son texte, cellule par cellule.
                return rows.flatMap { $0.flatMap { cell -> [Block] in
                    var inner = ctx
                    inner.style = ctx.style.applying(cell)
                    return blocks(of: cell.children, inner)
                } }
            }
            var lines: [Fragment] = []
            for (r, row) in rows.enumerated() {
                var line = Fragment("|")
                for c in 0..<columns {
                    line.append(" ")
                    if c < row.count {
                        var inner = ctx
                        inner.style = ctx.style.applying(row[c])
                        inner.style.bold = row[c].name == "th" ? ctx.style.bold : inner.style.bold
                        line.append(cellText(row[c], inner))
                    }
                    line.append(" |")
                }
                lines.append(line)
                if r == 0 { lines.append(Fragment("|" + String(repeating: " --- |", count: columns))) }
            }
            return [Block(kind: .table, lines: lines)]
        }

        /// Une cellule qui a une liste, une citation, un bloc de code ou un tableau : pas de tableau markdown.
        func hasStructure(_ n: HTMLNode) -> Bool {
            for c in n.children where c.kind == .element {
                if ["ul", "ol", "table", "pre", "blockquote", "h1", "h2", "h3", "h4", "h5", "h6", "hr"].contains(c.name) { return true }
                if c.containsBlock, hasStructure(c) { return true }
            }
            return false
        }

        /// Le texte d'une cellule sur une ligne : ses paragraphes et `<br>` deviennent `<br>`, `|` est protégé.
        func cellText(_ cell: HTMLNode, _ ctx: Context) -> Fragment {
            var items: [Item] = []
            func walk(_ nodes: [HTMLNode], _ ctx: Context) {
                for n in nodes {
                    if n.kind == .element, HTMLParser.blockElements.contains(n.name) || n.containsBlock {
                        if !items.isEmpty, !(items.last.map { if case .lineBreak = $0 { return true } else { return false } } ?? false) {
                            items.append(.lineBreak)
                        }
                        var inner = ctx
                        inner.style = ctx.style.applying(n)
                        walk(n.children, inner)
                    } else {
                        collect(n, ctx, into: &items)
                    }
                }
            }
            walk(cell.children, ctx)
            let lines = emit(items, forcing: ["|"]).filter { !$0.isEmpty }
            var out = Fragment()
            for (i, l) in lines.enumerated() {
                if i > 0 { out.append("<br>") }
                out.append(l)
            }
            return out
        }

        // MARK: Texte

        /// Les morceaux de texte d'un nœud en ligne.
        func collect(_ n: HTMLNode, _ ctx: Context, into items: inout [Item]) {
            switch n.kind {
            case .comment: return
            case .text:
                var style = ctx.style
                if ctx.inHeading { style.bold = false }
                items.append(.text(n.text, style))
            case .element:
                if skipped.contains(n.name) { return }
                switch n.name {
                case "br":
                    items.append(.lineBreak)
                case "img":
                    let alt = (n["alt"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if let src = safeImageURL(n["src"]), !(n["class"] ?? "").contains("emoji") {
                        items.append(.image(alt: alt, src: src, link: ctx.style.link))
                    } else if !alt.isEmpty {
                        items.append(.text(alt, ctx.style))
                    }
                default:
                    var inner = ctx
                    inner.style = ctx.style.applying(n)
                    inner.depth += 1
                    if inner.depth > maxDepth {
                        items.append(.text(n.textContent, ctx.style))
                        return
                    }
                    if n.name == "a" { inner.style.link = safeLinkURL(n["href"]) }
                    for c in n.children { collect(c, inner, into: &items) }
                }
            }
        }

        /// Les lignes de markdown d'une suite de morceaux (une ligne par `<br>`).
        func emit(_ items: [Item], forcing: Set<Character> = []) -> [Fragment] {
            emitLines(items, forcing: forcing).map(\.text)
        }

        /// Une ligne, et les espaces de ses bords dans la source (retirés de la ligne).
        struct Line {
            var text: Fragment
            var lead: Bool
            var trail: Bool
        }

        func emitLines(_ items: [Item], forcing: Set<Character> = []) -> [Line] {
            var lines: [Line] = []
            var current: [Item] = []
            for item in items {
                if case .lineBreak = item {
                    lines.append(line(current, forcing: forcing))
                    current = []
                } else {
                    current.append(item)
                }
            }
            lines.append(line(current, forcing: forcing))
            // Les lignes vides de la fin (un `<br>` final) ne comptent pas.
            while lines.count > 1, lines.last?.text.isEmpty == true { lines.removeLast() }
            return lines
        }

        enum Mark: Equatable { case highlight, bold, italic, strike, underline, code }

        /// Une ligne : les espaces regroupés, puis les symboles ouverts et fermés autour du texte (les espaces du
        /// bord restent hors des symboles, sans quoi `**gras **` ne serait pas du gras).
        func line(_ items: [Item], forcing: Set<Character>) -> Line {
            // Morceaux voisins de même allure réunis, espaces regroupés.
            var runs: [Item] = []
            var lastSpace = true
            for item in items {
                switch item {
                case .text(let raw, var style):
                    var s = ""
                    s.reserveCapacity(raw.utf8.count)
                    for ch in raw {
                        if ch == " " || ch == "\n" || ch == "\t" || ch == "\r" || ch == "\u{0C}" {
                            if !lastSpace { s.append(" ") }
                            lastSpace = true
                        } else if ch == "\u{A0}" {
                            s.append(" ")
                            lastSpace = true
                        } else if ch == "\u{200B}" || ch == "\u{FEFF}" {
                            continue
                        } else {
                            s.append(ch)
                            lastSpace = false
                        }
                    }
                    guard !s.isEmpty else { continue }
                    if style.link != nil { style.underline = false }
                    if case .text(let prev, let prevStyle) = runs.last, prevStyle == style {
                        runs[runs.count - 1] = .text(prev + s, style)
                    } else {
                        runs.append(.text(s, style))
                    }
                case .image:
                    runs.append(item)
                    lastSpace = false
                case .lineBreak:
                    break
                }
            }
            var out = Fragment()
            var open: [Mark] = []
            var openLink: String?
            var pending = ""
            var lead = false

            func closeAll() {
                for m in open.reversed() { out.append(symbol(m, opening: false, code: "")) }
                open = []
                if let link = openLink { out.append("](\(link))") }
                openLink = nil
            }

            for run in runs {
                switch run {
                case .image(let alt, let src, let link):
                    if open.isEmpty == false || openLink != link { closeAll() }
                    if !(out.isEmpty && pending.isEmpty) { out.appendLiteral(pending) }
                    pending = ""
                    out.append("![")
                    out.appendLiteral(alt, forcing: ["[", "]", "\\"])
                    out.append("](\(src))")
                case .text(let s, let style):
                    let leading = s.prefix(while: { $0 == " " })
                    let trailing = s.reversed().prefix(while: { $0 == " " })
                    let coreStart = s.index(s.startIndex, offsetBy: leading.count)
                    guard coreStart < s.endIndex else {
                        pending += s
                        continue
                    }
                    let coreEnd = s.index(s.endIndex, offsetBy: -trailing.count)
                    let core = String(s[coreStart..<coreEnd])
                    let wanted = marks(of: style)
                    let link = style.link
                    if link != openLink {
                        closeAll()
                    } else {
                        var k = 0
                        while k < open.count, k < wanted.count, open[k] == wanted[k] { k += 1 }
                        if k < open.count {
                            for m in open[k...].reversed() { out.append(symbol(m, opening: false, code: "")) }
                            open.removeSubrange(k...)
                        }
                    }
                    let leadText = String(leading)
                    if !out.isEmpty { out.appendLiteral(pending + leadText) } else if !(pending + leadText).isEmpty { lead = true }
                    pending = String(trailing)
                    if openLink == nil, let link {
                        out.append("[")
                        openLink = link
                    }
                    for m in wanted[open.count...] {
                        out.append(symbol(m, opening: true, code: core))
                        open.append(m)
                    }
                    if style.code {
                        let ticks = codeTicks(core)
                        // Le symbole d'ouverture a été écrit par `symbol` : le contenu, puis la fermeture tout de suite.
                        let pad = core.hasPrefix("`") || core.hasSuffix("`") ? " " : ""
                        out.append(pad + core + pad)
                        out.append(ticks)
                        open.removeLast()
                    } else if openLink != nil {
                        out.appendLiteral(core, forcing: ["[", "]"])
                    } else if !forcing.isEmpty {
                        out.appendLiteral(core, forcing: forcing)
                    } else {
                        out.appendLiteral(core)
                    }
                case .lineBreak:
                    break
                }
            }
            closeAll()
            return Line(text: out, lead: lead, trail: !pending.isEmpty)
        }

        func marks(of style: Style) -> [Mark] {
            var m: [Mark] = []
            if style.highlight { m.append(.highlight) }
            if style.bold { m.append(.bold) }
            if style.italic { m.append(.italic) }
            if style.strike { m.append(.strike) }
            if style.underline { m.append(.underline) }
            if style.code { m.append(.code) }
            return m
        }

        func codeTicks(_ s: String) -> String {
            var longest = 0, run = 0
            for ch in s {
                if ch == "`" { run += 1; longest = max(longest, run) } else { run = 0 }
            }
            return String(repeating: "`", count: longest + 1)
        }

        func symbol(_ m: Mark, opening: Bool, code: String) -> String {
            switch m {
            case .highlight: return "=="
            case .bold: return "**"
            case .italic: return "*"
            case .strike: return "~~"
            case .underline: return opening ? "<u>" : "</u>"
            case .code: return opening ? codeTicks(code) : ""
            }
        }
    }
}
