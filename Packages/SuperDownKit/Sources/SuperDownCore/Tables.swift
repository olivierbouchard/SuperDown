import Foundation

/// L'alignement d'une colonne, lu sur la ligne `| --- |` (`:---`, `:---:`, `---:`).
public enum TableAlignment: Hashable, Sendable {
    case none, left, center, right
}

/// Une cellule d'une ligne de tableau.
public struct TableCell: Hashable, Sendable {
    /// Entre deux `|` (ou le bord de la ligne), blancs compris.
    public var range: NSRange
    /// Le texte de la cellule, sans ses blancs de bord. Cellule vide : longueur 0, juste après sa première espace.
    public var content: NSRange
    /// Le caractère juste avant le contenu, laissé visible (transparent) : la place du curseur au début de la
    /// cellule, distincte de la fin de la cellule d'avant. `nil` pour la première cellule (le début de ligne en
    /// tient lieu) et quand une seule barre sépare les cellules (`|a|b|`).
    public var slot: Int?
}

/// Une ligne de tableau (en-tête, ligne `| --- |` ou ligne du corps).
public struct TableRow: Hashable, Sendable {
    public var line: Int
    public var cells: [TableCell]
    public var leadingPipe: Bool
    public var trailingPipe: Bool
}

/// Un tableau GFM : la première ligne est l'en-tête, la deuxième la ligne `| --- |` (cachée).
public struct TableBlock: Hashable, Sendable {
    public var startLine: Int
    public var endLine: Int
    public var alignments: [TableAlignment]
    /// L'en-tête puis les lignes du corps (sans la ligne `| --- |`).
    public var rows: [TableRow]
    public var delimiter: TableRow

    public var delimiterLine: Int { startLine + 1 }
    public var columnCount: Int { alignments.count }
}

/// Une position dans un tableau : le tableau, la ligne (0 : en-tête) et la cellule.
public struct TableSpot: Equatable, Sendable {
    public var table: Int
    public var row: Int
    public var cell: Int
}

extension Analysis {
    /// Le tableau qui contient la ligne `l` (sa ligne `| --- |` comprise).
    public func table(containing l: Int) -> TableBlock? {
        tables.first { $0.startLine <= l && l <= $0.endLine }
    }

    /// La cellule où se trouve la position `p` (contenu, bords compris ; avec `padding`, ses blancs de bord aussi),
    /// s'il y en a une.
    public func tableSpot(at p: Int, padding: Bool = false) -> TableSpot? {
        let l = lines.line(containing: p)
        guard styles[l].kind == .table, let ti = tables.firstIndex(where: { $0.startLine <= l && l <= $0.endLine }),
              let ri = tables[ti].rows.firstIndex(where: { $0.line == l }) else { return nil }
        let cells = tables[ti].rows[ri].cells
        if let ci = cells.firstIndex(where: { $0.content.location <= p && p <= $0.content.upperBound }) {
            return TableSpot(table: ti, row: ri, cell: ci)
        }
        if padding, let ci = cells.firstIndex(where: { $0.range.location <= p && p <= $0.range.upperBound }) {
            return TableSpot(table: ti, row: ri, cell: ci)
        }
        return nil
    }
}

// MARK: Découpage d'une ligne

enum TableSplitter {
    /// Découpe une ligne de tableau (de `start` à `end`, débuts de citation et de liste exclus) sur les `|` non
    /// protégés. Comme GFM, un `|` dans du code sépare aussi les cellules, sauf protégé (`\|`).
    static func row(_ s: NSString, line: Int, start: Int, end: Int) -> TableRow {
        var i = start
        while i < end, isBlank(s.character(at: i)) { i += 1 }
        var e = end
        while e > i, isBlank(s.character(at: e - 1)) { e -= 1 }
        var pipes: [Int] = []
        var k = i
        while k < e {
            let c = s.character(at: k)
            if c == 0x5C { k += 2; continue } // \
            if c == 0x7C { pipes.append(k) } // |
            k += 1
        }
        let leading = pipes.first == i
        let trailing = pipes.last == e - 1 && e - 1 > i || (pipes.count == 1 && !leading && pipes[0] == e - 1)
        var bounds = pipes
        if leading { bounds.removeFirst() }
        if trailing, !bounds.isEmpty { bounds.removeLast() }
        var cells: [TableCell] = []
        var cellStart = leading ? i + 1 : start
        for b in bounds + [trailing ? e - 1 : end] {
            let range = NSRange(location: cellStart, length: max(0, b - cellStart))
            cells.append(TableCell(range: range, content: content(of: range, in: s), slot: nil))
            cellStart = b + 1
        }
        for c in cells.indices.dropFirst() {
            let previousEnd = cells[c - 1].content.upperBound
            if cells[c].content.location - previousEnd >= 2 { cells[c].slot = cells[c].content.location - 1 }
        }
        return TableRow(line: line, cells: cells, leadingPipe: leading, trailingPipe: trailing)
    }

