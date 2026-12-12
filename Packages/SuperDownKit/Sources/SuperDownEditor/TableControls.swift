import AppKit
import SuperDownCore

/// L'action d'un article de menu : une fermeture (gardée par l'article, sa cible n'étant pas retenue).
final class MenuAction: NSObject {
    private let handler: () -> Void

    init(_ handler: @escaping () -> Void) { self.handler = handler }

    @objc func run(_ sender: Any?) { handler() }

    static func item(_ title: String, handler: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(handler)
        let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        return item
    }
}

/// Le « + » au survol du bas ou de la droite d'un tableau (décision 0.3.0, point 6).
final class TableAddButton: NSButton {
    convenience init(label: String) {
        self.init(frame: .zero)
        isBordered = false
        image = NSImage(systemSymbolName: "plus", accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        contentTintColor = .secondaryLabelColor
        toolTip = label
        setAccessibilityLabel(label)
        wantsLayer = true
        layer?.cornerRadius = 4
        isHidden = true
    }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor
    }

    override var wantsUpdateLayer: Bool { true }
}

extension EditorController {
    /// Le fragment de la ligne de tableau `l`, s'il est mis en page.
    private func tableFragment(line l: Int) -> BlockLayoutFragment? {
        guard let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage else { return nil }
        let start = analysis.lines.starts[l]
        guard start < storage.length, let location = cs.location(cs.documentRange.location, offsetBy: start),
              let f = lm.textLayoutFragment(for: location) as? BlockLayoutFragment, f.decoration?.table != nil else { return nil }
        return f
    }

    private func tableRows(_ i: Int) -> [TableRow] {
        guard i < analysis.tables.count else { return [] }
        return analysis.tables[i].rows.filter { analysis.styles[$0.line].kind == .table }
    }

    /// La partie visible du cadre de la grille du tableau `i` (dans la zone de texte), s'il est mis en page : un
    /// tableau plus large que la colonne s'arrête au bord de la colonne.
    func tableFrame(_ i: Int) -> NSRect? {
        let rows = tableRows(i)
        guard let first = rows.first, let last = rows.last, let top = tableFragment(line: first.line),
              let bottom = tableFragment(line: last.line), let g = top.decoration?.table, let g2 = bottom.decoration?.table,
              let v = top.tableViewport else { return nil }
        let origin = textView.textContainerOrigin
        // Comme le dessin de la grille : sous le texte de la dernière ligne, l'espace réellement appliqué au-dessus.
        let y0 = origin.y + top.layoutFragmentFrame.minY + min(g.top, top.textLineFragments.first?.typographicBounds.minY ?? g.top)
        let y1 = origin.y + bottom.layoutFragmentFrame.minY
            + (bottom.lastTextLineFragment?.typographicBounds.maxY ?? bottom.layoutFragmentFrame.height) + g2.below
        let width = min((g.columns.last ?? 0) - v.offset, v.visible)
        return NSRect(x: origin.x + v.left, y: y0, width: max(0, width), height: max(0, y1 - y0))
    }

    // MARK: Défilement horizontal (issue #9)

    /// Le tableau `i` vu par la colonne : sa grille (qui garde le décalage) et ce que la colonne en montre.
    func tableViewport(_ i: Int) -> (grid: TableGrid, viewport: BlockLayoutFragment.TableViewport)? {
        guard let row = tableRows(i).first, let f = tableFragment(line: row.line), let g = f.decoration?.table,
              let v = f.tableViewport else { return nil }
        return (g.grid, v)
    }

    /// Le décalage du tableau `i` : la largeur cachée à gauche (0 pour un tableau qui tient).
    func tableOffset(_ i: Int) -> CGFloat { tableViewport(i)?.viewport.offset ?? 0 }

    func scrollTable(_ i: Int, by dx: CGFloat) {
        setTableOffset(i, tableOffset(i) + dx)
    }

