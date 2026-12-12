import AppKit
import SuperDownCore

/// Fragment de mise en page TextKit 2 d'une ligne : dessine, en plus du texte, la puce, le numéro ou la case
/// d'un élément de liste, la barre d'une citation, le fond d'un bloc de code, le trait d'un séparateur et l'image
/// d'une ligne image.
nonisolated final class BlockLayoutFragment: NSTextLayoutFragment {
    var decoration: BlockDecoration?

    private var containerWidth: CGFloat {
        textLayoutManager?.textContainer?.size.width ?? super.layoutFragmentFrame.width
    }

    /// Une ligne de tableau vue par la colonne de texte (issue #9), dans le repère du conteneur : le bord gauche du
    /// tableau, la largeur visible (jusqu'au bord droit de la colonne), la largeur du tableau et son décalage borné.
    struct TableViewport {
        var left: CGFloat
        var visible: CGFloat
        var content: CGFloat
        var offset: CGFloat
    }

    var tableViewport: TableViewport? {
        guard let d = decoration, let g = d.table else { return nil }
        let padding = textLayoutManager?.textContainer?.lineFragmentPadding ?? 0
        let left = padding + d.textStart
        // Dans un encadré, le tableau s'arrête à la marge intérieure droite de la boîte, comme le texte.
        let visible = max(0, containerWidth - padding - left - (d.style.callout == nil ? 0 : CalloutStyle.trailing))
        // + 1 : le trait du bord droit.
        let content = (g.columns.last ?? 0) + 1
        if g.grid.printsWhole { return TableViewport(left: left, visible: content, content: content, offset: 0) }
        return TableViewport(left: left, visible: visible, content: content,
                             offset: TableScroll.clamp(g.grid.offset, content: content, visible: visible))
    }

    /// Une ligne de tableau défilé est décalée vers la gauche : TextKit place alors le texte, le curseur, la
    /// sélection et le clic au bon endroit sans que le texte change. Le dessin est coupé à la colonne (`draw`).
    override var layoutFragmentFrame: CGRect {
        var frame = unshiftedFrame
        let offset = tableViewport?.offset ?? 0
        guard offset > 0 else {
            lastShown = nil
            return frame
        }
        frame.origin.x -= offset
        lastShown = (frame.minX, frame.minX + offset)
        return frame
    }

    /// TextKit relit le cadre d'une ligne en la remettant en page et garde ce qu'il a lu : le décalage s'ajouterait à
    /// chaque mise en page (mesuré). Le dernier cadre décalé rendu (et sa place d'origine), et ce que vaut le cadre
    /// gardé par TextKit.
    private var lastShown: (x: CGFloat, base: CGFloat)?
    private var kept: (x: CGFloat, base: CGFloat)?

    /// La dernière ligne du paragraphe (sans la ligne vide que TextKit 2 ajoute après un `\n` final en fin de texte).
    var lastTextLineFragment: NSTextLineFragment? {
        textLineFragments.last { $0.characterRange.length > 0 } ?? textLineFragments.last
    }

    /// Le cadre de la ligne sans le défilement de son tableau.
    var unshiftedFrame: CGRect {
        var frame = super.layoutFragmentFrame
        let x = frame.minX
        if let k = kept, k.x == x {
            frame.origin.x = k.base
        } else if let s = lastShown, s.x == x {
            frame.origin.x = s.base
        }
        kept = (x, frame.minX)
        // TextKit 2 n'ajoute pas l'espace après le dernier paragraphe du texte quand le fichier ne finit pas par un
        // retour à la ligne : un encadré, un bloc de code ou un tableau en fin de fichier perdait sa marge basse.
        if let last = lastTextLineFragment, let d = decoration {
            var spacing: CGFloat = 0
            if d.style.codeLast { spacing += 10 }
            if d.style.calloutLast { spacing += CalloutStyle.padding }
            if let t = d.table { spacing = max(spacing, t.below) }
            if spacing > 0 { frame.size.height = max(frame.height, last.typographicBounds.maxY + spacing) }
        }
        return frame
    }

    override var renderingSurfaceBounds: CGRect {
        let bounds = super.renderingSurfaceBounds
        guard let d = decoration else { return bounds }
        if d.image != nil, imageInView {
            // L'image est montrée par sa vue (`ImageBlockView`) : le bloc ne dessine que dans la marge (puce, barre de
            // citation), pas sur l'image ; sa surface s'arrête là où l'image commence.
            let padding = textLayoutManager?.textContainer?.lineFragmentPadding ?? 0
            let margin = CGRect(x: -layoutFragmentFrame.minX, y: min(0, bounds.minY),
                                width: padding + d.textStart, height: max(layoutFragmentFrame.height, bounds.maxY))
            return bounds.union(margin)
        }
        // La marge (puces, barres) et toute la largeur (fond de code) sont dessinées hors du texte. Un tableau plus
        // large que la colonne est coupé au bord de la colonne (il défile) : sa surface garde la largeur du conteneur,
        // quelle que soit la largeur de ses colonnes (une surface plus large coûtait de la RAM, mesuré).
        let width = containerWidth
        var below = d.table.map { ($0.below) + (lastTextLineFragment?.typographicBounds.maxY ?? 0) } ?? 0
        if let g = d.table, g.last, let v = tableViewport, v.content > v.visible {
            below += TableLayout.scrollbarGap + TableLayout.scrollbarHeight
        }
        var minY = min(0, bounds.minY)
        var maxY = max(layoutFragmentFrame.height, bounds.maxY, below)
        if let paragraph = textElement as? NSTextParagraph {
            let text = paragraph.attributedString
            var hasInlineEq = false
            text.enumerateAttribute(.superDownEquation, in: NSRange(location: 0, length: text.length)) { value, _, stop in
                if value != nil {
                    hasInlineEq = true
                    stop.pointee = true
                }
            }
            if hasInlineEq {
                minY = min(minY, -8)
                maxY += 8
            }
        }
        let full = CGRect(x: -layoutFragmentFrame.minX, y: minY,
                          width: width, height: maxY - minY)
        if d.table != nil { return CGRect(x: full.minX, y: min(full.minY, bounds.minY), width: full.width,
                                          height: max(full.maxY, bounds.maxY) - min(full.minY, bounds.minY)) }
        return bounds.union(full)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        guard let d = decoration else {
            super.draw(at: point, in: context)
            return
        }
        let appearance = NSAppearance.currentDrawing()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }
        appearance.performAsCurrentDrawingAppearance {
            drawContent(decoration: d, at: point, in: context)
        }
    }

    private func drawContent(decoration d: BlockDecoration, at point: CGPoint, in context: CGContext) {
        // Origine du conteneur de texte dans le repère du dessin.
        let origin = CGPoint(x: point.x - layoutFragmentFrame.minX, y: point.y)
        let height = layoutFragmentFrame.height

        if d.style.kind == .code {
            // Chaque ligne ne peint que sa propre bande (le fond est translucide : un chevauchement ferait un trait) ;
            // la première et la dernière découpent un rectangle arrondi qui déborde au-delà de leur bande.
            let codeHeight = d.style.codeLast ? (lastTextLineFragment?.typographicBounds.maxY.advanced(by: 10) ?? height) : height
            let rect = CGRect(x: origin.x + d.blockStart, y: origin.y, width: containerWidth - d.blockStart, height: codeHeight)
            NSColor.quaternarySystemFill.setFill()
            let radius: CGFloat = 4
            if d.style.codeFirst || d.style.codeLast {
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(rect: rect).addClip()
                let top = d.style.codeFirst ? rect.minY : rect.minY - radius
                let bottom = d.style.codeLast ? rect.maxY : rect.maxY + radius
                NSBezierPath(roundedRect: CGRect(x: rect.minX, y: top, width: rect.width, height: bottom - top),
                             xRadius: radius, yRadius: radius).fill()
                NSGraphicsContext.restoreGraphicsState()
            } else {
                rect.fill()
            }
        }
        if let k = d.style.callout { drawCalloutBox(k, decoration: d, origin: origin, height: height, width: containerWidth) }
        for level in 0..<d.style.quote where level > 0 || d.style.callout == nil {
            NSColor.labelColor.setFill()
            CGRect(x: origin.x + d.quoteStart + CGFloat(level) * 18 + 1, y: origin.y + 2, width: 3, height: height - 2).fill()
        }
        // Un tableau défilé : tout ce qu'il dessine (grille, texte) est coupé à la colonne.
        let viewport = tableViewport
        if let grid = d.table, let v = viewport {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: CGRect(x: origin.x + v.left, y: origin.y - 10_000, width: v.visible, height: height + 20_000)).addClip()
            drawGrid(grid, decoration: d, origin: CGPoint(x: origin.x - v.offset, y: origin.y), height: height)
        }
        if d.style.kind == .rule {
            NSColor.separatorColor.setFill()
            CGRect(x: origin.x + d.textStart, y: origin.y + (height / 2).rounded(), width: containerWidth - d.textStart, height: 1).fill()
        }

        if let image = d.image, !imageInView, let frame = imageFrame {
            drawImage(image, in: frame.offsetBy(dx: point.x - layoutFragmentFrame.minX, dy: point.y - layoutFragmentFrame.minY),
                      context: context)
        }
        if let eq = d.equation {
            drawBlockEquation(eq, decoration: d, origin: origin, point: point, height: height, context: context)
        }

        super.draw(at: point, in: context)
        if d.table != nil { drawLineBreaks(at: point) }
        drawInlineEquations(at: point, in: context)
        drawFootnoteReferences(at: point)
        drawFootnoteNumber(decoration: d, origin: origin, point: point)
        if let k = d.style.callout { drawCalloutTitle(k, decoration: d, origin: origin, point: point) }
        if let grid = d.table, let v = viewport {
            NSGraphicsContext.restoreGraphicsState()
            if grid.last { drawScrollbar(grid, viewport: v, origin: origin, height: height) }
        }

        guard let marker = d.style.marker, let line = textLineFragments.first else { return }
        let bounds = line.typographicBounds
        let font = d.markerFont
        // Sans texte visible, la ligne de base serait celle des symboles cachés (minuscules) : on prend celle
        // qu'aurait un texte normal (l'interligne supplémentaire est au-dessus).
        var baseline = d.emptyContent ? point.y + bounds.maxY + font.descender : point.y + bounds.minY + line.glyphOrigin.y
        // Sur une image (élément de liste), la puce se cale sur le haut de l'image, pas sur le bas de sa ligne.
        if d.image != nil { baseline = point.y + bounds.minY + ImageDisplay.margin + font.ascender }
        if d.equation != nil { baseline = point.y + bounds.minY + EquationDisplay.margin + font.ascender }
        switch marker {
        case .bullet(let level):
            let glyph = ["•", "◦", "▪"][level % 3]
            let text = NSAttributedString(string: glyph, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
            let x = origin.x + d.textStart - 18
            text.draw(at: CGPoint(x: x, y: baseline - font.ascender))
        case .number(let n):
            let text = NSAttributedString(string: "\(n).", attributes: [.font: font, .foregroundColor: NSColor.labelColor])
            let x = origin.x + d.textStart - 6 - text.size().width
            text.draw(at: CGPoint(x: x, y: baseline - font.ascender))
        case .task(let checked):
            let size: CGFloat = 15
            let midY = point.y + bounds.minY + bounds.height / 2
            let box = CGRect(x: origin.x + d.textStart - 22, y: (midY - size / 2).rounded(), width: size, height: size)
            let path = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
            if checked {
                NSColor.controlAccentColor.setFill()
                path.fill()
                let check = NSBezierPath()
                check.move(to: CGPoint(x: box.minX + 3.5, y: box.midY))
                check.line(to: CGPoint(x: box.minX + 6.5, y: box.maxY - 4))
                check.line(to: CGPoint(x: box.maxX - 3.5, y: box.minY + 4))
                check.lineWidth = 1.8
                check.lineCapStyle = .round
                check.lineJoinStyle = .round
                NSColor.white.setStroke()
                check.stroke()
            } else {
                path.lineWidth = 1.2
                NSColor.secondaryLabelColor.setStroke()
                path.stroke()
            }
        case .toggle(let open):
            let glyph = open ? "▾" : "▸"
            let text = NSAttributedString(string: glyph, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
            let x = origin.x + d.textStart - 18
            text.draw(at: CGPoint(x: x, y: baseline - font.ascender))
        }
    }

    /// La grille d'une ligne de tableau : fond de l'en-tête, trait du haut (première ligne), trait du bas et bords
    /// des colonnes. Les lignes se touchent : la grille du tableau est continue.
    private func drawGrid(_ g: TableRowGeometry, decoration d: BlockDecoration, origin: CGPoint, height: CGFloat) {
        let padding = textLayoutManager?.textContainer?.lineFragmentPadding ?? 0
        let left = origin.x + padding + d.textStart
        let width = g.columns.last ?? 0
        // L'espace au-dessus du tableau tel qu'il est vraiment appliqué (aucun en tête de page).
        let top = g.first ? min(g.top, textLineFragments.first?.typographicBounds.minY ?? g.top) : 0
        let bottom = (lastTextLineFragment?.typographicBounds.maxY).map { $0 + g.below } ?? height
        let rect = CGRect(x: left, y: origin.y + top, width: width, height: max(0, bottom - top))
        if g.header {
            NSColor.quaternarySystemFill.setFill()
            rect.fill()
        }
        NSColor.separatorColor.setFill()
        if g.first { CGRect(x: rect.minX, y: rect.minY, width: width, height: 1).fill() }
        CGRect(x: rect.minX, y: rect.maxY - 1, width: width, height: 1).fill()
        for x in g.columns {
            CGRect(x: min(left + x, rect.maxX - 1), y: rect.minY, width: 1, height: rect.height).fill()
        }
    }

    /// La barre de défilement fine sous un tableau qui déborde de la colonne (dernière ligne du tableau).
    private func drawScrollbar(_ g: TableRowGeometry, viewport v: TableViewport, origin: CGPoint, height: CGFloat) {
        guard let thumb = TableScroll.thumb(offset: v.offset, content: v.content, visible: v.visible) else { return }
        let bottom = (lastTextLineFragment?.typographicBounds.maxY).map { $0 + g.below } ?? height
        let rect = CGRect(x: origin.x + v.left + thumb.x, y: origin.y + bottom + TableLayout.scrollbarGap,
                          width: thumb.width, height: TableLayout.scrollbarHeight)
        NSColor.tertiaryLabelColor.setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
    }

    /// Les `<br>` d'une cellule : un petit ↵ à la place de leur `>` (transparent).
    private func drawLineBreaks(at point: CGPoint) {
        guard let paragraph = textElement as? NSTextParagraph else { return }
        let text = paragraph.attributedString
        text.enumerateAttribute(.superDownLineBreak, in: NSRange(location: 0, length: text.length)) { value, r, _ in
            guard value != nil else { return }
            for line in textLineFragments where NSLocationInRange(r.location, line.characterRange) {
                let base = (text.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont) ?? .systemFont(ofSize: 13)
                let font = NSFont.systemFont(ofSize: (base.pointSize * 0.75).rounded())
                let mark = NSAttributedString(string: "↵", attributes: [.font: font, .foregroundColor: NSColor.tertiaryLabelColor])
                // Centré sur la place du `>` qu'il remplace.
                let x0 = line.locationForCharacter(at: r.location).x
                let x1 = line.locationForCharacter(at: r.upperBound).x
                let bounds = line.typographicBounds
                let x = point.x + bounds.minX + (x0 + x1 - mark.size().width) / 2
                mark.draw(at: CGPoint(x: x, y: point.y + bounds.minY + line.glyphOrigin.y - font.ascender))
            }
        }
    }

    /// Les équations `$…$` dans une phrase : dessinées sur la ligne de base à la place de leur source cachée.
    private func drawInlineEquations(at point: CGPoint, in context: CGContext) {
        guard let paragraph = textElement as? NSTextParagraph else { return }
        let text = paragraph.attributedString
        text.enumerateAttribute(.superDownEquation, in: NSRange(location: 0, length: text.length)) { value, r, _ in
            guard let info = value as? EquationSpanInfo, info.isValid else { return }
            for line in textLineFragments where NSLocationInRange(r.location, line.characterRange) {
                let bounds = line.typographicBounds
                let x = point.x + bounds.minX + line.locationForCharacter(at: r.location).x
                let baselineY = point.y + bounds.minY + line.glyphOrigin.y
                MainActor.assumeIsolated {
                    _ = EquationStore.shared.drawInCurrentContext(latex: info.latex, mode: .text, fontSize: info.fontSize,
                                                                  color: .labelColor, at: CGPoint(x: x, y: baselineY))
                }
            }
        }
    }

    /// Une équation `$$…$$` en bloc : centrée dans la colonne (ou en gris si le LaTeX est invalide).
    private func drawBlockEquation(_ eq: EquationDisplay, decoration d: BlockDecoration, origin: CGPoint,
                                   point: CGPoint, height: CGFloat, context: CGContext) {
        let padding = textLayoutManager?.textContainer?.lineFragmentPadding ?? 0
        let left = origin.x + padding + d.textStart
        let availWidth = max(40, containerWidth - 2 * padding - d.textStart)
        let top = textLineFragments.first?.typographicBounds.minY ?? max(0, height - eq.lineHeight)
        let boxY = origin.y + top + EquationDisplay.margin
        let selected = isSelected
        let markerPointSize = d.markerFont.pointSize
        MainActor.assumeIsolated {
            if eq.isEmpty {
                let font = NSFont.systemFont(ofSize: 13)
                let label = NSLocalizedString("Empty equation", bundle: .module, comment: "")
                let text = NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: NSColor.tertiaryLabelColor])
                let size = text.size()
                text.draw(at: CGPoint(x: left + max(0, (availWidth - size.width) / 2), y: boxY + (eq.height - size.height) / 2))
            } else if eq.isValid {
                let x = left + max(0, (availWidth - eq.width) / 2)
                let contentHeight = eq.ascent + eq.descent
                let baselineY = boxY + (eq.height - contentHeight) / 2 + eq.ascent
                _ = EquationStore.shared.drawInCurrentContext(latex: eq.latex, mode: .display, fontSize: eq.fontSize,
                                                              color: .labelColor, at: CGPoint(x: x, y: baselineY))
            } else {
                let font = NSFont.monospacedSystemFont(ofSize: (markerPointSize * 0.875).rounded(), weight: .regular)
                let trimmed = eq.latex.trimmingCharacters(in: .whitespacesAndNewlines)
                let text = NSAttributedString(string: trimmed, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
                let size = text.boundingRect(with: NSSize(width: availWidth, height: eq.height + 20), options: [.usesLineFragmentOrigin]).size
                let x = left + max(0, (availWidth - size.width) / 2)
                text.draw(with: CGRect(x: x, y: boxY + max(0, (eq.height - size.height) / 2), width: size.width + 4, height: size.height + 4),
                          options: [.usesLineFragmentOrigin])
            }
            if selected {
                let rect = CGRect(x: left, y: boxY - 2, width: availWidth, height: eq.height + 4)
                let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
                NSColor.controlAccentColor.withAlphaComponent(0.10).setFill()
                path.fill()
            }
        }
    }

    /// Le cadre de l'image d'une ligne image, dans le repère du conteneur de texte.
    var imageFrame: CGRect? {
        guard let d = decoration, let image = d.image else { return nil }
        let top = textLineFragments.first?.typographicBounds.minY ?? max(0, layoutFragmentFrame.height - image.lineHeight)
        let padding = textLayoutManager?.textContainer?.lineFragmentPadding ?? 0
        return CGRect(x: padding + d.textStart, y: layoutFragmentFrame.minY + top + ImageDisplay.margin,
                      width: image.size.width, height: image.size.height)
    }

    /// L'image est prête : sa vue la montre (`EditorController.updateImageViews`), le bloc ne la dessine pas.
    var imageInView: Bool {
        let image = decoration?.image
        return MainActor.assumeIsolated { image?.readyBitmap != nil }
    }

    /// Une image pas encore prête : un cadre gris (et sa préparation est demandée : seules les images dessinées, donc
    /// visibles, sont décodées) ; prête, sa vue la montre (`ImageBlockView`). Introuvable : un cadre gris avec son
    /// nom. Sélectionnée (curseur sur sa ligne) : un cadre de la couleur d'accent.
    private func drawImage(_ image: ImageDisplay, in rect: CGRect, context: CGContext) {
        MainActor.assumeIsolated {
            if image.state == .ready || image.state == .loading { image.controller?.requestImage(image) }
        }
        guard image.state == .missing || image.state == .blocked else { return }
        do {
            let frame = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
            NSColor.quaternarySystemFill.setFill()
            frame.fill()
            if image.state == .missing || image.state == .blocked {
                NSColor.separatorColor.setStroke()
                frame.lineWidth = 1
                frame.stroke()
                let font = NSFont.systemFont(ofSize: 13)
                var x = rect.minX + 12
                if let symbol = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 14, weight: .regular).applying(.init(hierarchicalColor: .secondaryLabelColor))) {
                    let s = symbol.size
                    symbol.drawSymbol(in: CGRect(x: x, y: rect.midY - s.height / 2, width: s.width, height: s.height))
                    x += s.width + 8
                }
                let text = NSAttributedString(string: image.name, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
                let size = text.size()
                text.draw(with: CGRect(x: x, y: rect.midY - size.height / 2, width: max(0, rect.maxX - 12 - x), height: size.height),
                          options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            }
            if isSelected {
                NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
                rect.fill()
                let border = NSBezierPath(rect: rect.insetBy(dx: -1.5, dy: -1.5))
                border.lineWidth = 3
                NSColor.controlAccentColor.setStroke()
                border.stroke()
            }
        }
    }

    /// Le curseur (ou la sélection) est sur cette ligne.
    var isSelected: Bool {
        guard let selections = textLayoutManager?.textSelections else { return false }
        let range = rangeInElement
        return selections.contains { s in
            s.textRanges.contains { r in
                r.isEmpty ? range.contains(r.location) : r.intersects(range)
            }
        }
    }
}