    /// Le texte d'une cellule sans ses blancs de bord ; vide : juste après sa première espace.
    static func content(of r: NSRange, in s: NSString) -> NSRange {
        var a = r.location
        var b = r.upperBound
        while a < b, isBlank(s.character(at: a)) { a += 1 }
        while b > a, isBlank(s.character(at: b - 1)) { b -= 1 }
        if a == b { return NSRange(location: r.location + min(1, r.length), length: 0) }
        // Un `\` final protège l'espace qui suit (`a\ `) : il reste dans la cellule.
        return NSRange(location: a, length: b - a)
    }

    static func alignment(_ s: NSString, _ cell: TableCell) -> TableAlignment {
        guard cell.content.length > 0 else { return .none }
        let left = s.character(at: cell.content.location) == 0x3A
        let right = s.character(at: cell.content.upperBound - 1) == 0x3A
        switch (left, right) {
        case (true, true): return .center
        case (true, false): return .left
        case (false, true): return .right
        default: return .none
        }
    }

    static func isBlank(_ c: unichar) -> Bool { c == 0x20 || c == 0x09 }
}

// MARK: Gestes

public extension EditRules {
    /// Une cellule vide écrite par l'app : aussi large que la cellule de la ligne `| --- |` (alignée sur elle).
    internal static func emptyCell(_ t: TableBlock, column c: Int) -> String {
        let width = c < t.delimiter.cells.count ? t.delimiter.cells[c].range.length : 5
        return String(repeating: " ", count: max(2, width))
    }

    /// Une nouvelle ligne vide de `t` (sans fin de ligne).
    internal static func emptyRow(_ t: TableBlock) -> String {
        "|" + (0..<t.columnCount).map { emptyCell(t, column: $0) + "|" }.joined()
    }

    /// Le début de ligne (citation, liste) à recopier devant une nouvelle ligne du tableau.
    internal static func rowIndent(_ t: TableBlock, in a: Analysis) -> String {
        let l = t.startLine
        let first = t.rows[0].cells.first?.range.location ?? a.lines.starts[l]
        let start = a.lines.starts[l]
        var end = first - (t.rows[0].leadingPipe ? 1 : 0)
        while end > start, TableSplitter.isBlank(a.string.character(at: end - 1)) { end -= 1 }
        var prefix = a.string.substring(with: NSRange(location: start, length: max(0, end - start)))
        if !prefix.isEmpty, !prefix.hasSuffix(" ") { prefix += " " }
        return prefix
    }

    /// La place du curseur dans une cellule : la fin de son texte.
    internal static func cellEnd(row: TableRow, cell c: Int) -> Int {
        let c = min(c, row.cells.count - 1)
        return row.cells[c].content.upperBound
    }

    /// Tab (`backward` faux) ou ⇧Tab dans un tableau : la cellule suivante ou précédente. Tab dans la dernière
    /// cellule ajoute une ligne. Rend `nil` hors d'un tableau.
    static func tableTab(at p: Int, backward: Bool, in a: Analysis) -> Edit? {
        guard let spot = a.tableSpot(at: p) else {
            return a.styles[a.lines.line(containing: p)].kind == .table ? Edit([], caret: p) : nil
        }
        let t = a.tables[spot.table]
        let row = t.rows[spot.row]
        if backward {
            if spot.cell > 0 { return Edit([], caret: cellEnd(row: row, cell: spot.cell - 1)) }
            guard spot.row > 0 else { return Edit([], caret: p) }
            let previous = t.rows[spot.row - 1]
            return Edit([], caret: cellEnd(row: previous, cell: previous.cells.count - 1))
        }
        if spot.cell + 1 < row.cells.count, spot.cell + 1 < max(t.columnCount, 1) {
            return Edit([], caret: cellEnd(row: row, cell: spot.cell + 1))
        }
        if spot.cell + 1 < t.columnCount {
            // Ligne trop courte (venue d'ailleurs) : ses cellules manquantes sont écrites.
            return completeRow(row, of: t, upTo: spot.cell + 1, in: a)
        }
        if spot.row + 1 < t.rows.count { return Edit([], caret: cellEnd(row: t.rows[spot.row + 1], cell: 0)) }
        return insertRow(at: t.rows.count, of: t, caret: t.rows[spot.row].cells[0].content.location, in: a)
    }