    /// Fait défiler le tableau `i` (décalage borné) : seules ses lignes sont redessinées ; le texte ne change pas.
    func setTableOffset(_ i: Int, _ value: CGFloat) {
        guard let (grid, v) = tableViewport(i), let lm = textView.textLayoutManager,
              let cs = lm.textContentManager as? NSTextContentStorage else { return }
        let offset = TableScroll.clamp(value, content: v.content, visible: v.visible)
        guard offset != v.offset || grid.offset != offset else { return }
        grid.offset = offset
        let t = analysis.tables[i]
        let start = analysis.lines.starts[t.startLine], end = analysis.lines.nextStarts[t.endLine]
        guard let a = cs.location(cs.documentRange.location, offsetBy: start),
              let b = cs.location(cs.documentRange.location, offsetBy: end), let range = NSTextRange(location: a, end: b) else { return }
        // Les lignes du tableau se redessinent et leurs vues reprennent leur place (pas de nouvelle mise en page :
        // elle recréerait les vues des lignes).
        lm.invalidateRenderingAttributes(for: range)
        textView.needsLayout = true
        textView.needsDisplay = true
        // Le curseur et la sélection dans le tableau suivent, sans que le tableau ne revienne vers le curseur.
        let selection = textView.selectedRange()
        if NSIntersectionRange(selection, NSRange(location: start, length: end - start)).length > 0
            || (selection.location >= start && selection.location <= end) {
            refreshingTableSelection = true
            textView.setSelectedRanges(textView.selectedRanges, affinity: textView.selectionAffinity, stillSelecting: false)
            refreshingTableSelection = false
        }
    }

    /// Le curseur dans une case cachée d'un tableau qui déborde (déplacement, frappe) : le tableau défile juste
    /// assez pour la montrer.
    func revealTableCaret() {
        guard !refreshingTableSelection, documentKind.isMarkdown, !isRaw, analysis.lines.length == storage.length else { return }
        let r = textView.selectedRange()
        guard r.length == 0, r.location <= storage.length else { return }
        let l = analysis.lines.line(containing: r.location)
        guard analysis.styles[l].kind == .table,
              let i = analysis.tables.firstIndex(where: { $0.startLine <= l && l <= $0.endLine }),
              let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage,
              let location = cs.location(cs.documentRange.location, offsetBy: r.location) else { return }
        lm.ensureLayout(for: NSTextRange(location: location))
        guard let (_, v) = tableViewport(i), v.content > v.visible else { return }
        var caret: CGRect?
        lm.enumerateTextSegments(in: NSTextRange(location: location), type: .standard, options: []) { _, frame, _, _ in
            caret = frame
            return false
        }
        guard let frame = caret else { return }
        // Le segment est à sa place décalée : depuis le bord gauche du tableau entier.
        let x = frame.minX + v.offset - v.left
        let offset = TableScroll.reveal(x, offset: v.offset, content: v.content, visible: v.visible, margin: TableLayout.padding)
        if offset != v.offset { setTableOffset(i, offset) }
    }

    /// La place du curseur sous le point (dans la zone de texte) sur une ligne d'un tableau qui déborde, ramené dans
    /// la partie visible. TextKit ne la trouve pas au-delà de la largeur de la colonne (il rend la fin de la ligne).
    func tableCharacterIndex(at point: CGPoint) -> Int? {
        guard documentKind.isMarkdown, !isRaw, analysis.lines.length == storage.length, !analysis.tables.isEmpty,
              let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage else { return nil }
        let origin = textView.textContainerOrigin
        let local = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        guard let f = lm.textLayoutFragment(for: local) as? BlockLayoutFragment, let v = f.tableViewport, v.content > v.visible,
              case let frame = f.layoutFragmentFrame, frame.minY <= local.y, local.y <= frame.maxY,
              let line = f.textLineFragments.first, let paragraph = f.textElement as? NSTextParagraph else { return nil }
        let x = min(max(local.x, v.left), v.left + v.visible) - frame.minX - line.typographicBounds.minX
        let range = line.characterRange
        var i = min(max(line.characterIndex(for: CGPoint(x: x, y: line.typographicBounds.height / 2)), range.location), range.upperBound)
        // La place la plus proche : avant ou après le caractère touché.
        if i < range.upperBound {
            let middle = (line.locationForCharacter(at: i).x + line.locationForCharacter(at: i + 1).x) / 2
            if x > middle { i += 1 }
        }
        // Pas après la fin de ligne.
        let text = paragraph.attributedString.string as NSString
        while i > range.location, i <= text.length, i > 0, text.character(at: i - 1) == 0x0A || text.character(at: i - 1) == 0x0D { i -= 1 }
        return cs.offset(from: cs.documentRange.location, to: f.rangeInElement.location) + i
    }

