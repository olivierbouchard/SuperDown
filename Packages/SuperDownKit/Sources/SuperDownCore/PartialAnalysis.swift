import Foundation

extension Analyzer {
    /// L'analyse du texte après une modification : seul le morceau touché est réanalysé, le reste de l'analyse
    /// d'avant est repris (décalé). Au moindre doute, analyse complète. `edited` et `delta` : ceux de
    /// `NSTextStorage` (la zone modifiée dans le nouveau texte, et la variation de longueur).
    public static func update(_ previous: Analysis, text: NSString, edited: NSRange, delta: Int,
                              resolveToggles: ([ToggleBlock]) -> [Bool]) -> Analysis {
        partial(previous, text: text, edited: edited, delta: delta, resolveToggles: resolveToggles)
            ?? analyze(text, resolveToggles: resolveToggles)
    }

    /// L'analyse partielle, ou `nil` quand elle n'est pas sûre.
    ///
    /// Le morceau réanalysé va d'une « coupure » à une autre. Une coupure est le début d'une ligne qui commence un
    /// bloc à coup sûr : la ligne d'avant est une ligne vide qui sépare deux blocs (hors code, HTML, liste,
    /// citation, repliable), et la ligne elle-même commence en colonne 0 par autre chose qu'une puce, un numéro ou
    /// `---`. Avant une coupure, rien ne dépend de ce qui suit ; après, rien ne dépend de ce qui précède. La coupure
    /// du bas est vérifiée dans le nouveau texte (une clôture de code ouverte par la frappe avale la ligne vide).
    static func partial(_ previous: Analysis, text: NSString, edited wide: NSRange, delta: Int,
                        resolveToggles: ([ToggleBlock]) -> [Bool]) -> Analysis? {
        let old = previous.lines
        let wideOld = NSRange(location: wide.location, length: wide.length - delta)
        guard wideOld.length >= 0, wideOld.upperBound <= old.length, wide.upperBound <= text.length,
              old.length + delta == text.length, old.count > 1 else { return nil }
        // La zone de `NSTextStorage` compte aussi les attributs posés pendant la modification (règles de saisie) : elle
        // peut déborder sur la ligne suivante. Réduite à ce qui a vraiment changé (hors d'elle, les textes sont égaux).
        var head = 0
        while head < wideOld.length, head < wide.length,
              old.string.character(at: wideOld.location + head) == text.character(at: wide.location + head) { head += 1 }
        var tail = 0
        while tail < wideOld.length - head, tail < wide.length - head,
              old.string.character(at: wideOld.upperBound - 1 - tail) == text.character(at: wide.upperBound - 1 - tail) { tail += 1 }
        let edited = NSRange(location: wide.location + head, length: wide.length - head - tail)
        let oldRange = NSRange(location: wideOld.location + head, length: wideOld.length - head - tail)
        // Les définitions de liens (`[r]: url`) valent pour tout le texte ; les fins de ligne `\r` : par prudence. Dans
        // l'ancien texte aussi : l'analyse reprise a été faite avec (une définition que la frappe casse, par exemple).
        // Cherché une fois après une analyse complète ; ensuite, seulement dans le morceau (plus bas).
        guard !(previous.globalRisk ?? hasGlobalRisk(old.string, in: NSRange(location: 0, length: old.length))) else { return nil }

        let new = TextLines(text)
        let lineDelta = new.count - old.count
        let la = old.line(containing: oldRange.location)
        let lb = old.line(containing: oldRange.upperBound)
        if lineDelta == 0, la == lb, let row = tableRow(previous, text: text, new: new, line: la, edited: edited,
                                                        oldRange: oldRange, delta: delta, resolveToggles: resolveToggles) {
            return row
        }

        func startsBlock(_ c: String) -> Bool {
            guard let f = c.utf16.first, f != 0x20, f != 0x09, c != "---" else { return false }
            return !isListMarker(c)
        }
        /// La ligne `c` (ancien texte) peut commencer le morceau, ou le suivre.
        func cut(_ c: Int) -> Bool {
            // Jamais au milieu de l'en-tête YAML : ses lignes (vides comprises) sont cachées, comme une coupure.
            guard c - 1 > previous.yamlEnd else { return false }
            let before = previous.styles[c - 1]
            guard before.kind == .hidden || before.kind == .empty, before.quote == 0, before.indent == 0,
                  before.toggle == 0, previous.styles[c].toggle == 0,
                  old.content(c - 1).allSatisfy({ $0 == " " || $0 == "\t" }) else { return false }
            return startsBlock(old.content(c))
        }
        // Haut : les lignes avant `s` ne changent pas ; la ligne `s` elle-même peut avoir changé.
        var s = la
        while s > 0, !(cut(s) && startsBlock(new.content(s))) { s -= 1 }
        // Bas : la ligne vide avant `e` et la ligne `e` sont hors de la modification.
        var e = lb + 2
        while e < old.count, !cut(e) { e += 1 }
        if e > old.count { e = old.count }
        let en = e + lineDelta
        guard en > s, en <= new.count, s < old.count else { return nil }
        if e < old.count { guard new.starts[en] == old.starts[e] + delta else { return nil } }

        // En-tête YAML : il commence à la première ligne et finit à la première ligne `---` ou `...` qui suit.
        if new.content(0) == "---" {
            guard s > 0, previous.yamlEnd >= 0, previous.yamlEnd < s - 1 else { return nil }
        }
        // En-tête caché : il est affiché tel quel quand rien ne le suit, et la page réduite à lui garde une ligne vide
        // visible ; ces deux états dépendent du nombre de lignes, que le morceau ne voit pas.
        if previous.yamlEnd >= 0, old.count <= previous.yamlEnd + 2 || new.count <= previous.yamlEnd + 2 { return nil }
        // Repliables et équations en bloc : aucune balise ni `$$` dans le morceau, aucun autour.
        let oldA = old.starts[s], oldB = e < old.count ? old.starts[e] : old.length
        let rStart = new.starts[s]
        let rEnd = en < new.count ? new.nextStarts[en] : new.length
        let limit = (en < new.count ? new.starts[en] : new.length) - rStart
        for (str, r) in [(old.string, NSRange(location: oldA, length: oldB - oldA)),
                         (text, NSRange(location: rStart, length: rEnd - rStart))] {
            for tag in ["<details", "</details", "<summary", "$$"] {
                guard str.range(of: tag, options: .caseInsensitive, range: r).location == NSNotFound else { return nil }
            }
        }
        guard !previous.toggles.contains(where: { $0.startLine < e && $0.endLine >= s }),
              !previous.equations.contains(where: { ($0.blockLines?.lowerBound ?? Int.max) < e && ($0.blockLines?.upperBound ?? -1) >= s })
        else { return nil }

        // Le morceau, avec la ligne qui le suit (le début du bloc suivant) : la ligne vide de la fin garde son allure.
        // Le nouveau texte est l'ancien hors du morceau (lignes entières) : il suffit d'y chercher.
        guard !hasGlobalRisk(text, in: NSRange(location: rStart, length: rEnd - rStart)) else { return nil }
        let piece = pieces(text.substring(with: NSRange(location: rStart, length: rEnd - rStart)) as NSString)
        let keep = en - s
        guard piece.toggles.isEmpty, piece.frontMatterEnd < 0 || s == 0, piece.styles.count >= keep else { return nil }
        if en < new.count {
            let last = piece.styles[keep - 1]
            guard last.kind == .hidden || last.kind == .empty, last.quote == 0, last.indent == 0 else { return nil }
        }

        /// Avant le morceau, dans le morceau, après : rien ne doit chevaucher une coupure.
        enum Side { case before, inside, after }
        func side(_ r: NSRange) -> Side? {
            if r.location < oldA, r.upperBound <= oldA { return .before }
            if r.location >= oldB { return .after }
            if r.location >= oldA, r.upperBound <= oldB { return .inside }
            return nil
        }
        func inPiece(_ r: NSRange) -> Bool? {
            if r.location >= limit { return false }
            return r.upperBound <= limit ? true : nil
        }
        func shift(_ r: NSRange, _ d: Int) -> NSRange { NSRange(location: r.location + d, length: r.length) }

        var failed = false
        /// `move` : la position d'un élément d'après le morceau (`true`) ou du morceau (`false`), dans le nouveau texte.
        func splice<T>(_ olds: [T], _ news: [T], _ range: (T) -> NSRange, _ move: (T, Bool) -> T) -> [T] {
            var out: [T] = []
            out.reserveCapacity(olds.count + news.count)
            var after: [T] = []
            for x in olds {
                switch side(range(x)) {
                case .before: out.append(x)
                case .after: after.append(move(x, true))
                case .inside: break
                case nil: failed = true
                }
            }
            for x in news {
                switch inPiece(range(x)) {
                case true: out.append(move(x, false))
                case false: break
                case nil: failed = true
                }
            }
            out.append(contentsOf: after)
            return out
        }

        func d(_ after: Bool) -> Int { after ? delta : rStart }
        let hidden = splice(previous.rawHidden, piece.hidden, \.range) { HiddenRange(shift($0.range, d($1)), $0.attach) }
        let spans = splice(previous.spans, piece.spans, \.range) { InlineSpan(range: shift($0.range, d($1)), style: $0.style) }
        let elements = splice(previous.elements, piece.elements, \.whole) {
            InlineElement(whole: shift($0.whole, d($1)), content: shift($0.content, d($1)))
        }
        let escapes = splice(Array(previous.escapes), Array(piece.escapes), { NSRange(location: $0, length: 1) }) { $0 + d($1) }
        // Les images : lignes décalées aussi (celles du morceau partent de `s`).
        let images = splice(previous.images, piece.images, \.range) { item, after in
            var i = item
            i.range = shift(i.range, d(after))
            i.sourceRange = i.sourceRange.map { shift($0, d(after)) }
            if let l = i.line { i.line = l + (after ? lineDelta : s) }
            return i
        }
        let equations = splice(previous.equations, piece.equations, \.range) { item, after in
            var eq = item
            eq.range = shift(eq.range, d(after))
            eq.latexRange = shift(eq.latexRange, d(after))
            if let b = eq.blockLines {
                let dl = after ? lineDelta : s
                eq.blockLines = (b.lowerBound + dl)...(b.upperBound + dl)
            }
            return eq
        }
        guard !failed else { return nil }

        // Tableaux : par lignes.
        func moveTable(_ t: TableBlock, lines dl: Int, chars dc: Int) -> TableBlock {
            func row(_ r: TableRow) -> TableRow {
                TableRow(line: r.line + dl, cells: r.cells.map {
                    TableCell(range: shift($0.range, dc), content: shift($0.content, dc), slot: $0.slot.map { $0 + dc })
                }, leadingPipe: r.leadingPipe, trailingPipe: r.trailingPipe)
            }
            return TableBlock(startLine: t.startLine + dl, endLine: t.endLine + dl, alignments: t.alignments,
                              rows: t.rows.map(row), delimiter: row(t.delimiter))
        }
        var tables: [TableBlock] = []
        var tablesAfter: [TableBlock] = []
        for t in previous.tables {
            if t.endLine < s { tables.append(t) }
            else if t.startLine >= e { tablesAfter.append(moveTable(t, lines: lineDelta, chars: delta)) }
            else if t.startLine < s || t.endLine >= e { return nil }
        }
        for t in piece.tables {
            if t.endLine < keep { tables.append(moveTable(t, lines: s, chars: rStart)) }
            else if t.startLine < keep { return nil }
        }
        tables += tablesAfter

        // Repliables : tous hors du morceau, décalés ; leur état (ouvert, fermé) ne doit pas changer.
        let toggles = previous.toggles.map { t -> ToggleBlock in
            guard t.startLine >= e else { return t }
            var m = t
            m.startLine += lineDelta
            m.summaryLine += lineDelta
            m.endLine += lineDelta
            return m
        }
        let states = resolveToggles(toggles)
        guard states.count == toggles.count else { return nil }
        for (i, t) in previous.toggles.enumerated() {
            guard case .toggle(let open) = previous.styles[t.summaryLine].marker, open == states[i] else { return nil }
        }

        var styles = Array(previous.styles[0..<s])
        styles.reserveCapacity(new.count)
        styles += piece.styles[0..<keep]
        styles += previous.styles[e...]
        guard styles.count == new.count else { return nil }
        // Les cases des tâches sont en positions absolues.
        for l in s..<styles.count {
            guard let box = styles[l].taskBox else { continue }
            styles[l].taskBox = shift(box, l < en ? rStart : delta)
        }

        var result = finish(Pieces(lines: new, styles: styles, hidden: hidden, spans: spans, elements: elements,
                                   escapes: Set(escapes), toggles: toggles, images: images, equations: equations,
                                   tables: tables, frontMatterEnd: s == 0 ? piece.frontMatterEnd : previous.yamlEnd))
        result.globalRisk = false
        result.region = PartialRegion(start: s, oldEnd: e, newEnd: en,
                                      oldLastVisibleLine: previous.hidden.lastVisibleEnd.map { old.line(containing: $0) })
        return result
    }

