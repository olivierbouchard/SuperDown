import AppKit
import CoreText
import SuperDownCore

/// Les bords des colonnes d'un tableau, depuis le début du texte de la ligne (n + 1 valeurs), communs à toutes ses
/// lignes : quand une colonne s'élargit, ils changent sur place, et les lignes gardent leurs attributs (TextKit n'a
/// pas à reprendre les 200 lignes d'un tableau une à une, mesuré). Lus au dessin, sur le fil principal.
nonisolated final class TableGrid: @unchecked Sendable {
    var columns: [CGFloat]
    /// Le défilement horizontal demandé (issue #9) : la largeur cachée à gauche, bornée au dessin
    /// (`BlockLayoutFragment.tableViewport`). Jamais écrit dans le texte.
    var offset: CGFloat = 0
    /// Dans la copie imprimée (Q142) : le tableau est montré en entier, sans défilement ni barre (il est réduit au
    /// dessin pour tenir dans la page, `PrintPageView`).
    var printsWhole = false
    init(_ columns: [CGFloat]) { self.columns = columns }
}

/// Ce que le fragment d'une ligne de tableau dessine : la grille et le fond de l'en-tête.
nonisolated struct TableRowGeometry: Equatable, Sendable {
    /// La grille du tableau (commune à ses lignes).
    let grid: TableGrid
    var columns: [CGFloat] { grid.columns }
    var header: Bool
    /// Première ligne (trait du haut) et dernière ligne du tableau.
    var first: Bool
    var last: Bool
    /// Marge au-dessus de la grille (première ligne), dans la hauteur du fragment.
    var top: CGFloat
    /// Marge intérieure sous le texte : le bas de la grille est là (l'espace après le dernier paragraphe du texte
    /// est ignoré par TextKit 2, il ne peut pas servir de repère).
    var below: CGFloat

    static func == (a: TableRowGeometry, b: TableRowGeometry) -> Bool {
        a.grid === b.grid && a.header == b.header && a.first == b.first && a.last == b.last && a.top == b.top
            && a.below == b.below
    }
}

/// La mise en page des tableaux : cellules sur une ligne, dans le texte de la page (décision 0.3.0, point 5).
///
/// Chaque colonne prend la largeur de sa cellule la plus large. Le dernier caractère caché avant chaque cellule
/// reçoit un crénage qui pousse la cellule au début de sa colonne (ou à droite, au centre) ; la place du curseur
/// au début de la cellule (`TableCell.slot`) vient juste après lui, donc le curseur s'y dessine au bon endroit. La
/// première cellule est placée par le retrait de son paragraphe. Rien n'est écrit dans le texte.
enum TableLayout {
    static let padding: CGFloat = 10
    static let verticalPadding: CGFloat = 6
    static let margin: CGFloat = 8
    /// La barre de défilement d'un tableau trop large : sous la grille, dans la marge du bas.
    nonisolated static let scrollbarGap: CGFloat = 2
    nonisolated static let scrollbarHeight: CGFloat = 4

    /// Largeur minimale du texte d'une colonne (un tableau vide reste lisible).
    static func minimumWidth(_ theme: EditorTheme) -> CGFloat { theme.fontSize * 4 }

    /// Largeur d'un passage du texte tel qu'il est mis en forme (sans crénage des colonnes, mais avec celui des
    /// équations `$…$`), comme TextKit 2 le mesure.
    static func width(of r: NSRange, in storage: NSTextStorage) -> CGFloat {
        guard r.length > 0 else { return 0 }
        let s = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: r))
        s.enumerateAttribute(.superDownEquation, in: NSRange(location: 0, length: s.length)) { value, sub, _ in
            if value == nil { s.removeAttribute(.kern, range: sub) }
        }
        let line = CTLineCreateWithAttributedString(s)
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
}

extension EditorController {
    /// Les passages mesurés d'une ligne de tableau : pour chaque cellule, la largeur de son texte (blancs cachés
    /// compris, jusqu'à la cellule suivante) et celle de sa place du curseur.
    struct RowWidths {
        var segments: [CGFloat]
        var slots: [CGFloat]
    }

