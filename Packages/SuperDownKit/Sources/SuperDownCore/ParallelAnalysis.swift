import Foundation
import Markdown

extension Analyzer {
    /// À partir de cette longueur (UTF-16), l'analyse se fait en morceaux, en parallèle, quand le texte s'y prête.
    public static let parallelThreshold = 262_144
    /// Longueur visée d'un morceau (le morceau finit à la première coupure qui suit).
    static let parallelPieceLength = 65_536

    /// L'analyse d'un gros texte, morceau par morceau, sur tous les cœurs (ouverture d'un fichier de 2 Mo : 0,75 s
    /// d'analyse d'un seul tenant, mesuré). Les morceaux sont coupés aux mêmes « coupures » que l'analyse partielle
    /// (`partial`) : une ligne qui commence un bloc à coup sûr, après une ligne vide. Chaque coupure est vérifiée dans
    /// l'analyse de son morceau (la ligne vide d'avant est bien une ligne vide entre deux blocs, hors code, HTML, liste,
    /// citation ; rien ne passe par-dessus) ; une coupure refusée réunit ses deux morceaux, réanalysés ensemble. Ce qui
    /// vaut pour tout le texte (définitions de liens, repliables, `$$`) : `nil`, l'analyse d'un seul tenant.
    ///
    /// Le résultat est le même que l'analyse d'un seul tenant (tests `AnalyseParalleleTests`).
    static func parallelPieces(_ text: NSString, lines: TextLines, pieceLength: Int = parallelPieceLength) -> Pieces? {
        let all = NSRange(location: 0, length: text.length)
        guard !hasGlobalRisk(text, in: all) else { return nil }
        for tag in ["<details", "</details", "<summary", "$$"] {
            guard text.range(of: tag, options: .caseInsensitive, range: all).location == NSNotFound else { return nil }
        }
        var cuts = candidateCuts(lines, pieceLength: pieceLength)
        let n = lines.count
        // cmark enregistre ses extensions une fois : ici, avant les fils.
        _ = Document(parsing: "")

        /// Le morceau qui commence à la coupure `k`, avec la ligne qui le suit (le début du bloc suivant) : sa
        /// dernière ligne vide garde son allure.
        func range(_ k: Int) -> NSRange {
            let start = lines.starts[cuts[k]]
            let end = k + 1 < cuts.count ? lines.nextStarts[cuts[k + 1]] : text.length
            return NSRange(location: start, length: end - start)
        }
        /// Les analyses, par première ligne du morceau et longueur (réutilisées quand le morceau ne change pas).
        var done: [Int: (length: Int, piece: Pieces)] = [:]
        var rounds = 0
        while true {
            guard cuts.count > 1, rounds < 8 else { return nil }
            rounds += 1
            let todo = cuts.indices.filter { done[cuts[$0]]?.length != range($0).length }
            let substrings = todo.map { text.substring(with: range($0)) as NSString }
            let results = UnsafeResults<Pieces>(count: todo.count)
            DispatchQueue.concurrentPerform(iterations: todo.count) { i in
                results.set(i, pieces(substrings[i]))
            }
            for (i, k) in todo.enumerated() {
                guard let p = results.get(i) else { return nil }
                done[cuts[k]] = (range(k).length, p)
            }
            // Les coupures refusées : leurs deux morceaux sont réunis au tour suivant.
            var refused = Set<Int>()
            for k in 0..<(cuts.count - 1) {
                guard let piece = done[cuts[k]]?.piece else { return nil }
                if !acceptsCut(piece, keep: cuts[k + 1] - cuts[k], isFirst: k == 0) { refused.insert(cuts[k + 1]) }
                if k + 1 < cuts.count, let next = done[cuts[k + 1]]?.piece, next.frontMatterEnd >= 0 { refused.insert(cuts[k + 1]) }
            }
            if refused.isEmpty { break }
            cuts.removeAll { refused.contains($0) }
        }

        var styles: [LineStyle] = []
        styles.reserveCapacity(n)
        var hidden: [HiddenRange] = []
        var spans: [InlineSpan] = []
        var elements: [InlineElement] = []
        var escapes = Set<Int>()
        var images: [ImageItem] = []
        var equations: [EquationItem] = []
        var tables: [TableBlock] = []
        var frontMatterEnd = -1
        func shift(_ r: NSRange, _ d: Int) -> NSRange { NSRange(location: r.location + d, length: r.length) }

        for k in cuts.indices {
            guard let piece = done[cuts[k]]?.piece else { return nil }
            let firstLine = cuts[k]
            let last = k + 1 == cuts.count
            let keep = last ? n - firstLine : cuts[k + 1] - firstLine
            let charOffset = range(k).location
            guard piece.styles.count >= keep, piece.toggles.isEmpty, piece.equations.allSatisfy({ !$0.isBlock }) else { return nil }
            if k == 0 { frontMatterEnd = piece.frontMatterEnd }
            // Fin de ce qu'on garde, dans le morceau : le début de la ligne qui suit (`acceptsCut` a vérifié que rien
            // ne passe par-dessus).
            let limit = last ? Int.max : piece.lines.starts[keep]
            func take<T>(_ items: [T], _ range: (T) -> NSRange, into out: inout [T], _ move: (T) -> T) {
                for x in items where range(x).location < limit {
                    out.append(move(x))
                }
            }
            take(piece.hidden, \.range, into: &hidden) { HiddenRange(shift($0.range, charOffset), $0.attach) }
            take(piece.spans, \.range, into: &spans) { InlineSpan(range: shift($0.range, charOffset), style: $0.style) }
            take(piece.elements, \.whole, into: &elements) {
                InlineElement(whole: shift($0.whole, charOffset), content: shift($0.content, charOffset))
            }
            for e in piece.escapes where e < limit { escapes.insert(e + charOffset) }
            take(piece.images, \.range, into: &images) { item in
                var i = item
                i.range = shift(i.range, charOffset)
                i.sourceRange = i.sourceRange.map { shift($0, charOffset) }
                if let l = i.line { i.line = l + firstLine }
                return i
            }
            // Les équations dans une phrase (pas de `$$` : pas d'équation en bloc).
            take(piece.equations, \.range, into: &equations) { item in
                var eq = item
                eq.range = shift(eq.range, charOffset)
                eq.latexRange = shift(eq.latexRange, charOffset)
                return eq
            }
            for t in piece.tables where t.endLine < keep {
                tables.append(moveTable(t, lines: firstLine, chars: charOffset))
            }
            for l in 0..<keep {
                var s = piece.styles[l]
                if let box = s.taskBox { s.taskBox = shift(box, charOffset) }
                styles.append(s)
            }
        }
        guard styles.count == n else { return nil }
        return Pieces(lines: lines, styles: styles, hidden: hidden, spans: spans, elements: elements, escapes: escapes,
                      toggles: [], images: images, equations: equations, tables: tables, frontMatterEnd: frontMatterEnd)
    }