    /// Une modification dans une seule ligne du corps d'un tableau : seule cette ligne est réanalysée (son découpage en
    /// cellules et leurs mises en forme). Seulement si la ligne commence par `|` avant et après, et que la modification
    /// est après cette barre : la ligne reste une ligne du tableau, son début (citation) ne change pas, l'en-tête, la
    /// ligne de séparation, le nombre de colonnes et l'alignement non plus. Hors liste et hors repliable. Sinon, `nil`.
    static func tableRow(_ previous: Analysis, text: NSString, new: TextLines, line l: Int, edited: NSRange,
                         oldRange: NSRange, delta: Int, resolveToggles: ([ToggleBlock]) -> [Bool]) -> Analysis? {
        let old = previous.lines
        let style = previous.styles[l]
        guard style.kind == .table, !style.tableHeader, style.indent == 0, style.toggle == 0,
              oldRange.upperBound <= old.contentEnds[l], edited.upperBound <= new.contentEnds[l],
              let ti = previous.tables.firstIndex(where: { $0.startLine + 2 <= l && l <= $0.endLine }),
              let ri = previous.tables[ti].rows.firstIndex(where: { $0.line == l }),
              previous.tables[ti].rows[ri].leadingPipe else { return nil }
        /// La barre de début de la ligne : après les marques de citation et au plus 3 espaces.
        func pipe(_ lines: TextLines) -> Int? {
            let s = lines.content(l).utf16
            var i = 0, q = 0
            var it = s.makeIterator()
            var chars: [UInt16] = []
            while let c = it.next() { chars.append(c) }
            while q < style.quote {
                var sp = 0
                while i < chars.count, chars[i] == 0x20, sp < 3 { i += 1; sp += 1 }
                guard i < chars.count, chars[i] == 0x3E else { return nil }
                i += 1
                if i < chars.count, chars[i] == 0x20 || chars[i] == 0x09 { i += 1 }
                q += 1
            }
            var sp = 0
            while i < chars.count, chars[i] == 0x20, sp < 3 { i += 1; sp += 1 }
            guard i < chars.count, chars[i] == 0x7C else { return nil }
            return lines.starts[l] + i
        }
        guard let oldPipe = pipe(old), let newPipe = pipe(new), oldPipe == newPipe, oldRange.location > oldPipe,
              (newPipe + 1..<new.contentEnds[l]).contains(where: { !TableSplitter.isBlank(text.character(at: $0)) }),
              !hasGlobalRisk(text, in: NSRange(location: new.starts[l], length: new.nextStarts[l] - new.starts[l]))
        else { return nil }

        let (piece, row) = tableBodyRow(new, line: l, quote: style.quote)
        // La fin de ligne n'en fait pas partie : une dernière ligne vide cachée y cache la fin de la ligne d'avant.
        let oldA = old.starts[l], oldB = old.contentEnds[l]
        let newA = new.starts[l], newB = new.contentEnds[l]
        var failed = false
        func shift(_ r: NSRange) -> NSRange { NSRange(location: r.location + delta, length: r.length) }
        /// Avant la ligne : tel quel ; dans la ligne : remplacé ; après : décalé.
        func splice<T>(_ olds: [T], _ news: [T], _ range: (T) -> NSRange, _ move: (T) -> T) -> [T] {
            var out: [T] = []
            out.reserveCapacity(olds.count + news.count)
            var after: [T] = []
            for x in olds {
                let r = range(x)
                if r.location < oldA, r.upperBound <= oldA { out.append(x) }
                else if r.location > oldB || r.location == oldB && r.length > 0 { after.append(move(x)) }
                else if r.location < oldA || r.upperBound > oldB { failed = true }
            }
            for x in news {
                let r = range(x)
                if r.location < newA || r.upperBound > newB { failed = true }
                out.append(x)
            }
            out.append(contentsOf: after)
            return out
        }
        let hidden = splice(previous.rawHidden, piece.hidden, \.range) { HiddenRange(shift($0.range), $0.attach) }
        let spans = splice(previous.spans, piece.spans, \.range) { InlineSpan(range: shift($0.range), style: $0.style) }
        let elements = splice(previous.elements, piece.elements, \.whole) {
            InlineElement(whole: shift($0.whole), content: shift($0.content))
        }
        let escapes = splice(Array(previous.escapes), Array(piece.escapes), { NSRange(location: $0, length: 1) }) { $0 + delta }
        let images = splice(previous.images, piece.images, \.range) { item in
            var i = item
            i.range = shift(i.range)
            i.sourceRange = i.sourceRange.map(shift)
            return i
        }
        let equations = splice(previous.equations, piece.equations, \.range) { item in
            var eq = item
            eq.range = shift(eq.range)
            eq.latexRange = shift(eq.latexRange)
            return eq
        }
        guard !failed else { return nil }
        // Repliables inchangés : leur état (ouvert, fermé) ne doit pas changer.
        let states = resolveToggles(previous.toggles)
        guard states.count == previous.toggles.count else { return nil }
        for (i, t) in previous.toggles.enumerated() {
            guard case .toggle(let open) = previous.styles[t.summaryLine].marker, open == states[i] else { return nil }
        }

        func moveRow(_ r: TableRow) -> TableRow {
            TableRow(line: r.line, cells: r.cells.map {
                TableCell(range: shift($0.range), content: shift($0.content), slot: $0.slot.map { $0 + delta })
            }, leadingPipe: r.leadingPipe, trailingPipe: r.trailingPipe)
        }
        var tables = previous.tables
        var t = tables[ti]
        t.rows[ri] = row
        for k in (ri + 1)..<t.rows.count { t.rows[k] = moveRow(t.rows[k]) }
        tables[ti] = t
        for k in (ti + 1)..<tables.count {
            var u = tables[k]
            u.rows = u.rows.map(moveRow)
            u.delimiter = moveRow(u.delimiter)
            tables[k] = u
        }
        var styles = previous.styles
        styles[l] = piece.styles[l]
        // Une ligne de corps de tableau n'est jamais le titre d'un encadré : elle garde son encadré (`Callouts.swift`).
        styles[l].callout = previous.styles[l].callout
        styles[l].calloutLast = previous.styles[l].calloutLast
        for k in (l + 1)..<styles.count {
            guard let box = styles[k].taskBox else { continue }
            styles[k].taskBox = shift(box)
        }

        var result = finish(Pieces(lines: new, styles: styles, hidden: hidden, spans: spans, elements: elements,
                                   escapes: Set(escapes), toggles: previous.toggles, images: images,
                                   equations: equations, tables: tables, frontMatterEnd: previous.yamlEnd))
        result.globalRisk = false
        result.region = PartialRegion(start: l, oldEnd: l + 1, newEnd: l + 1,
                                      oldLastVisibleLine: previous.hidden.lastVisibleEnd.map { old.line(containing: $0) })
        return result
    }

