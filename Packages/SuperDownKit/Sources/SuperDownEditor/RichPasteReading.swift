import AppKit
import SuperDownCore

/// Ce que le presse-papiers offre de plus riche, en blocs de markdown (`RichPaste`) : du HTML (Chrome, Notion,
/// Google Docs, Word), sinon l'archive web de Safari, sinon du RTF (Word, Pages, TextEdit). `nil` : coller le texte
/// brut (rien de riche, HTML ou RTF d'un éditeur de code).
enum RichPasteReading {
    static let webArchive = NSPasteboard.PasteboardType("com.apple.webarchive")
    static let flatRTFD = NSPasteboard.PasteboardType("com.apple.flat-rtfd")

    static func blocks(from pb: NSPasteboard) -> [RichPaste.Block]? {
        let types = pb.types ?? []
        if types.contains(.html) {
            let html = pb.string(forType: .html) ?? pb.data(forType: .html).map { String(decoding: $0, as: UTF8.self) }
            return html.flatMap(RichPaste.blocks(fromHTML:))
        }
        if types.contains(webArchive), let data = pb.data(forType: webArchive), let html = RichPaste.html(fromWebArchive: data) {
            return RichPaste.blocks(fromHTML: html)
        }
        for type in [NSPasteboard.PasteboardType.rtf, .rtfd, flatRTFD] where types.contains(type) {
            guard let data = pb.data(forType: type) else { continue }
            let documentType: NSAttributedString.DocumentType = type == .rtf ? .rtf : .rtfd
            guard let text = try? NSAttributedString(data: data, options: [.documentType: documentType],
                                                     documentAttributes: nil) else { continue }
            return blocks(fromAttributed: text)
        }
        return nil
    }

    /// Le texte mis en forme d'un RTF : gras, italique, barré, souligné, liens, listes (`NSTextList`). Pas de
    /// titres (le RTF n'en a pas, seulement des tailles de police). Tout en police à chasse fixe : texte brut.
    static func blocks(fromAttributed text: NSAttributedString) -> [RichPaste.Block]? {
        guard let root = document(from: text) else { return nil }
        let blocks = RichPaste.blocks(fromDocument: root)
        return blocks.isEmpty ? nil : blocks
    }