    /// La coupure après les `keep` premières lignes du morceau `piece` est sûre : la ligne d'avant est une ligne vide
    /// entre deux blocs (hors liste, citation, code, HTML, en-tête YAML), et rien de ce que l'analyse a trouvé ne
    /// passe par-dessus.
    static func acceptsCut(_ piece: Pieces, keep: Int, isFirst: Bool) -> Bool {
        guard keep >= 1, piece.styles.count > keep else { return false }
        let before = piece.styles[keep - 1]
        guard before.kind == .hidden || before.kind == .empty, before.quote == 0, before.indent == 0, before.toggle == 0,
              piece.styles[keep].indent == 0, piece.styles[keep].quote == 0 else { return false }
        if piece.frontMatterEnd >= 0 && (!isFirst || keep - 1 <= piece.frontMatterEnd) { return false }
        let limit = piece.lines.starts[keep]
        func crosses(_ r: NSRange) -> Bool { r.location < limit && r.upperBound > limit }
        if piece.hidden.contains(where: { crosses($0.range) }) || piece.spans.contains(where: { crosses($0.range) })
            || piece.elements.contains(where: { crosses($0.whole) }) || piece.images.contains(where: { crosses($0.range) })
            || piece.equations.contains(where: { crosses($0.range) }) { return false }
        return !piece.tables.contains { $0.startLine < keep && $0.endLine >= keep }
    }