    /// Écrit les cellules qui manquent à une ligne trop courte, jusqu'à la colonne `c`, et y place le curseur.
    internal static func completeRow(_ row: TableRow, of t: TableBlock, upTo c: Int, in a: Analysis) -> Edit {
        let end = a.lines.contentEnds[row.line]
        var text = row.trailingPipe ? "" : " |"
        var caret = end
        for k in row.cells.count...c {
            if k == c { caret = end + (text as NSString).length + 1 }
            text += emptyCell(t, column: k) + "|"
        }
        return Edit([Edit.Change(NSRange(location: end, length: 0), text)], caret: caret)
    }

    /// Entrée dans un tableau : la cellule du dessous ; depuis la dernière ligne, un paragraphe sous le tableau.
    /// ⇧Entrée ne fait rien (une cellule n'a qu'une ligne).
    internal static func tableNewline(at p: Int, soft: Bool, in a: Analysis) -> Edit {
        guard !soft, let spot = a.tableSpot(at: p) else { return Edit([], caret: p) }
        let t = a.tables[spot.table]
        if spot.row + 1 < t.rows.count {
            return Edit([], caret: cellEnd(row: t.rows[spot.row + 1], cell: spot.cell))
        }
        let ending = lineEnding(in: a)
        return insert(ending + ending, at: a.lines.contentEnds[t.endLine])
    }

    /// Retour arrière (`forward` faux) ou Suppr dans un tableau : au bord d'une cellule, rien (les barres ne
    /// s'effacent jamais caractère par caractère).
    internal static func tableDeletion(at p: Int, forward: Bool, in a: Analysis) -> Edit? {
        guard let spot = a.tableSpot(at: p) else { return Edit([], caret: p) }
        let cell = a.tables[spot.table].rows[spot.row].cells[spot.cell]
        if forward ? p >= cell.content.upperBound : p <= cell.content.location { return Edit([], caret: p) }
        return nil
    }

    /// Les caractères d'un tableau qui ne sont pas du texte de cellule (barres, ligne `| --- |`, fins de ligne) ne
    /// s'effacent pas avec une sélection, sauf si elle couvre tout le tableau.
    internal static func protectTables(_ del: inout IndexSet, _ r: NSRange, in a: Analysis) {
        let lines = a.lines
        for t in a.tables {
            let whole = NSRange(location: lines.starts[t.startLine], length: lines.contentEnds[t.endLine] - lines.starts[t.startLine])
            guard NSIntersectionRange(whole, r).length > 0 else { continue }
            if r.location <= whole.location, r.upperBound >= whole.upperBound { continue }
            var structure = IndexSet(integersIn: whole.location..<whole.upperBound)
            for row in t.rows {
                for cell in row.cells { structure.remove(integersIn: cell.content.location..<cell.content.upperBound) }
            }
            del.subtract(structure)
        }
    }

    /// Insère `text` en `p`, dans une cellule : une espace est ajoutée de chaque côté si la cellule n'en a pas
    /// (`| texte |`). Rend aussi le décalage dû à l'espace ajoutée devant (0 ou 1).
    internal static func cellInsertion(_ text: String, at p: Int, in a: Analysis) -> (edit: Edit, shift: Int)? {
        guard let spot = a.tableSpot(at: p, padding: true) else { return nil }
        let row = a.tables[spot.table].rows[spot.row]
        let cell = row.cells[spot.cell]
        let str = a.string
        let lead = cell.range.location > a.lines.starts[row.line] && str.character(at: cell.range.location - 1) == 0x7C
            && (cell.range.length == 0 || !TableSplitter.isBlank(str.character(at: cell.range.location)))
        let trail = cell.range.upperBound < str.length && str.character(at: cell.range.upperBound) == 0x7C
            && (cell.range.length == 0 || !TableSplitter.isBlank(str.character(at: cell.range.upperBound - 1)))
        // Les espaces de bord se collent au texte quand elles tombent au même endroit que lui.
        let before = lead && p == cell.range.location ? " " : ""
        let after = trail && p == cell.range.upperBound ? " " : ""
        var changes = [Edit.Change(NSRange(location: p, length: 0), before + text + after)]
        if lead, before.isEmpty { changes.append(Edit.Change(NSRange(location: cell.range.location, length: 0), " ")) }
        if trail, after.isEmpty { changes.append(Edit.Change(NSRange(location: cell.range.upperBound, length: 0), " ")) }
        let shift = lead ? 1 : 0
        return (Edit(changes, caret: p + shift + (text as NSString).length), shift)
    }