    /// Ce qui oblige à l'analyse complète, dans les lignes `range` : une définition de lien, une fin de ligne `\r`, un
    /// bloc HTML sans sa fin sur la même ligne. Aucun ne chevauche un début de ligne.
    static func hasGlobalRisk(_ text: NSString, in range: NSRange) -> Bool {
        text.range(of: "]:", range: range).location != NSNotFound
            || text.range(of: "\r", range: range).location != NSNotFound
            || hasMultilineHTML(text, in: range)
    }

    /// Un bloc HTML qui peut passer par-dessus des lignes vides (`<!--`, `<?`, `<!X`, `<![CDATA[`, `<script`, `<pre`,
    /// `<style`, `<textarea`) sans sa fin sur la même ligne : jusqu'où il va dépend d'une ligne plus loin.
    static func hasMultilineHTML(_ text: NSString, in range: NSRange) -> Bool {
        let openers: [(String, String)] = [("<!--", "-->"), ("<![CDATA[", "]]>"), ("<?", "?>"), ("<script", "</script>"),
                                           ("<pre", "</pre>"), ("<style", "</style>"), ("<textarea", "</textarea>")]
        var from = range.location
        while from < range.upperBound {
            let lt = text.range(of: "<", range: NSRange(location: from, length: range.upperBound - from)).location
            guard lt != NSNotFound else { return false }
            var end = lt
            while end < text.length, text.character(at: end) != 0x0A { end += 1 }
            let rest = NSRange(location: lt, length: end - lt)
            for (open, close) in openers {
                guard text.range(of: open, options: [.caseInsensitive, .anchored], range: rest).location != NSNotFound else { continue }
                let after = NSRange(location: lt + (open as NSString).length, length: end - lt - (open as NSString).length)
                if text.range(of: close, options: .caseInsensitive, range: after).location == NSNotFound { return true }
            }
            // `<!X` (déclaration) : finit au premier `>`.
            if lt + 2 < end, text.character(at: lt + 1) == 0x21, let c = UnicodeScalar(text.character(at: lt + 2)),
               CharacterSet.letters.contains(c),
               text.range(of: ">", range: NSRange(location: lt + 2, length: end - lt - 2)).location == NSNotFound { return true }
            from = lt + 1
        }
        return false
    }

    /// Une puce ou un numéro de liste en début de ligne (`- `, `* `, `+ `, `1. `, `1) `), qui pourrait continuer la
    /// liste d'avant malgré la ligne vide.
    static func isListMarker(_ c: String) -> Bool {
        let u = Array(c.utf16.prefix(12))
        guard let f = u.first else { return false }
        var i = 0
        if f == 0x2D || f == 0x2A || f == 0x2B { i = 1 } else {
            while i < u.count, i < 10, (0x30...0x39).contains(u[i]) { i += 1 }
            guard i > 0, i < u.count, u[i] == 0x2E || u[i] == 0x29 else { return false }
            i += 1
        }
        return i >= u.count || u[i] == 0x20 || u[i] == 0x09
    }
}