    /// Le RTF en arbre HTML (paragraphes, listes, `<b>`, `<i>`, `<s>`, `<u>`, `<a>`), converti ensuite comme du HTML.
    static func document(from text: NSAttributedString) -> HTMLNode? {
        let ns = text.string as NSString
        guard ns.length > 0, !isAllMonospace(text) else { return nil }
        let root = HTMLNode.element("#root")
        var lists: [HTMLNode] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byParagraphs, .substringNotRequired]) { _, range, _, _ in
            let style = range.length > 0 ? text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle : nil
            let textLists = style?.textLists ?? []
            let paragraph = HTMLNode.element("p")
            var range = range
            // Une puce écrite dans le texte (« \t•\t ») n'est pas du contenu.
            if !textLists.isEmpty, let r = ns.substring(with: range).range(of: #"^\t?[^\t]{0,8}\t"#, options: .regularExpression) {
                let n = (String(ns.substring(with: range)[r]) as NSString).length
                range = NSRange(location: range.location + n, length: range.length - n)
            }
            appendRuns(of: text, in: range, to: paragraph)
            guard !textLists.isEmpty else {
                lists.removeAll()
                root.children.append(paragraph)
                return
            }
            let level = textLists.count
            while lists.count > level { lists.removeLast() }
            if lists.count == level, lists[level - 1].name != listName(textLists[level - 1]) { lists.removeLast() }
            while lists.count < level {
                let list = HTMLNode.element(listName(textLists[lists.count]))
                if let parent = lists.last, let item = parent.children.last { item.children.append(list) }
                else { root.children.append(list) }
                lists.append(list)
            }
            let item = HTMLNode.element("li")
            let format = textLists[level - 1].markerFormat
            if format == .box || format == .check {
                item.attributes = ["role": "checkbox", "aria-checked": format == .check ? "true" : "false"]
            }
            item.children.append(paragraph)
            lists[level - 1].children.append(item)
        }
        root.updateBlocks()
        return root
    }

    static func listName(_ list: NSTextList) -> String {
        let ordered: [NSTextList.MarkerFormat] = [.decimal, .lowercaseAlpha, .uppercaseAlpha, .lowercaseRoman, .uppercaseRoman,
                                                  .lowercaseLatin, .uppercaseLatin, .octal, .lowercaseHexadecimal,
                                                  .uppercaseHexadecimal]
        return ordered.contains(list.markerFormat) ? "ol" : "ul"
    }

    /// Chaque passage de même allure, dans ses éléments (`<a><b><i>texte</i></b></a>`).
    static func appendRuns(of text: NSAttributedString, in range: NSRange, to paragraph: HTMLNode) {
        guard range.length > 0 else { return }
        text.enumerateAttributes(in: range) { attrs, r, _ in
            var s = (text.string as NSString).substring(with: r)
            s.removeAll { $0 == "\u{FFFC}" }   // pièces jointes (images du RTFD) : rien
            s = s.replacingOccurrences(of: "\u{2028}", with: "\n")
            guard !s.isEmpty else { return }
            // Retour à la ligne dans le paragraphe : `<br>`.
            var node: HTMLNode = HTMLNode.element("span")
            for (i, piece) in s.components(separatedBy: "\n").enumerated() {
                if i > 0 { node.children.append(HTMLNode.element("br")) }
                if !piece.isEmpty { node.children.append(HTMLNode.textNode(piece)) }
            }
            let traits = (attrs[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? []
            let link: String? = (attrs[.link] as? URL)?.absoluteString ?? attrs[.link] as? String
            if let u = attrs[.underlineStyle] as? Int, u != 0, link == nil { node = wrap(node, "u") }
            if let st = attrs[.strikethroughStyle] as? Int, st != 0 { node = wrap(node, "s") }
            if traits.contains(.italic) { node = wrap(node, "i") }
            if traits.contains(.bold) { node = wrap(node, "b") }
            if let bg = attrs[.backgroundColor] as? NSColor, isHighlight(bg) { node = wrap(node, "mark") }
            if let link {
                node = wrap(node, "a")
                node.attributes["href"] = link
            }
            paragraph.children.append(node)
        }
    }

    /// Un fond de texte RTF qui compte comme surlignage (même règle que le HTML).
    static func isHighlight(_ color: NSColor) -> Bool {
        guard let c = color.usingColorSpace(.sRGB), c.alphaComponent > 0.05 else { return false }
        return RichPaste.isHighlight(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent)
    }

    static func wrap(_ node: HTMLNode, _ name: String) -> HTMLNode {
        let e = HTMLNode.element(name)
        e.children = [node]
        return e
    }

    /// Tout le texte visible est en police à chasse fixe (Xcode, Terminal) : c'est du code.
    static func isAllMonospace(_ text: NSAttributedString) -> Bool {
        let ns = text.string as NSString
        var sawText = false
        var allMono = true
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: ns.length)) { value, r, stop in
            guard ns.substring(with: r).contains(where: { !$0.isWhitespace }) else { return }
            sawText = true
            let font = value as? NSFont
            if !(font?.isFixedPitch == true || font?.fontDescriptor.symbolicTraits.contains(.monoSpace) == true) {
                allMono = false
                stop.pointee = true
            }
        }
        return sawText && allMono
    }
}

extension EditorController {
    /// ⌘V : colle le markdown équivalent du texte riche du presse-papiers (`RichPaste`). Rend `false` quand le
    /// collage garde le texte brut : mode brut, fichier de code ou `.txt`, bloc de code, code en ligne, équation,
    /// tableau, en-tête YAML ; ou rien de riche dans le presse-papiers (dont un copier-coller dans SuperDown, qui
    /// n'y met que le texte).
    @discardableResult
    public func pasteRich(from pb: NSPasteboard) -> Bool {
        guard documentKind.isMarkdown, !isRaw, textView.isEditable, analysis.lines.length == storage.length else { return false }
        let selection = textView.selectedRange()
        guard !EditRules.keepsPlainPaste(at: selection, in: analysis),
              let blocks = RichPasteReading.blocks(from: pb) else { return false }
        let edit = EditRules.pasteRich(blocks, replacing: selection, in: analysis)
        // Une seule étape d'annulation, séparée de la frappe d'avant et d'après.
        textView.breakUndoCoalescing()
        apply(edit)
        textView.breakUndoCoalescing()
        return true
    }
}