    /// Une frappe dans une cellule : seuls les signes protégés et les raccourcis de mise en forme (dans la
    /// cellule) ; une espace de chaque côté si la cellule n'en a pas. Dans du code, seule la barre est protégée
    /// (elle séparerait les cellules). Rend `nil` pour une frappe ordinaire.
    internal static func tableTyped(_ s: String, _ ch: Character, at p: Int, inCode: Bool, in a: Analysis) -> [Edit]? {
        guard let spot = a.tableSpot(at: p, padding: true) else { return [] }
        let cell = a.tables[spot.table].rows[spot.row].cells[spot.cell]
        if ch == " ", cell.content.length > 0, p >= cell.content.upperBound, var e = cellInsertion(s, at: p, in: a)?.edit {
            // Une espace en fin de cellule est un blanc de bord, caché : la frappe suivante se fait après elle.
            e.caretAfterMarks = true
            return [e]
        }
        let visible = a.visibleCharacters(NSRange(location: cell.content.location, length: p - cell.content.location))
        let start = min(p, cell.content.location)
        let source = a.string.substring(with: NSRange(location: start, length: max(p, cell.content.upperBound) - start))
        let offset = p - start
        let candidate = (source as NSString).replacingCharacters(in: NSRange(location: offset, length: 0), with: s)
        let parsed = Analyzer.analyze(candidate as NSString)
        let exempt = literalExemptRanges(candidate, in: parsed).contains { NSLocationInRange(offset, $0) }
            || a.equations.contains { $0.latexRange.location <= p && p <= $0.latexRange.upperBound }
        let convert = !inCode && !exempt && "*_`~=".contains(ch)
            ? inlineShortcut(ch, before: visible, at: p, in: a) : nil
        let special = ch == "|" || (!inCode && !exempt && escapedWhenFormatting.contains(ch)
            && parsed.rawHidden.contains { NSLocationInRange(offset, $0.range) })
        guard let insertion = cellInsertion(special || convert != nil ? "\\" + s : s, at: p, in: a) else { return [] }
        var first = insertion.edit
        let shift = insertion.shift
        if exempt { first.caretAfterMarks = true }
        if !special, convert == nil, !exempt, first.changes.count == 1, first.changes[0].replacement == s { return nil }
        guard var convert = convert else { return [first] }
        // Le raccourci a été calculé sans l'espace ajoutée devant la cellule.
        convert.changes = convert.changes.map { Edit.Change(NSRange(location: $0.range.location + shift, length: $0.range.length), $0.replacement) }
        convert.caret += shift
        return [first, convert]
    }

    /// Un texte mis sur une seule ligne (les fins de ligne deviennent des espaces), barres protégées.
    static func cellText(_ text: String) -> String {
        var flat = ""
        var previous: Character = " "
        for ch in text {
            let c: Character = ch.isNewline ? " " : ch
            if c == "|", previous != "\\" { flat += "\\" }
            flat.append(c)
            previous = c
        }
        return flat
    }

    /// Coller du texte dans une cellule : sur une seule ligne (les fins de ligne deviennent des espaces), barres
    /// protégées, une espace de chaque côté si la cellule n'en a pas. Rend `nil` hors d'une cellule, ou si la
    /// sélection déborde de la cellule.
    static func pasteInTable(_ text: String, selection r: NSRange, in a: Analysis) -> Edit? {
        guard let spot = a.tableSpot(at: r.location) else { return nil }
        let cell = a.tables[spot.table].rows[spot.row].cells[spot.cell]
        guard r.upperBound <= cell.content.upperBound else { return nil }
        let flat = cellText(text)
        guard r.length > 0 else { return cellInsertion(flat, at: r.location, in: a)?.edit }
        // La sélection part d'abord, puis le texte entre dans ce qui reste de la cellule.
        let removed = Edit([Edit.Change(r, "")], caret: r.location)
        let rest = Analyzer.analyze(removed.applied(to: a.string as String) as NSString)
        guard let insert = cellInsertion(flat, at: r.location, in: rest)?.edit else { return nil }
        var changes = [Edit.Change(r, "")]
        for c in insert.changes {
            // Positions du texte d'après l'effacement → texte d'avant.
            let loc = c.range.location >= r.location ? c.range.location + r.length : c.range.location
            if loc == r.upperBound || c.range.location == r.location {
                changes[0].replacement += c.replacement
            } else {
                changes.append(Edit.Change(NSRange(location: loc, length: c.range.length), c.replacement))
            }
        }
        return Edit(changes, caret: insert.caret)
    }

