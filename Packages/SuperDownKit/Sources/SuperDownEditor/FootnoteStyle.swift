import AppKit
import SuperDownCore

extension NSAttributedString.Key {
    /// Le numéro d'un appel de note `[^libellé]`, posé sur son `]` (transparent) : le fragment y dessine le numéro en
    /// exposant ; ⌘-clic va à la définition.
    nonisolated static let superDownFootnote = NSAttributedString.Key("SuperDownFootnote")
}

/// L'allure des notes de bas de page (`SuperDownCore/Footnotes.swift`) : l'appel devient un petit numéro en exposant,
/// de la couleur des liens, avec la note en infobulle ; la définition reste où elle est, en plus petit et en gris
/// (comme GitHub), son numéro dans la marge comme celui d'une liste numérotée.
nonisolated enum FootnoteStyle {
    /// La taille du texte d'une définition, par rapport au corps.
    static let definitionScale: CGFloat = 0.85
    /// La taille du numéro d'un appel, par rapport au texte autour.
    static let referenceScale: CGFloat = 0.7
    /// L'air autour du numéro d'un appel.
    static let referencePadding: CGFloat = 1

    static func referenceFont(_ base: NSFont) -> NSFont {
        .systemFont(ofSize: (base.pointSize * referenceScale).rounded(), weight: .medium)
    }

    static func definitionFont(_ body: NSFont) -> NSFont {
        NSFont(descriptor: body.fontDescriptor, size: (body.pointSize * definitionScale).rounded()) ?? body
    }

    /// La colonne du numéro d'une définition (« 12. »), avant son texte.
    static func numberColumn(_ font: NSFont) -> CGFloat { (font.pointSize * 2.2).rounded() }

    static func referenceText(_ n: Int, base: NSFont) -> NSAttributedString {
        NSAttributedString(string: "\(n)", attributes: [.font: referenceFont(base), .foregroundColor: NSColor.linkColor])
    }

    /// La largeur d'un texte comme la mesure TextKit (`NSAttributedString.size()` en donnait 2 points de trop).
    static func advance(_ s: NSAttributedString) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(s), nil, nil, nil))
    }

    /// La largeur prise par un appel : son numéro et un peu d'air.
    static func referenceWidth(_ n: Int, base: NSFont) -> CGFloat {
        advance(referenceText(n, base: base)) + 2 * referencePadding
    }

    /// L'appel : son `]` transparent ; la place du numéro dessiné par le fragment est faite par un crénage (`kern`)
    /// sur le dernier caractère caché du libellé, juste avant : posé sur le `]`, le curseur qui le suit se dessinerait au
    /// milieu de l'écart (piège de TextKit 2 noté dans le guide des apps Swift ; pas visible hors écran). La note en
    /// infobulle.
    static func reference(_ number: Int, note: String, in r: NSRange, storage: NSTextStorage) {
        guard r.length > 0, r.location > 0 else { return }
        let base = (storage.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont) ?? .systemFont(ofSize: 15)
        let glyph = advance(NSAttributedString(string: (storage.string as NSString).substring(with: r), attributes: [.font: base]))
        var attributes: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.clear,
            .underlineStyle: 0,
            .strikethroughStyle: 0,
            .superDownFootnote: number,
        ]
        if !note.isEmpty { attributes[.toolTip] = note }
        storage.addAttributes(attributes, range: r)
        storage.addAttribute(.kern, value: max(0, referenceWidth(number, base: base) - glyph), range: NSRange(location: r.location - 1, length: 1))
    }

    /// Une ligne de définition (`Styler.styleLine`) : plus petite, en gris, après la colonne du numéro.
    static func adjust(ps: NSMutableParagraphStyle, textStart: inout CGFloat, font: inout NSFont, color: inout NSColor) {
        font = definitionFont(font)
        color = .secondaryLabelColor
        textStart += numberColumn(font)
    }
}

