import Foundation

/// La taille et le texte alternatif d'une image, réécrits dans sa forme (Q152, 11/11). Seule l'image change dans le
/// fichier, et dans l'image seul ce qu'il faut :
/// - `<img src="…" width="…">` : l'attribut `width` (et `height`, qui suit la largeur ou part) ;
/// - `![[nom|300]]` (Obsidian) : la taille après le dernier `|` ;
/// - `![alt|300](x.png)` (Obsidian) : la taille à la fin du texte alternatif ;
/// - `![alt](x.png)` sans largeur : devient `<img src="x.png" alt="alt" width="300">`, la seule forme dont la largeur
///   se lit à la fois sur GitHub et dans Obsidian.
public enum ImageEditing {
    /// La largeur la plus petite qu'on puisse donner en tirant une poignée, en points.
    public static let minimumWidth = 48

    /// La largeur demandée, bornée : pas moins de 48 pt, pas plus que la colonne (qui l'emporte si elle est plus
    /// étroite que 48 pt).
    public static func clampedWidth(_ width: CGFloat, column: CGFloat) -> Int {
        let column = floor(column)
        return Int(max(min(CGFloat(minimumWidth), column), min(column, width)).rounded())
    }

    // MARK: Largeur

    /// Écrit la largeur `width` (en points) dans l'image, ou la retire (`nil` : taille d'origine). `height` : la
    /// hauteur à écrire dans un `<img>` qui en a déjà une (sinon elle est retirée, pour que les proportions restent).
    /// `nil` : rien à changer.
    public static func setWidth(_ width: Int?, height: Int? = nil, of item: ImageItem, in text: NSString, caret: Int) -> Edit? {
        let changes: [Edit.Change]
        switch item.syntax {
        case .html: changes = htmlWidth(width, height: height, item, text)
        case .wiki: changes = wikiWidth(width, item, text)
        case .markdown: changes = markdownWidth(width, item, text)
        }
        return edit(changes, caret: caret)
    }

    static func htmlWidth(_ width: Int?, height: Int?, _ item: ImageItem, _ text: NSString) -> [Edit.Change] {
        let tag = text.substring(with: item.range)
        let attrs = HTMLAttributes(tag)
        let base = item.range.location
        var changes: [Edit.Change] = []
        let w = attrs["width"], h = attrs["height"]
        if let width {
            if let w { changes.append(Edit.Change(w.value.offset(by: base), "\(width)")) } else {
                changes.append(Edit.Change(NSRange(location: base + attrs.insertionPoint, length: 0), " width=\"\(width)\""))
            }
            if let h {
                if let height { changes.append(Edit.Change(h.value.offset(by: base), "\(height)")) } else {
                    changes.append(Edit.Change(h.whole.offset(by: base), ""))
                }
            }
        } else {
            for a in [w, h].compactMap({ $0 }) { changes.append(Edit.Change(a.whole.offset(by: base), "")) }
        }
        return changes
    }

    static func wikiWidth(_ width: Int?, _ item: ImageItem, _ text: NSString) -> [Edit.Change] {
        let t = text.substring(with: item.range) as NSString
        guard t.length >= 5 else { return [] }
        let end = item.range.location + t.length - 2 // avant `]]`
        if let size = wikiSize(t) {
            let r = size.offset(by: item.range.location)
            guard let width else { return [Edit.Change(r, "")] }
            return [Edit.Change(NSRange(location: r.location + 1, length: r.length - 1), "\(width)")]
        }
        guard let width else { return [] }
        return [Edit.Change(NSRange(location: end, length: 0), "|\(width)")]
    }

    /// L'étendue `|300` (ou `|300x200`) à la fin d'un `![[…]]`, `|` compris (relative à l'image).
    static func wikiSize(_ t: NSString) -> NSRange? {
        let inner = NSRange(location: 3, length: t.length - 5)
        let bar = t.range(of: "|", options: .backwards, range: inner)
        guard bar.location != NSNotFound else { return nil }
        let segment = t.substring(with: NSRange(location: bar.location + 1, length: inner.upperBound - bar.location - 1))
        guard isSize(segment) else { return nil }
        return NSRange(location: bar.location, length: inner.upperBound - bar.location)
    }