    /// Le tableau qui déborde sous le point (grille ou barre de défilement), s'il y en a un.
    private func overflowingTable(at point: CGPoint) -> Int? {
        guard documentKind.isMarkdown, !isRaw, analysis.lines.length == storage.length else { return nil }
        for i in analysis.tables.indices {
            guard let frame = tableFrame(i), let (_, v) = tableViewport(i), v.content > v.visible else { continue }
            let zone = NSRect(x: frame.minX, y: frame.minY, width: v.visible, height: frame.height + TableLayout.margin)
            if zone.contains(point) { return i }
        }
        return nil
    }

    /// Un glisser horizontal (trackpad à deux doigts, molette avec ⇧) sur un tableau qui déborde : le tableau défile,
    /// pas la page. Le sens est choisi au premier mouvement du geste et gardé jusqu'à sa fin (inertie comprise).
    /// Rend `false` quand la page doit défiler.
    func scrollTable(with event: NSEvent, at point: CGPoint) -> Bool {
        var dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        if !event.hasPreciseScrollingDeltas {
            dx *= 10
            dy *= 10
        }
        let wheel = event.phase == [] && event.momentumPhase == []
        // Molette avec ⇧ : défilement horizontal, si macOS ne l'a pas déjà tourné.
        if wheel, event.modifierFlags.contains(.shift), dx == 0 { (dx, dy) = (dy, 0) }
        if wheel || event.phase.contains(.began) || event.phase.contains(.mayBegin) { tableScrollLock = nil }
        if tableScrollLock == nil {
            guard dx != 0 || dy != 0 else { return false }
            if abs(dx) > abs(dy), let i = overflowingTable(at: point) { tableScrollLock = i } else { tableScrollLock = -1 }
        }
        guard let i = tableScrollLock, i >= 0, i < analysis.tables.count else { return false }
        scrollTable(i, by: -dx)
        updateTableHover(at: point)
        return true
    }

    /// Le cadre de la barre de défilement sous le tableau `i` (piste entière, un peu plus haute pour la viser).
    private func tableScrollbarZone(_ i: Int) -> NSRect? {
        guard let frame = tableFrame(i), let (_, v) = tableViewport(i), v.content > v.visible else { return nil }
        return NSRect(x: frame.minX, y: frame.maxY, width: v.visible,
                      height: TableLayout.scrollbarGap + TableLayout.scrollbarHeight + 3)
    }