    /// Les débuts de morceau : la ligne 0, puis, tous les `parallelPieceLength` caractères environ, la première ligne
    /// qui commence un bloc à coup sûr après une ligne vide (colonne 0, ni blanc, ni puce, ni numéro, ni `-`, `+`,
    /// `.`, `=`, `|`, `<`, `` ` ``, `~`, `$`, `[`, `:` : rien qui puisse continuer, fermer ou souligner le bloc d'avant).
    static func candidateCuts(_ lines: TextLines, pieceLength: Int) -> [Int] {
        var cuts = [0]
        var next = pieceLength
        let s = lines.string
        func blank(_ l: Int) -> Bool {
            var i = lines.starts[l]
            while i < lines.contentEnds[l] {
                let c = s.character(at: i)
                if c != 0x20, c != 0x09 { return false }
                i += 1
            }
            return true
        }
        var l = 1
        while l < lines.count {
            if lines.starts[l] >= next, lines.contentEnds[l] > lines.starts[l], blank(l - 1), startsBlockSurely(l, lines) {
                cuts.append(l)
                next = lines.starts[l] + pieceLength
            }
            l += 1
        }
        // Le dernier morceau ne doit pas être minuscule (peu de gain) : fusionné avec celui d'avant.
        if cuts.count > 1, lines.length - lines.starts[cuts[cuts.count - 1]] < pieceLength / 4 { cuts.removeLast() }
        return cuts
    }

    private static func startsBlockSurely(_ l: Int, _ lines: TextLines) -> Bool {
        let c = lines.string.character(at: lines.starts[l])
        // Lettres, chiffres sans marque de liste, `#`, `>`, `*` gras… : les débuts de ligne sûrs les plus courants.
        let forbidden: Set<unichar> = [0x20, 0x09, 0x2D, 0x2B, 0x2E, 0x3D, 0x7C, 0x3C, 0x60, 0x7E, 0x24, 0x5B, 0x3A]
        guard !forbidden.contains(c) else { return false }
        let head = lines.string.substring(with: NSRange(location: lines.starts[l],
                                                        length: min(12, lines.contentEnds[l] - lines.starts[l])))
        return !isListMarker(head)
    }

    static func moveTable(_ t: TableBlock, lines dl: Int, chars dc: Int) -> TableBlock {
        func shift(_ r: NSRange) -> NSRange { NSRange(location: r.location + dc, length: r.length) }
        func row(_ r: TableRow) -> TableRow {
            TableRow(line: r.line + dl, cells: r.cells.map {
                TableCell(range: shift($0.range), content: shift($0.content), slot: $0.slot.map { $0 + dc })
            }, leadingPipe: r.leadingPipe, trailingPipe: r.trailingPipe)
        }
        return TableBlock(startLine: t.startLine + dl, endLine: t.endLine + dl, alignments: t.alignments,
                          rows: t.rows.map(row), delimiter: row(t.delimiter))
    }
}

/// Les résultats des fils de `concurrentPerform` : chaque fil écrit sa seule case.
private final class UnsafeResults<T>: @unchecked Sendable {
    private var values: [T?]
    private let lock = NSLock()
    init(count: Int) { values = Array(repeating: nil, count: count) }
    func set(_ i: Int, _ v: T) { lock.withLock { values[i] = v } }
    func get(_ i: Int) -> T? { lock.withLock { values[i] } }
}