    static let sizePattern = try! NSRegularExpression(pattern: #"^\s*(\d+)(?:x(\d+))?\s*$"#)

    static func isSize(_ s: String) -> Bool {
        sizePattern.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    /// La largeur d'un segment `300` ou `300x200`.
    static func sizeWidth(_ s: String) -> Int? {
        guard let m = sizePattern.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) else { return nil }
        return Int((s as NSString).substring(with: m.range(at: 1)))
    }

    static func markdownWidth(_ width: Int?, _ item: ImageItem, _ text: NSString) -> [Edit.Change] {
        let t = text.substring(with: item.range) as NSString
        guard let alt = markdownAltRange(t) else { return [] }
        if let suffix = obsidianSuffix(t, alt: alt) {
            let r = suffix.offset(by: item.range.location)
            return [Edit.Change(r, width.map { "|\($0)" } ?? "")]
        }
        guard let width else { return [] }
        return [Edit.Change(item.range, imgTag(for: item, in: text, width: width))]
    }

    /// Le texte alternatif d'un `![…](…)`, entre `![` et son `]` (relatif à l'image).
    static func markdownAltRange(_ t: NSString) -> NSRange? {
        guard t.length >= 4, t.hasPrefix("![") else { return nil }
        var i = 2, depth = 0
        while i < t.length {
            let c = t.character(at: i)
            if c == 0x5C { i += 2; continue } // \
            if c == 0x5B { depth += 1 }
            if c == 0x5D {
                if depth == 0 { return NSRange(location: 2, length: i - 2) }
                depth -= 1
            }
            i += 1
        }
        return nil
    }

    static let obsidianPattern = try! NSRegularExpression(pattern: #"\|\s*(\d+)(?:x\d+)?\s*$"#)

    /// `|300` à la fin du texte alternatif (largeur d'Obsidian), relatif à l'image.
    static func obsidianSuffix(_ t: NSString, alt: NSRange) -> NSRange? {
        guard t.range(of: "|", range: alt).location != NSNotFound,
              let m = obsidianPattern.firstMatch(in: t as String, range: alt) else { return nil }
        return m.range
    }

    /// La largeur d'Obsidian écrite à la fin d'un texte alternatif (`Un chat|300`), et le texte sans elle.
    public static func obsidianWidth(inAlt alt: String) -> (width: Int, alt: String)? {
        let ns = alt as NSString
        guard ns.range(of: "|").location != NSNotFound,
              let m = obsidianPattern.firstMatch(in: alt, range: NSRange(location: 0, length: ns.length)),
              let w = Int(ns.substring(with: m.range(at: 1))) else { return nil }
        return (w, ns.substring(to: m.range.location))
    }

    /// `![alt](x.png "titre")` réécrit en `<img src="x.png" alt="alt" title="titre" width="…">`.
    static func imgTag(for item: ImageItem, in text: NSString, width: Int) -> String {
        var src: String
        var title: String?
        if let r = item.sourceRange {
            let raw = text.substring(with: r)
            let bracketed = r.location > 0 && text.character(at: r.location - 1) == 0x3C // <
            src = bracketed ? ImageImport.encodedPath(raw) : unescaped(raw)
            var i = r.upperBound + (bracketed ? 1 : 0)
            let end = item.range.upperBound - 1 // la `)` finale
            while i < end, text.character(at: i) == 0x20 || text.character(at: i) == 0x09 || text.character(at: i) == 0x0A { i += 1 }
            if i < end, let close: unichar = [0x22: 0x22, 0x27: 0x27, 0x28: 0x29][text.character(at: i)] {
                var j = i + 1
                while j < end, text.character(at: j) != close {
                    if text.character(at: j) == 0x5C { j += 1 }
                    j += 1
                }
                if j < end { title = unescaped(text.substring(with: NSRange(location: i + 1, length: j - i - 1))) }
            }
        } else {
            src = ImageImport.encodedPath(item.source)
        }
        src = src.replacingOccurrences(of: "\"", with: "%22")
        var tag = "<img src=\"" + src + "\""
        let alt = altText(of: item, in: text)
        if !alt.isEmpty { tag += " alt=\"" + escapedAttribute(alt, quote: "\"") + "\"" }
        if let title { tag += " title=\"" + escapedAttribute(title, quote: "\"") + "\"" }
        return tag + " width=\"\(width)\">"
    }

    /// Retire les barres obliques d'échappement du markdown (`\_` → `_`).
    static func unescaped(_ s: String) -> String {
        var out = ""
        var escape = false
        for ch in s {
            if escape {
                if !(ch.isASCII && ch.isPunctuation || ch.isASCII && ch.isSymbol) { out.append("\\") }
                out.append(ch)
                escape = false
            } else if ch == "\\" {
                escape = true
            } else {
                out.append(ch)
            }
        }
        if escape { out.append("\\") }
        return out
    }

    // MARK: Texte alternatif

    /// Le texte alternatif d'une image d'une page markdown se modifie-t-il ? (`![[nom]]` n'en a pas.)
    public static func canEditAlt(_ item: ImageItem) -> Bool { item.syntax != .wiki }

    /// Le texte alternatif tel qu'il est écrit, à modifier : sans les `\` d'échappement ni la largeur d'Obsidian,
    /// entités HTML décodées. Lu dans le texte, pas dans l'analyse (qui met des guillemets typographiques).
    public static func altText(of item: ImageItem, in text: NSString) -> String {
        switch item.syntax {
        case .wiki: return ""
        case .html: return decodedEntities(item.alt)
        case .markdown:
            let t = text.substring(with: item.range) as NSString
            guard var r = markdownAltRange(t) else { return item.alt }
            if let suffix = obsidianSuffix(t, alt: r) { r.length = suffix.location - r.location }
            return unescaped(t.substring(with: r))
        }
    }

    /// Réécrit le texte alternatif, et lui seul. `nil` : rien à changer (inchangé, ou `![[nom]]`).
    public static func setAlt(_ alt: String, of item: ImageItem, in text: NSString, caret: Int) -> Edit? {
        guard canEditAlt(item), alt != altText(of: item, in: text) else { return nil }
        let base = item.range.location
        var changes: [Edit.Change] = []
        switch item.syntax {
        case .wiki:
            return nil
        case .markdown:
            let t = text.substring(with: item.range) as NSString
            guard var r = markdownAltRange(t) else { return nil }
            if let suffix = obsidianSuffix(t, alt: r) { r.length = suffix.location - r.location }
            var escaped = ""
            for ch in alt {
                if ch == "\\" || ch == "[" || ch == "]" { escaped.append("\\") }
                escaped.append(ch)
            }
            changes = [Edit.Change(r.offset(by: base), escaped)]
        case .html:
            let attrs = HTMLAttributes(text.substring(with: item.range))
            if let a = attrs["alt"] {
                if let q = a.quote {
                    changes = [Edit.Change(a.value.offset(by: base), escapedAttribute(alt, quote: q))]
                } else {
                    changes = [Edit.Change(a.value.offset(by: base), "\"" + escapedAttribute(alt, quote: "\"") + "\"")]
                }
            } else {
                let after = attrs["src"].map { $0.whole.upperBound } ?? attrs.insertionPoint
                changes = [Edit.Change(NSRange(location: base + after, length: 0), " alt=\"" + escapedAttribute(alt, quote: "\"") + "\"")]
            }
        }
        return edit(changes, caret: caret)
    }

    static func escapedAttribute(_ s: String, quote: Character) -> String {
        var out = s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        out = quote == "'" ? out.replacingOccurrences(of: "'", with: "&#39;") : out.replacingOccurrences(of: "\"", with: "&quot;")
        return out
    }

    static func decodedEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return s.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'").replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&amp;", with: "&")
    }

    // MARK: Commun

    /// La modification, le curseur décalé s'il est après un changement. `nil` s'il n'y a rien à changer.
    static func edit(_ changes: [Edit.Change], caret: Int) -> Edit? {
        guard !changes.isEmpty else { return nil }
        var c = caret
        for change in changes where change.range.upperBound <= caret {
            c += (change.replacement as NSString).length - change.range.length
        }
        return Edit(changes, caret: c)
    }
}

extension NSRange {
    func offset(by d: Int) -> NSRange { NSRange(location: location + d, length: length) }
}

/// Les attributs d'une balise `<img …>` : pour chacun, l'étendue entière (espace d'avant compris) et celle de sa
/// valeur (sans les guillemets).
struct HTMLAttributes {
    struct Attribute {
        var whole: NSRange
        var value: NSRange
        var quote: Character?
    }

