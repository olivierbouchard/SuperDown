import Foundation

/// Le collage de texte riche dans le texte (`RichPaste`) : où il garde le texte brut, et comment ses blocs se
/// placent autour du curseur.
extension EditRules {
    /// Le collage garde le texte brut : dans un bloc de code, du code en ligne, une équation, un tableau (son collage
    /// à lui, `pasteInTable`), une ligne affichée telle quelle (HTML, en-tête YAML).
    public static func keepsPlainPaste(at selection: NSRange, in a: Analysis) -> Bool {
        guard a.lines.length == a.string.length, selection.location <= a.string.length else { return true }
        let p = selection.location
        let l = a.lines.line(containing: p)
        switch a.styles[l].kind {
        case .code, .raw, .table, .equation: return true
        default: break
        }
        if let header = a.pageHeaderRange, p >= header.location, p < header.upperBound { return true }
        for span in a.spans {
            switch span.style {
            case .code, .math:
                if p >= span.range.location, p <= span.range.upperBound { return true }
            default: continue
            }
        }
        return a.equations.contains { p >= $0.latexRange.location && p <= $0.latexRange.upperBound }
    }

    /// Remplace la sélection par les blocs collés.
    ///
    /// - Un seul paragraphe se colle dans la ligne, comme du texte.
    /// - Au début d'une ligne de texte vide ou sans début de bloc, les blocs se collent tels quels.
    /// - Au milieu d'une ligne (ou dans un titre, une liste, une citation), le premier bloc se fond dans la ligne,
    ///   sans son début de bloc (`## `, `- `) ; un bloc qui ne peut pas s'y fondre (code, tableau, séparateur,
    ///   citation) commence un nouveau bloc. De même, la fin de la ligne reste collée au dernier bloc s'il est du
    ///   texte, sinon elle redevient un paragraphe.
    ///
    /// Le texte de la source est protégé selon les règles d'échappement (Q98) ; le balisage ne l'est jamais.
    public static func pasteRich(_ blocks: [RichPaste.Block], replacing selection: NSRange, in a: Analysis) -> Edit {
        let ending = lineEnding(in: a)
        let lines = a.lines
        let l0 = lines.line(containing: selection.location)
        let l1 = lines.line(containing: selection.upperBound)
        let style0 = a.styles[l0]
        let contentStart = lines.starts[l0] + style0.prefix
        let visibleEnd = lines.contentEnds[l1] - a.styles[l1].suffix
        func hasVisible(_ from: Int, _ to: Int) -> Bool {
            from < to && (from..<to).contains { !a.hidden.isHidden($0) }
        }
        let textBefore = hasVisible(contentStart, selection.location)
        let textAfter = hasVisible(selection.upperBound, visibleEnd)
        let plainLine = style0.prefix == 0 && style0.quote == 0 && style0.indent == 0
            && (style0.kind == .text || style0.kind == .empty || style0.kind == .hidden)

        // Les espaces du bord de la source restent quand le texte se fond dans une ligne, sans doubler un espace.
        let s = a.string
        let spaceBefore = selection.location > 0 && [0x20, 0x09, 0xA0].contains(Int(s.character(at: selection.location - 1)))
        let spaceAfter = selection.upperBound < s.length && [0x20, 0x09, 0xA0].contains(Int(s.character(at: selection.upperBound)))
        var blocks = blocks
        var fragment = RichPaste.Fragment()
        guard !blocks.isEmpty else { return replace(selection, with: "", in: a) }
        let lead = blocks[0].leadingSpace && textBefore && !spaceBefore
        let trail = blocks[blocks.count - 1].trailingSpace && textAfter && !spaceAfter
        if blocks.count == 1, blocks[0].kind == .paragraph {
            if lead { fragment.appendLiteral(" ") }
            fragment.append(RichPaste.render(blocks, ending: ending))
            if trail { fragment.appendLiteral(" ") }
        } else {
            if textBefore || !plainLine {
                if blocks[0].mergesInline {
                    blocks[0].lines[0] = blocks[0].lines[0].droppingPrefix(blocks[0].prefixLength)
                    blocks[0].prefixLength = 0
                    blocks[0].kind = .paragraph
                    if lead { fragment.appendLiteral(" ") }
                } else if textBefore {
                    fragment.append(ending + ending)
                }
            }
            fragment.append(RichPaste.render(blocks, ending: ending))
            if textAfter, !blocks[blocks.count - 1].mergesInline { fragment.append(ending + ending) }
            else if trail { fragment.appendLiteral(" ") }
        }
        let source = a.string.replacingCharacters(in: selection, with: fragment.text)
        let text = escapedLiteral(fragment.text, source: source, offset: selection.location, literals: fragment.literals)
        return replace(selection, with: text, in: a)
    }
}