    // MARK: Créer, lignes et colonnes

    /// `/table` : un tableau de 3 colonnes × 2 lignes (en-tête + une ligne), écrit aligné, le curseur dans la
    /// première cellule. Il prend une ligne vide, sinon il se range après le bloc du curseur.
    static func insertTable(at p: Int, in a: Analysis) -> Edit {
        let lines = a.lines
        let ending = lineEnding(in: a)
        let empty = "|     |     |     |"
        let table = [empty, "| --- | --- | --- |", empty].joined(separator: ending)
        let l = lines.line(containing: p)
        let s = a.styles[l]
        let blank = lines.content(l).allSatisfy { $0 == " " || $0 == "\t" }
        if s.kind == .empty || (blank && lines.count == 1) {
            let r = NSRange(location: lines.starts[l], length: lines.contentEnds[l] - lines.starts[l])
            return Edit([Edit.Change(r, table)], caret: r.location + 2)
        }
        let last = s.isHidden ? l : a.blockLines(containing: l).upperBound
        let at = lines.contentEnds[last]
        var text = ending + ending + table
        let caret = at + (ending as NSString).length * 2 + 2
        if last + 1 < lines.count, !lines.content(last + 1).allSatisfy({ $0 == " " || $0 == "\t" }) { text += ending }
        return Edit([Edit.Change(NSRange(location: at, length: 0), text)], caret: caret)
    }

    /// Ajoute une ligne vide à la place `index` (0 : au-dessus de l'en-tête, qui devient une ligne du corps). Le
    /// curseur va dans la nouvelle ligne, dans la colonne où il était.
    static func insertRow(at index: Int, of t: TableBlock, caret: Int, in a: Analysis) -> Edit? {
        let lines = a.lines
        let ending = lineEnding(in: a)
        let row = rowIndent(t, in: a) + emptyRow(t)
        let column = tableColumn(of: caret, in: t, a) ?? 0
        let offset = (row as NSString).length - (emptyRow(t) as NSString).length
        func caretInRow(at start: Int) -> Int {
            var x = start + offset + 1
            for c in 0..<min(column, t.columnCount - 1) { x += (emptyCell(t, column: c) as NSString).length + 1 }
            return x + 1
        }
        if index == 0 {
            // L'en-tête devient une ligne du corps : la nouvelle ligne et la ligne `| --- |` passent devant lui.
            let header = NSRange(location: lines.starts[t.startLine], length: lines.contentEnds[t.delimiterLine] - lines.starts[t.startLine])
            let headerText = lines.content(t.startLine)
            let delimiterText = lines.content(t.delimiterLine)
            return Edit([Edit.Change(header, row + ending + delimiterText + ending + headerText)], caret: caretInRow(at: header.location))
        }
        let afterLine = index - 1 == 0 ? t.delimiterLine : t.rows[min(index - 1, t.rows.count - 1)].line
        let at = lines.contentEnds[afterLine]
        return Edit([Edit.Change(NSRange(location: at, length: 0), ending + row)], caret: caretInRow(at: at + (ending as NSString).length))
    }

    /// Supprime une ligne. L'en-tête est remplacé par la première ligne du corps ; sans elle, le tableau part.
    static func deleteRow(_ index: Int, of t: TableBlock, caret: Int, in a: Analysis) -> Edit? {
        let lines = a.lines
        let column = tableColumn(of: caret, in: t, a) ?? 0
        if index == 0 {
            guard t.rows.count > 1 else { return deleteBlock(line: t.startLine, in: a) }
            let next = t.rows[1]
            let headerRange = NSRange(location: lines.starts[t.startLine], length: lines.contentEnds[t.startLine] - lines.starts[t.startLine])
            let removed = NSRange(location: lines.contentEnds[next.line - 1], length: lines.contentEnds[next.line] - lines.contentEnds[next.line - 1])
            let c = min(column, next.cells.count - 1)
            // Le texte de la ligne prend la place de l'en-tête : le curseur y va, dans sa colonne.
            return Edit([Edit.Change(headerRange, lines.content(next.line)), Edit.Change(removed, "")],
                        caret: headerRange.location + next.cells[c].content.upperBound - lines.starts[next.line])
        }
        guard index < t.rows.count else { return nil }
        let row = t.rows[index]
        let removed = NSRange(location: lines.contentEnds[row.line - 1], length: lines.contentEnds[row.line] - lines.contentEnds[row.line - 1])
        return Edit([Edit.Change(removed, "")], caret: cellEnd(row: t.rows[index - 1], cell: column))
    }