    var attributes: [String: Attribute] = [:]
    /// Où ajouter un attribut : avant `>` ou `/>` (et les espaces qui les précèdent).
    var insertionPoint: Int

    static let pattern = try! NSRegularExpression(
        pattern: #"\s+([A-Za-z_:][-A-Za-z0-9_:.]*)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?"#)

    init(_ tag: String) {
        let ns = tag as NSString
        var p = ns.length
        if p > 0, ns.character(at: p - 1) == 0x3E { p -= 1 } // >
        if p > 0, ns.character(at: p - 1) == 0x2F { p -= 1 } // /
        while p > 0, [0x20, 0x09, 0x0A, 0x0D].contains(ns.character(at: p - 1)) { p -= 1 }
        insertionPoint = p
        let start = min(4, ns.length) // après `<img`
        for m in Self.pattern.matches(in: tag, range: NSRange(location: start, length: max(0, p - start))) {
            let name = ns.substring(with: m.range(at: 1)).lowercased()
            guard attributes[name] == nil else { continue }
            var value = NSRange(location: m.range.upperBound, length: 0)
            var quote: Character?
            for g in 2...4 where m.range(at: g).location != NSNotFound {
                value = m.range(at: g)
                quote = g == 2 ? "\"" : g == 3 ? "'" : nil
            }
            attributes[name] = Attribute(whole: m.range, value: value, quote: quote)
        }
    }

    subscript(_ name: String) -> Attribute? { attributes[name] }
}