    /// Un clic sur la barre de défilement d'un tableau : glisser son curseur fait défiler le tableau ; un clic à côté
    /// du curseur l'y amène. Rend `false` ailleurs.
    func trackTableScrollbar(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard documentKind.isMarkdown, !isRaw, analysis.lines.length == storage.length,
              let i = analysis.tables.indices.first(where: { tableScrollbarZone($0)?.contains(point) == true }),
              let zone = tableScrollbarZone(i), let (_, v) = tableViewport(i),
              let thumb = TableScroll.thumb(offset: v.offset, content: v.content, visible: v.visible),
              let window = textView.window else { return false }
        let thumbX = zone.minX + thumb.x
        if point.x < thumbX || point.x > thumbX + thumb.width {
            setTableOffset(i, TableScroll.offset(draggingThumbBy: point.x - (thumbX + thumb.width / 2), from: v.offset,
                                                 content: v.content, visible: v.visible))
        }
        let startX = point.x, startOffset = tableOffset(i)
        while let e = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), e.type == .leftMouseDragged {
            let x = textView.convert(e.locationInWindow, from: nil).x
            setTableOffset(i, TableScroll.offset(draggingThumbBy: x - startX, from: startOffset, content: v.content, visible: v.visible))
        }
        return true
    }

    /// Le pointeur bouge sur la zone de texte : les « + » apparaissent près du tableau survolé.
    func updateTableHover(at point: CGPoint) {
        var found: (Int, NSRect)?
        if !isRaw, analysis.lines.length == storage.length {
            for i in analysis.tables.indices {
                guard let frame = tableFrame(i) else { continue }
                let zone = NSRect(x: frame.minX, y: frame.minY, width: frame.width + 28, height: frame.height + 28)
                if zone.contains(point) {
                    found = (i, frame)
                    break
                }
            }
        }
        hoveredTable = found?.0
        tableAddRow.isHidden = found == nil
        tableAddColumn.isHidden = found == nil
        guard let (i, frame) = found else { return }
        // Un tableau qui déborde : le « + » des lignes passe sous la barre de défilement ; celui des colonnes n'apparaît
        // qu'au bout du tableau (il ajoute une colonne à la fin).
        let v = tableViewport(i)?.viewport
        let scroll = v.map { $0.content > $0.visible } ?? false
        let atEnd = v.map { $0.offset >= $0.content - $0.visible - 0.5 } ?? true
        let below = scroll ? TableLayout.scrollbarGap + TableLayout.scrollbarHeight : 0
        tableAddRow.frame = NSRect(x: frame.minX, y: frame.maxY + 4 + below, width: frame.width, height: 16)
        tableAddColumn.frame = NSRect(x: frame.maxX + 4, y: frame.minY, width: 16, height: frame.height)
        tableAddColumn.isHidden = !atEnd
    }

    func hideTableButtons() {
        tableAddRow.isHidden = true
        tableAddColumn.isHidden = true
    }

    @objc func addTableRow(_ sender: Any?) {
        guard let i = hoveredTable, i < analysis.tables.count else { return }
        let t = analysis.tables[i]
        let caret = t.rows[t.rows.count - 1].cells[0].content.location
        if let edit = EditRules.insertRow(at: t.rows.count, of: t, caret: caret, in: analysis) { apply(edit) }
        hideTableButtons()
    }

    @objc func addTableColumn(_ sender: Any?) {
        guard let i = hoveredTable, i < analysis.tables.count else { return }
        let t = analysis.tables[i]
        if let edit = EditRules.insertColumn(at: t.columnCount, of: t, caret: textView.selectedRange().location, in: analysis) {
            apply(edit)
        }
        hideTableButtons()
    }

    /// Le menu du clic droit dans une cellule : insérer une ligne ou une colonne, supprimer, aligner la colonne.
    func tableMenu(at p: Int) -> NSMenu? {
        guard !isRaw, analysis.lines.length == storage.length else { return nil }
        let p = analysis.hidden.normalize(p)
        guard let spot = analysis.tableSpot(at: p) else { return nil }
        let t = analysis.tables[spot.table]
        let menu = NSMenu()
        func item(_ title: String, _ make: @escaping (Analysis, TableBlock, Int) -> Edit?) -> NSMenuItem {
            MenuAction.item(localized(title)) { [weak self] in
                guard let self, spot.table < self.analysis.tables.count else { return }
                if let edit = make(self.analysis, self.analysis.tables[spot.table], self.textView.selectedRange().location) {
                    self.apply(edit)
                }
            }
        }
        menu.addItem(item("Insert Row Above") { EditRules.insertRow(at: spot.row, of: $1, caret: $2, in: $0) })
        menu.addItem(item("Insert Row Below") { EditRules.insertRow(at: spot.row + 1, of: $1, caret: $2, in: $0) })
        menu.addItem(item("Insert Column Left") { EditRules.insertColumn(at: spot.cell, of: $1, caret: $2, in: $0) })
        menu.addItem(item("Insert Column Right") { EditRules.insertColumn(at: spot.cell + 1, of: $1, caret: $2, in: $0) })
        menu.addItem(.separator())
        menu.addItem(item("Delete Row") { EditRules.deleteRow(spot.row, of: $1, caret: $2, in: $0) })
        menu.addItem(item("Delete Column") { EditRules.deleteColumn(spot.cell, of: $1, caret: $2, in: $0) })
        menu.addItem(.separator())
        let align = NSMenuItem(title: localized("Align Column"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let current = spot.cell < t.alignments.count ? t.alignments[spot.cell] : .none
        for (title, value) in [("Left", TableAlignment.left), ("Center", .center), ("Right", .right)] {
            let i = item(title) { EditRules.setAlignment(value, column: spot.cell, of: $1, caret: $2, in: $0) }
            i.state = current == value || (value == .left && current == .none) ? .on : .off
            sub.addItem(i)
        }
        align.submenu = sub
        menu.addItem(align)
        // Le curseur va dans la cellule cliquée : les commandes s'y appliquent.
        if textView.selectedRange().length == 0 { textView.setSelectedRange(NSRange(location: p, length: 0)) }
        return menu
    }

    /// Coller du texte dans une cellule (une ligne, barres protégées). Rend `false` hors d'un tableau.
    func pasteInTable(_ text: String) -> Bool {
        guard !isRaw, analysis.lines.length == storage.length,
              let edit = EditRules.pasteInTable(text, selection: textView.selectedRange(), in: analysis) else { return false }
        apply(edit)
        return true
    }
}