    /// Ajoute une colonne vide à la place `index` : chaque ligne du tableau est réécrite (une seule annulation). Le
    /// curseur reste dans sa cellule.
    static func insertColumn(at index: Int, of t: TableBlock, caret: Int, in a: Analysis) -> Edit? {
        var changes: [Edit.Change] = []
        for row in [t.rows[0], t.delimiter] + t.rows.dropFirst() where index <= row.cells.count && !row.cells.isEmpty {
            let cell = row.line == t.delimiterLine ? " --- " : "     "
            if index == 0 {
                let at = row.cells[0].range.location
                changes.append(Edit.Change(NSRange(location: at, length: 0), row.leadingPipe ? cell + "|" : "|" + cell + "| "))
            } else if index == row.cells.count, !row.trailingPipe {
                changes.append(Edit.Change(NSRange(location: row.cells[index - 1].range.upperBound, length: 0), " |" + cell + "|"))
            } else {
                changes.append(Edit.Change(NSRange(location: row.cells[index - 1].range.upperBound + 1, length: 0), cell + "|"))
            }
        }
        guard !changes.isEmpty else { return nil }
        return Edit(changes, caret: mapped(caret, through: changes))
    }

    /// Supprime une colonne de chaque ligne ; la dernière colonne emporte le tableau.
    static func deleteColumn(_ index: Int, of t: TableBlock, caret: Int, in a: Analysis) -> Edit? {
        guard t.columnCount > 1 else { return deleteBlock(line: t.startLine, in: a) }
        var changes: [Edit.Change] = []
        for row in [t.rows[0], t.delimiter] + t.rows.dropFirst() where index < row.cells.count {
            let cell = row.cells[index]
            if row.cells.count == 2, !row.leadingPipe, !row.trailingPipe {
                // `a | b` : la barre reste, sinon ce ne serait plus un tableau.
                changes.append(Edit.Change(cell.range, ""))
            } else if index == row.cells.count - 1, !row.trailingPipe {
                let start = row.cells[index - 1].range.upperBound
                changes.append(Edit.Change(NSRange(location: start, length: cell.range.upperBound - start), ""))
            } else {
                changes.append(Edit.Change(NSRange(location: cell.range.location, length: cell.range.length + 1), ""))
            }
        }
        guard !changes.isEmpty else { return nil }
        return Edit(changes, caret: mapped(caret, through: changes))
    }

    /// Aligne une colonne : seule sa cellule de la ligne `| --- |` change (ses `:`).
    static func setAlignment(_ alignment: TableAlignment, column c: Int, of t: TableBlock, caret: Int, in a: Analysis) -> Edit? {
        guard c < t.delimiter.cells.count else { return nil }
        let content = t.delimiter.cells[c].content
        let old = a.string.substring(with: content)
        let dashes = old.filter { $0 != ":" }
        let new: String
        switch alignment {
        case .none, .left: new = dashes.isEmpty ? "---" : dashes
        case .center: new = ":" + dashes + ":"
        case .right: new = dashes + ":"
        }
        guard new != old else { return Edit([], caret: caret) }
        let changes = [Edit.Change(content, new)]
        return Edit(changes, caret: mapped(caret, through: changes))
    }

    /// La colonne de la position `p` dans le tableau `t`.
    internal static func tableColumn(of p: Int, in t: TableBlock, _ a: Analysis) -> Int? {
        let l = a.lines.line(containing: p)
        guard let row = t.rows.first(where: { $0.line == l }) else { return nil }
        return row.cells.firstIndex { $0.content.location <= p && p <= $0.content.upperBound }
            ?? row.cells.lastIndex { $0.range.location <= p }
    }

    /// Une position du texte d'avant, dans le texte d'après (un ajout à la position même passe devant elle).
    internal static func mapped(_ p: Int, through changes: [Edit.Change]) -> Int {
        var q = p
        for c in changes {
            if c.range.upperBound <= p, !(c.range.length == 0 && c.range.location == p) {
                q += (c.replacement as NSString).length - c.range.length
            } else if c.range.location < p {
                q = c.range.location + (c.replacement as NSString).length + (q - p)
            }
        }
        return q
    }
}