nonisolated extension BlockLayoutFragment {
    /// Les appels de note de la ligne : leur numéro, en exposant, à la place de leur `]`.
    func drawFootnoteReferences(at point: CGPoint) {
        guard let paragraph = textElement as? NSTextParagraph else { return }
        let text = paragraph.attributedString
        text.enumerateAttribute(.superDownFootnote, in: NSRange(location: 0, length: text.length)) { value, r, _ in
            guard let n = value as? Int else { return }
            for line in textLineFragments where NSLocationInRange(r.location, line.characterRange) {
                let base = (text.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont) ?? .systemFont(ofSize: 15)
                let mark = FootnoteStyle.referenceText(n, base: base)
                let font = FootnoteStyle.referenceFont(base)
                let bounds = line.typographicBounds
                // Le numéro commence au caractère caché qui porte le crénage, juste avant le `]`.
                let x = point.x + bounds.minX + line.locationForCharacter(at: max(line.characterRange.location, r.location - 1)).x
                    + FootnoteStyle.referencePadding
                let baseline = point.y + bounds.minY + line.glyphOrigin.y
                // En exposant : le haut du numéro au haut des capitales du texte autour.
                let top = baseline - base.capHeight - (font.ascender - font.capHeight)
                mark.draw(at: CGPoint(x: x, y: top))
            }
        }
    }

    /// Le numéro d'une définition, dans la marge de sa première ligne (« 1. »), comme une liste numérotée.
    func drawFootnoteNumber(decoration d: BlockDecoration, origin: CGPoint, point: CGPoint) {
        guard d.style.footnoteFirst, let n = d.style.footnote, let line = textLineFragments.first else { return }
        let font = FootnoteStyle.definitionFont(d.markerFont)
        let bounds = line.typographicBounds
        let baseline = d.emptyContent ? point.y + bounds.maxY + font.descender : point.y + bounds.minY + line.glyphOrigin.y
        let text = NSAttributedString(string: "\(n).", attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
        let x = origin.x + (textLayoutManager?.textContainer?.lineFragmentPadding ?? 0) + d.textStart - 6 - text.size().width
        text.draw(at: CGPoint(x: x, y: baseline - font.ascender))
    }
}

extension EditorController {
    /// ⌘-clic sur un appel de note : le curseur va au début du texte de sa définition ; ⌘-clic sur le numéro d'une
    /// définition (dans la marge) : il revient juste après le premier appel. Faux ailleurs.
    func followFootnote(at point: CGPoint) -> Bool {
        let i = textView.characterIndexForInsertion(at: point)
        guard i <= storage.length else { return false }
        // L'appel : la place du curseur la plus proche est avant ou après son `]`.
        for j in [i, i - 1] where j >= 0 && j < storage.length {
            guard let n = storage.attribute(.superDownFootnote, at: j, effectiveRange: nil) as? Int,
                  let l = Footnotes.definitionLine(number: n, in: analysis) else { continue }
            goToFootnote(analysis.lines.starts[l] + analysis.styles[l].prefix)
            return true
        }
        let l = analysis.lines.line(containing: min(i, storage.length))
        guard l < analysis.styles.count, analysis.styles[l].footnoteFirst, let n = analysis.styles[l].footnote,
              analysis.lines.starts[l] < storage.length,
              let d = storage.attribute(.superDownBlock, at: analysis.lines.starts[l], effectiveRange: nil) as? BlockDecoration,
              let ref = Footnotes.firstReference(number: n, in: analysis) else { return false }
        let x = point.x - textView.textContainerOrigin.x - (textView.textContainer?.lineFragmentPadding ?? 0)
        let column = FootnoteStyle.numberColumn(FootnoteStyle.definitionFont(d.markerFont))
        guard x >= d.textStart - column, x < d.textStart else { return false }
        goToFootnote(ref.upperBound)
        return true
    }

    private func goToFootnote(_ p: Int) {
        textView.setSelectedRange(analysis.hidden.snap(NSRange(location: p, length: 0)))
        textView.scrollRangeToVisible(textView.selectedRange())
    }
}