    /// Mesure (ou relit dans le cache) une ligne de tableau. Le cache est indexé par le texte de la ligne : une
    /// frappe ne remesure que la ligne touchée.
    func rowWidths(_ row: TableRow) -> RowWidths {
        let lines = analysis.lines
        let key = (analysis.styles[row.line].tableHeader ? "#" : "-") + lines.content(row.line)
        if let w = tableRowWidths[key], w.segments.count == row.cells.count { return w }
        var w = RowWidths(segments: [], slots: [])
        for (k, cell) in row.cells.enumerated() {
            let end = k + 1 < row.cells.count ? (row.cells[k + 1].slot ?? row.cells[k + 1].content.location) : lines.contentEnds[row.line]
            w.segments.append(TableLayout.width(of: NSRange(location: cell.content.location, length: max(0, end - cell.content.location)), in: storage))
            w.slots.append(cell.slot.map { TableLayout.width(of: NSRange(location: $0, length: 1), in: storage) } ?? 0)
        }
        if tableRowWidths.count > 20_000 { tableRowWidths = [:] }
        tableRowWidths[key] = w
        return w
    }

    /// Met en page les tableaux qui touchent les lignes `range` (venant d'être remises en forme). Si la largeur
    /// d'une colonne change, toutes les lignes du tableau suivent (attributs seulement).
    func layoutTables(restyled range: Range<Int>) {
        guard !analysis.tables.isEmpty, !range.isEmpty else { return }
        for t in analysis.tables where (t.startLine..<(t.endLine + 1)).overlaps(range) {
            let rows = t.rows.filter { analysis.styles[$0.line].kind == .table }
            guard !rows.isEmpty else { continue }
            let widths = rows.map(rowWidths)
            let count = max(t.columnCount, rows.map(\.cells.count).max() ?? 0)
            var inner = [CGFloat](repeating: TableLayout.minimumWidth(theme), count: count)
            for w in widths {
                for (k, s) in w.segments.enumerated() { inner[k] = max(inner[k], s.rounded(.up)) }
            }
            var columns: [CGFloat] = [0]
            for k in 0..<count { columns.append(columns[k] + inner[k] + 2 * TableLayout.padding) }
            let gridColumns = Array(columns.prefix(max(t.columnCount, 1) + 1))
            // La grille du tableau : celle d'une ligne non remise en forme, mise à jour sur place si les colonnes ont
            // bougé ; les lignes non remises en forme ne sont alors reprises que si leurs crénages ou leurs retraits
            // changent (`layoutRow`).
            // Toutes ses lignes remises en forme : la grille d'avant (même première ligne) garde son défilement.
            let unchanged = rows.first { !range.contains($0.line) }
            let grid = unchanged.flatMap { decoration(at: $0.line)?.table?.grid } ?? tableGrids[t.startLine] ?? TableGrid(gridColumns)
            if tableGrids.count > 1_000 { tableGrids = [:] }
            tableGrids[t.startLine] = grid
            let moved = grid.columns != gridColumns
            grid.columns = gridColumns
            for (i, row) in rows.enumerated() where range.contains(row.line) || moved {
                layoutRow(row, of: t, widths: widths[i], inner: inner, columns: columns, grid: grid,
                          first: i == 0, last: i == rows.count - 1)
            }
            // La grille a changé sans que leurs attributs changent : les lignes sont redessinées. Leurs surfaces de
            // dessin (elles suivent la largeur du tableau) sont recalculées par la mise en page de la zone visible qui
            // suit la frappe (la ligne modifiée est remise en page), les autres en revenant à l'écran. Pas
            // d'invalidation de la mise en page du tableau : elle recréait les vues des lignes (Core Animation, mesuré).
            if moved, let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage {
                let lines = analysis.lines
                let start = lines.starts[t.startLine], end = lines.nextStarts[t.endLine]
                if let a = cs.location(cs.documentRange.location, offsetBy: start),
                   let b = cs.location(cs.documentRange.location, offsetBy: end), let r = NSTextRange(location: a, end: b) {
                    lm.invalidateRenderingAttributes(for: r)
                }
            }
        }
    }

    private func decoration(at l: Int) -> BlockDecoration? {
        let start = analysis.lines.starts[l]
        guard start < storage.length else { return nil }
        return storage.attribute(.superDownBlock, at: start, effectiveRange: nil) as? BlockDecoration
    }

    private func layoutRow(_ row: TableRow, of t: TableBlock, widths: RowWidths, inner: [CGFloat], columns: [CGFloat],
                           grid: TableGrid, first: Bool, last: Bool) {
        let lines = analysis.lines
        let s = analysis.styles[row.line]
        guard let old = decoration(at: row.line) else { return }
        func offset(_ k: Int) -> CGFloat {
            let free = max(0, inner[k] - widths.segments[k])
            switch k < t.alignments.count ? t.alignments[k] : .none {
            case .right: return free
            case .center: return free / 2
            case .none, .left: return 0
            }
        }
        // Début du texte de chaque cellule, depuis le début du texte de la ligne.
        let starts = (0..<row.cells.count).map { columns[$0] + TableLayout.padding + offset($0) }
        for k in 1..<max(1, row.cells.count) {
            let cell = row.cells[k]
            let carrier = (cell.slot ?? cell.content.location) - 1
            let natural = starts[k - 1] + widths.segments[k - 1] + widths.slots[k]
            // Quand une colonne s'élargit, toutes les lignes sont remises en page : les crénages qui ne bougent pas
            // (cellules avant cette colonne) ne sont pas reposés (le coût est dans les attributs, mesuré).
            let kern = starts[k] - natural
            guard storage.attribute(.kern, at: carrier, effectiveRange: nil) as? CGFloat != kern else { continue }
            storage.addAttribute(.kern, value: kern, range: NSRange(location: carrier, length: 1))
        }
        let ps = NSMutableParagraphStyle()
        ps.lineHeightMultiple = 1.2
        ps.lineBreakMode = .byClipping
        ps.firstLineHeadIndent = old.textStart + starts[0]
        ps.headIndent = old.textStart + TableLayout.padding
        let top = first ? TableLayout.margin : 0
        let bottom = last ? TableLayout.margin : 0
        // Marge intérieure : avant et après chaque ligne. Pour la première, celle du haut est dans la hauteur de la
        // ligne (TextKit 2 met l'excédent au-dessus du texte) : l'espace avant le premier paragraphe du texte est
        // ignoré, un tableau en tête de page la garderait sinon. Pas de hauteur imposée aux autres lignes : mesuré, elle
        // coûte de la RAM (document « tableaux » défilé 50 → 69 Mo, pic 115 → 150 Mo).
        if first {
            let font = theme.body
            ps.minimumLineHeight = ((font.ascender - font.descender + font.leading) * 1.2).rounded(.up) + TableLayout.verticalPadding
            ps.paragraphSpacingBefore = top
        } else {
            ps.paragraphSpacingBefore = TableLayout.verticalPadding
            // Une seule cellule, vide : rien de visible sur la ligne. En fin de fichier, sa fin de ligne est cachée
            // aussi, et la ligne (donc le curseur) s'écraserait (issue #22).
            if row.cells.count == 1, row.cells[0].content.length == 0 {
                ps.minimumLineHeight = EditorTheme.lineHeight(theme.body, multiple: ps.lineHeightMultiple)
            }
        }
        ps.paragraphSpacing = TableLayout.verticalPadding + bottom
        let d = BlockDecoration(style: s, textStart: old.textStart, blockStart: old.blockStart, quoteStart: old.quoteStart,
                                markerFont: old.markerFont)
        d.emptyContent = old.emptyContent
        let geometry = TableRowGeometry(grid: grid, header: s.tableHeader, first: first, last: last, top: top,
                                        below: TableLayout.verticalPadding)
        // Même grille, mêmes retraits : rien à reposer (la grille commune a déjà les nouvelles colonnes).
        if old.table == geometry, old.style == s,
           (storage.attribute(.paragraphStyle, at: lines.starts[row.line], effectiveRange: nil) as? NSParagraphStyle)?.isEqual(ps) == true {
            return
        }
        d.table = geometry
        let r = NSRange(location: lines.starts[row.line], length: lines.nextStarts[row.line] - lines.starts[row.line])
        storage.addAttributes([.paragraphStyle: ps, .superDownBlock: d], range: r)
    }
}
