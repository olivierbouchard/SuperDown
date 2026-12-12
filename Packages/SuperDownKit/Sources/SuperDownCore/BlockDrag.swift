import Foundation

/// Un bloc que la poignée ⋮⋮ déplace (décision 0.3.0, point 11) : celui de `blockLines`, le plus intérieur sous le
/// pointeur (un sous-élément de liste avec ses propres sous-éléments, un bloc dans un repliable ouvert ; un bloc de
/// code, un tableau, une citation ou un repliable d'un seul tenant).
public struct HandleBlock: Equatable, Sendable {
    /// Toutes ses lignes, cachées comprises (clôtures de code, `<details>`, ligne `| --- |`).
    public var lines: ClosedRange<Int>
    /// Sa première ligne visible : la poignée et le « + » se placent en face.
    public var firstVisibleLine: Int

    public init(lines: ClosedRange<Int>, firstVisibleLine: Int) {
        self.lines = lines
        self.firstVisibleLine = firstVisibleLine
    }
}

/// Un endroit où déposer un bloc glissé : entre deux blocs frères d'un même conteneur, au début ou à la fin de
/// celui-ci.
public struct DropGap: Equatable, Sendable {
    public enum Container: Equatable, Sendable {
        /// Le document (hors en-tête YAML).
        case document
        /// Le corps du repliable ouvert `analysis.toggles[i]`.
        case toggle(Int)
        /// Les sous-éléments de l'élément de liste dont la puce est sur cette ligne (seulement quand le bloc
        /// déplacé est lui-même un élément de liste).
        case list(parentLine: Int)
        /// La citation qui commence à cette ligne, quand elle contient plusieurs blocs (une liste citée) : seulement
        /// pour un bloc qui en vient (on n'entre pas dans une citation, décision 0.3.0, point 10).
        case quote(startLine: Int)
    }

    /// Le bloc déposé s'insère juste avant cette ligne ; à la fin d'un conteneur, la ligne qui suit son dernier
    /// bloc (la ligne `</details>` d'un repliable, la ligne après le dernier bloc du document).
    public var before: Int
    /// Niveau d'imbrication du conteneur (0 : le document ; +1 par repliable et par niveau de liste) : le trait
    /// bleu commence à ce retrait.
    public var level: Int
    public var container: Container
    /// La dernière ligne visible au-dessus de l'emplacement (`nil` en tête de document) et la première au-dessous
    /// (`nil` en fin de document) : le trait bleu se dessine entre les deux.
    public var above: Int?
    public var below: Int?

    public init(before: Int, level: Int, container: Container, above: Int?, below: Int?) {
        self.before = before
        self.level = level
        self.container = container
        self.above = above
        self.below = below
    }
}

public extension EditRules {
    // MARK: Poignée ⋮⋮ et « + » dans la marge

    /// Le bloc dont la poignée apparaît quand le pointeur survole la ligne `l` ; `nil` pour une ligne cachée et
    /// pour l'en-tête YAML.
    static func handleBlock(at l: Int, in a: Analysis) -> HandleBlock? {
        guard l >= a.frontMatterEnd, l < a.lines.count, !a.styles[l].isHidden else { return nil }
        let lines = a.blockLines(containing: l)
        guard let first = lines.first(where: { !a.styles[$0].isHidden }) else { return nil }
        return HandleBlock(lines: lines, firstVisibleLine: first)
    }

    /// Les endroits où le bloc peut être déposé, dans l'ordre du texte (`before`, puis du conteneur extérieur au
    /// conteneur intérieur). Ceux qui touchent le bloc dans son propre conteneur y sont (les déposer ne change
    /// rien) ; ceux qui sont dans le bloc lui-même n'y sont pas, ni le corps d'un repliable fermé.
    static func dropGaps(moving block: HandleBlock, in a: Analysis) -> [DropGap] {
        let lines = a.lines
        var gaps: [DropGap] = []
        a.forEachContainer(lists: a.isListItem(block.firstVisibleLine), inside: block.lines, skipping: block.lines) { siblings, end, level, container in
            for before in siblings.map(\.lowerBound) + [end] {
                let above = (0..<min(before, lines.count)).last { !a.styles[$0].isHidden }
                let below = (min(before, lines.count)..<lines.count).first { !a.styles[$0].isHidden }
                gaps.append(DropGap(before: before, level: level, container: container, above: above, below: below))
            }
        }
        return gaps.enumerated()
            .sorted { ($0.element.before, $0.element.level, $0.offset) < ($1.element.before, $1.element.level, $1.offset) }
            .map(\.element)
    }

    /// Dépose le bloc à cet endroit. Seules ses lignes changent de place (avec la ligne vide qui sépare les
    /// blocs) ; ses débuts de ligne suivent le retrait du conteneur d'arrivée (un bloc qui reste dans le document,
    /// hors liste et hors citation, garde les siens) ; une liste numérotée dont le
    /// premier élément change ne voit réécrits que les numéros nécessaires. `nil` si rien ne change. Le curseur
    /// suit le bloc s'il y était (`caret`), sinon il va au début de son contenu.
    static func moveBlock(_ block: HandleBlock, to gap: DropGap, caret: Int, in a: Analysis) -> Edit? {
        let lines = a.lines
        let s = a.string
        let ending = lineEnding(in: a)
        let b = block.lines
        let f = block.firstVisibleLine
        guard b.upperBound < lines.count, gap.before <= lines.count,
              !(b.lowerBound < gap.before && gap.before <= b.upperBound) else { return nil }
        func text(_ from: Int, _ to: Int) -> String { s.substring(with: NSRange(location: from, length: max(0, to - from))) }
        func written(_ l: Int) -> Bool { !a.isBlankLine(l) }
        func isItem(_ l: Int?) -> Bool { l.map { a.styles[$0].indent > 0 } ?? false }
        // Les marques de citation du conteneur de départ s'en vont, celles du bloc lui-même restent (une citation
        // garde ses `>`) ; celles du conteneur d'arrivée s'ajoutent.
        let source = a.sourceContainer(of: b)
        let srcDepth = source.map(a.containerQuoteDepth) ?? 0
        let dstDepth = a.containerQuoteDepth(gap.container)
        func quoted(_ l: Int) -> Int { a.quotePrefixLength(l, depth: min(srcDepth, a.styles[l].quote)) }
        func sameQuote(_ l: Int?) -> Bool { l.map { a.styles[$0].quote == dstDepth } ?? false }

        // Là où il est : la ligne écrite d'avant et celle d'après, et ce qui l'en sépare.
        let pv = (0..<b.lowerBound).last(where: written)
        let nx = ((b.upperBound + 1)..<max(b.upperBound + 1, lines.count)).first(where: written)
        guard pv != nil || nx != nil else { return nil }
        let sepBefore = pv.map { text(lines.contentEnds[$0], lines.starts[b.lowerBound]) }
        let sepAfter = nx.map { text(lines.contentEnds[b.upperBound], lines.starts[$0]) }

        // À l'arrivée : les lignes écrites qui entourent l'endroit, le bloc mis à part.
        let x = (0..<min(gap.before, lines.count)).last { written($0) && !b.contains($0) }
        let y = (min(gap.before, lines.count)..<lines.count).first { written($0) && !b.contains($0) }
        let adjacent = x == pv && y == nx

        // Ses lignes, avec les débuts de ligne du conteneur d'arrivée.
        let (dstQuote, dstIndent) = a.containerPrefix(gap.container)
        // Un bloc qui reste dans le document, hors liste et hors citation, garde ses espaces de tête (décision du
        // 2026-10-27 : le fichier n'est jamais réécrit sans raison).
        let keepsIndent = source == .document && gap.container == .document && !a.isListItem(f) && a.styles[f].quote == 0
        let srcIndent = keepsIndent ? 0 : a.whitespace(f, after: quoted(f))
        var moved = ""
        var offsets: [Int: (start: Int, removed: Int, added: Int)] = [:]
        for k in b {
            if k > b.lowerBound { moved += text(lines.contentEnds[k - 1], lines.starts[k]) }
            let content = lines.content(k) as NSString
            if a.isBlankLine(k) {
                offsets[k] = ((moved as NSString).length, 0, 0)
                moved += content as String
                continue
            }
            let strip = min(content.length, quoted(k) + min(a.whitespace(k, after: quoted(k)), srcIndent))
            let prefix = dstQuote + dstIndent
            offsets[k] = ((moved as NSString).length, strip, (prefix as NSString).length)
            moved += prefix + content.substring(from: strip)
        }
        if adjacent, moved == text(lines.starts[b.lowerBound], lines.contentEnds[b.upperBound]) { return nil }

        // Numéros : le bloc qui arrive en tête d'une liste numérotée prend le numéro de celui qui l'était ; s'il
        // était en tête de la sienne, le suivant prend le sien.
        var changes: [Edit.Change] = []
        var numberDelta = 0
        if let mr = a.listNumberRange(f) {
            let number = s.substring(with: mr)
            if let y, let yr = a.listNumberRange(y), a.styles[y].indent == a.targetItemIndent(gap.container), sameQuote(y),
               !a.hasPreviousItem(before: gap.before, indent: a.styles[y].indent, skipping: b) {
                let first = s.substring(with: yr)
                if first != number, let o = offsets[f] {
                    let local = NSRange(location: o.start + o.added + mr.location - lines.starts[f] - o.removed, length: mr.length)
                    moved = (moved as NSString).replacingCharacters(in: local, with: first)
                    numberDelta = (first as NSString).length - mr.length
                }
            }
            if let nx, let nr = a.listNumberRange(nx), a.styles[nx].indent == a.styles[f].indent, a.styles[nx].quote == a.styles[f].quote,
               !a.hasPreviousItem(before: b.lowerBound, indent: a.styles[f].indent, skipping: b), s.substring(with: nr) != number {
                changes.append(Edit.Change(nr, number))
            }
        }

        // Ce qui sépare deux blocs : celui du texte s'il convient (une ligne vide au moins hors d'une liste), sinon
        // une ligne vide, ou l'espacement de la liste entre deux éléments.
        let movedIsItem = a.isListItem(f)
        // Une simple fin de ligne suffit aussi devant un élément de liste (une liste peut couper un paragraphe).
        func separator(_ existing: String?, items: Bool, sameRelation: Bool, near item: Int?, belowIsItem: Bool) -> String {
            if let existing, sameRelation, items || belowIsItem || existing.utf16.filter({ $0 == 0x0A }).count >= 2 { return existing }
            if items { return a.listSpacing(near: item, ending: ending) }
            // Dans une citation, la ligne vide garde sa marque, sinon elle finirait la citation.
            let mark = dstQuote.trimmingCharacters(in: .whitespaces)
            return ending + mark + ending
        }
        let region: NSRange
        var head = ""
        var tail = ""
        if adjacent {
            region = NSRange(location: pv.map { lines.contentEnds[$0] } ?? lines.starts[b.lowerBound],
                             length: (nx.map { lines.starts[$0] } ?? lines.contentEnds[b.upperBound])
                                 - (pv.map { lines.contentEnds[$0] } ?? lines.starts[b.lowerBound]))
            // Sur place, le séparateur d'origine reste, sauf si le bloc change de citation (`sameQuote`).
            if pv != nil {
                head = separator(sepBefore, items: isItem(pv) && sameQuote(pv) && movedIsItem, sameRelation: true,
                                 near: pv, belowIsItem: movedIsItem && sameQuote(pv))
            }
            if nx != nil {
                tail = separator(sepAfter, items: movedIsItem && isItem(nx) && sameQuote(nx), sameRelation: true,
                                 near: nx, belowIsItem: a.isListItem(nx!) && sameQuote(nx))
            }
        } else {
            // Le bloc part avec le plus petit des deux séparateurs qui l'entouraient : le plus grand reste entre ses voisins.
            let removal: NSRange
            if let nx, pv == nil || (sepBefore ?? "").utf16.filter({ $0 == 0x0A }).count >= (sepAfter ?? "").utf16.filter({ $0 == 0x0A }).count {
                removal = NSRange(location: lines.starts[b.lowerBound], length: lines.starts[nx] - lines.starts[b.lowerBound])
            } else if let pv {
                removal = NSRange(location: lines.contentEnds[pv], length: lines.contentEnds[b.upperBound] - lines.contentEnds[pv])
            } else {
                return nil
            }
            changes.append(Edit.Change(removal, ""))
            let existing = (x != nil && y != nil) ? text(lines.contentEnds[x!], lines.starts[y!]) : nil
            let pairIsItems = isItem(x) && isItem(y) && x.map { a.styles[$0].quote } == y.map { a.styles[$0].quote }
            if let x {
                let items = isItem(x) && sameQuote(x) && movedIsItem
                head = separator(existing, items: items, sameRelation: items == pairIsItems, near: x,
                                 belowIsItem: movedIsItem && sameQuote(x))
            }
            if let y {
                let items = movedIsItem && isItem(y) && sameQuote(y)
                tail = separator(existing, items: items, sameRelation: items == pairIsItems, near: y,
                                 belowIsItem: a.isListItem(y) && sameQuote(y))
            }
            let from = x.map { lines.contentEnds[$0] } ?? lines.starts[y!]
            let to = y.map { lines.starts[$0] } ?? from
            region = NSRange(location: from, length: to - from)
        }
        let replacement = head + moved + tail
        changes.append(Edit.Change(region, replacement))

        // Le curseur suit le bloc s'il y était, sinon il va au début de son contenu.
        let shift = changes.filter { $0.range.location < region.location }
            .reduce(0) { $0 + ($1.replacement as NSString).length - $1.range.length }
        let newStart = region.location + shift + (head as NSString).length
        var newCaret: Int
        if caret >= lines.starts[b.lowerBound], caret <= lines.contentEnds[b.upperBound] {
            let k = lines.line(containing: caret)
            let o = offsets[k] ?? (0, 0, 0)
            let column = caret - lines.starts[k]
            newCaret = newStart + o.start + o.added + max(0, column - o.removed) + (k == f && column > o.removed ? numberDelta : 0)
        } else {
            let o = offsets[f] ?? (0, 0, 0)
            newCaret = newStart + o.start + o.added + max(0, a.styles[f].prefix - o.removed) + numberDelta
        }
        newCaret = max(0, newCaret)
        return Edit(changes, caret: newCaret)
    }

    /// Le « + » : un nouveau bloc qui contient `text` (« / »), dessous (au-dessus avec ⌥). Sous un élément de liste,
    /// un nouvel élément de même sorte et de même niveau ; ailleurs, un paragraphe du même conteneur. Un bloc vide
    /// reçoit `text` lui-même. Le curseur se met après `text`.
    static func addBlock(beside block: HandleBlock, above: Bool, text: String, in a: Analysis) -> Edit {
        let lines = a.lines
        let ending = lineEnding(in: a)
        let f = block.firstVisibleLine
        let s = a.styles[f]
        let length = (text as NSString).length
        // Un bloc vide (paragraphe vide, élément vide) : le texte s'y écrit.
        if block.lines.count == 1, s.kind != .image, s.kind != .equation, s.kind != .rule, s.kind != .table,
           lines.contentEnds[f] - s.suffix == lines.starts[f] + s.prefix {
            return insert(text, at: lines.starts[f] + s.prefix)
        }
        if a.isListItem(f) {
            if above {
                let prefix = a.itemPrefix(f)
                let start = lines.starts[block.lines.lowerBound]
                return Edit([Edit.Change(NSRange(location: start, length: 0), prefix + text + ending)],
                            caret: start + (prefix as NSString).length + length)
            }
            let at = lines.contentEnds[block.lines.upperBound]
            let inserted = ending + nextItemPrefix(line: f, in: a) + text
            return Edit([Edit.Change(NSRange(location: at, length: 0), inserted)], caret: at + (inserted as NSString).length)
        }
        let content = lines.content(f) as NSString
        let base = content.substring(to: min(content.length, a.quotePrefixLength(f) + a.leadingWhitespace(f)))
        if above {
            let start = lines.starts[block.lines.lowerBound]
            let lead = block.lines.lowerBound > 0 && !a.isBlankLine(block.lines.lowerBound - 1) ? ending : ""
            let inserted = lead + base + text + ending + ending
            return Edit([Edit.Change(NSRange(location: start, length: 0), inserted)],
                        caret: start + (lead + base as NSString).length + length)
        }
        let at = lines.contentEnds[block.lines.upperBound]
        var inserted = ending + ending + base + text
        let caret = at + (inserted as NSString).length
        if block.lines.upperBound + 1 < lines.count, !a.isBlankLine(block.lines.upperBound + 1) { inserted += ending }
        return Edit([Edit.Change(NSRange(location: at, length: 0), inserted)], caret: caret)
    }
}

extension Analysis {
    /// La première ligne après l'en-tête YAML (0 sans en-tête).
    var frontMatterEnd: Int {
        var start = 0
        if lines.count > 2, lines.content(0) == "---", styles[0].kind == .raw {
            while start < lines.count, styles[start].kind == .raw { start += 1 }
        }
        return start
    }

    func isBlankLine(_ l: Int) -> Bool {
        lines.content(l).allSatisfy { $0 == " " || $0 == "\t" }
    }

    /// La première ligne d'un élément de liste (puce, numéro ou case ; pas un repliable).
    func isListItem(_ l: Int) -> Bool {
        guard styles[l].indent > 0, let m = styles[l].marker else { return false }
        if case .toggle = m { return false }
        return true
    }

    /// Les blocs frères qui se suivent entre les lignes `lo` et `hi` (comprises) : chaque repliable, bloc de code,
    /// tableau, élément de liste (avec ses sous-éléments), paragraphe, bloc vide. Les lignes vides cachées entre
    /// eux sont sautées.
    /// Une citation (lignes plus citées que `quoteDepth`) est un seul bloc, même si elle contient une liste.
    func siblingBlocks(from lo: Int, to hi: Int, quoteDepth: Int = 0) -> [ClosedRange<Int>] {
        var blocks: [ClosedRange<Int>] = []
        var l = lo
        while l <= hi {
            if let t = toggles.first(where: { $0.startLine == l && $0.endLine <= hi }) {
                blocks.append(t.startLine...t.endLine)
                l = t.endLine + 1
                continue
            }
            if styles[l].quote > quoteDepth {
                var end = l
                while end + 1 <= hi, styles[end + 1].quote > quoteDepth { end += 1 }
                blocks.append(l...end)
                l = end + 1
                continue
            }
            // Dans une citation : une ligne `>` vide sépare deux blocs ; un paragraphe cité s'arrête avant la liste
            // qui le suit (`blockLines` prendrait toute la citation).
            if quoteDepth > 0, !isListItem(l), styles[l].indent == 0, !styles[l].isHidden, styles[l].kind != .code {
                if isQuoteBlank(l) {
                    l += 1
                    continue
                }
                var end = l
                while end + 1 <= hi, styles[end + 1].quote == styles[l].quote, styles[end + 1].indent == 0,
                      !styles[end + 1].isHidden, !isQuoteBlank(end + 1), styles[end + 1].kind == styles[l].kind { end += 1 }
                blocks.append(l...end)
                l = end + 1
                continue
            }
            if styles[l].isHidden {
                if l + 1 <= hi, styles[l + 1].kind == .code {
                    let trimmed = lines.content(l).trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                        let b = blockLines(containing: l + 1)
                        blocks.append(b)
                        l = b.upperBound + 1
                        continue
                    }
                }
                l += 1
                continue
            }
            if styles[l].kind == .empty {
                blocks.append(l...l)
                l += 1
                continue
            }
            let b = blockLines(containing: l)
            blocks.append(b)
            l = b.upperBound + 1
        }
        return blocks
    }

    /// Parcourt les conteneurs où un bloc peut se poser, avec leurs blocs frères, la ligne où finit le conteneur et
    /// son niveau : le document, le corps de chaque repliable ouvert, les sous-éléments de chaque élément de liste
    /// (si `lists`), et une citation à plusieurs blocs seulement si elle contient `inside` (on n'entre pas dans une
    /// citation, décision 0.3.0, point 10). Rien n'est visité à l'intérieur de `skipping`.
    func forEachContainer(lists: Bool, inside: ClosedRange<Int>?, skipping: ClosedRange<Int>?,
                          _ body: (_ siblings: [ClosedRange<Int>], _ end: Int, _ level: Int, _ container: DropGap.Container) -> Void) {
        func visit(_ siblings: [ClosedRange<Int>], end: Int, level: Int, container: DropGap.Container, depth: Int) {
            body(siblings, end, level, container)
            for b in siblings where !(skipping.map { $0.contains(b.lowerBound) && $0.contains(b.upperBound) } ?? false) {
                if let i = toggles.firstIndex(where: { $0.startLine == b.lowerBound && $0.endLine == b.upperBound }) {
                    let t = toggles[i]
                    guard styles[t.summaryLine].marker == .toggle(open: true) else { continue }
                    let d = styles[t.startLine].quote
                    visit(siblingBlocks(from: t.summaryLine + 1, to: t.endLine - 1, quoteDepth: d), end: t.endLine,
                          level: level + 1, container: .toggle(i), depth: d)
                } else if styles[b.lowerBound].quote > depth {
                    guard let inside, b.contains(inside.lowerBound), b.contains(inside.upperBound), b != inside else { continue }
                    let d = styles[b.lowerBound].quote
                    let inner = siblingBlocks(from: b.lowerBound, to: b.upperBound, quoteDepth: d)
                    guard inner.count > 1 else { continue }
                    visit(inner, end: b.upperBound + 1, level: level + 1, container: .quote(startLine: b.lowerBound), depth: d)
                } else if lists, isListItem(b.lowerBound) {
                    let children = childItems(of: b.lowerBound, within: b)
                    guard let last = children.last else { continue }
                    visit(children, end: last.upperBound + 1, level: level + 1, container: .list(parentLine: b.lowerBound), depth: depth)
                }
            }
        }
        let start = frontMatterEnd
        guard start < lines.count else { return }
        let top = siblingBlocks(from: start, to: lines.count - 1)
        visit(top, end: (top.last?.upperBound ?? start - 1) + 1, level: 0, container: .document, depth: 0)
    }

    /// Le conteneur où se trouve ce bloc (`nil` s'il n'est le frère d'aucun autre : élément d'une citation qui
    /// commence par un paragraphe).
    func sourceContainer(of block: ClosedRange<Int>) -> DropGap.Container? {
        var found: DropGap.Container?
        forEachContainer(lists: true, inside: block, skipping: nil) { siblings, _, _, container in
            if found == nil, siblings.contains(block) { found = container }
        }
        return found
    }

    /// Le nombre de niveaux de citation d'un conteneur.
    func containerQuoteDepth(_ c: DropGap.Container) -> Int {
        switch c {
        case .document: 0
        case .toggle(let i): i < toggles.count ? styles[toggles[i].startLine].quote : 0
        case .list(let p): styles[p].quote
        case .quote(let l): styles[l].quote
        }
    }

    /// Une ligne de citation sans texte (`>` seul) : elle sépare deux blocs dans la citation.
    func isQuoteBlank(_ l: Int) -> Bool {
        styles[l].quote > 0 && (lines.content(l) as NSString).substring(from: min(quotePrefixLength(l), (lines.content(l) as NSString).length))
            .allSatisfy { $0 == " " || $0 == "\t" }
    }

    /// Le nombre de blancs à partir de la position `start` de la ligne `l`.
    func whitespace(_ l: Int, after start: Int) -> Int {
        let s = Array(lines.content(l).utf16)
        var i = start
        while i < s.count, s[i] == 0x20 || s[i] == 0x09 { i += 1 }
        return max(0, i - start)
    }

    /// Les sous-éléments directs de l'élément de la ligne `p` (dont le bloc est `block`).
    func childItems(of p: Int, within block: ClosedRange<Int>) -> [ClosedRange<Int>] {
        var children: [ClosedRange<Int>] = []
        var l = p + 1
        while l <= block.upperBound {
            if isListItem(l), styles[l].indent == styles[p].indent + 1 {
                let c = blockLines(containing: l)
                children.append(c)
                l = c.upperBound + 1
            } else {
                l += 1
            }
        }
        return children
    }

    /// Les débuts de ligne d'un bloc posé dans ce conteneur : marques de citation et retrait.
    func containerPrefix(_ c: DropGap.Container) -> (quote: String, indent: String) {
        func quote(_ l: Int) -> String { (lines.content(l) as NSString).substring(to: quotePrefixLength(l)) }
        switch c {
        case .document:
            return ("", "")
        case .toggle(let i):
            guard i < toggles.count else { return ("", "") }
            let l = toggles[i].startLine
            let q = quotePrefixLength(l)
            return (quote(l), (lines.content(l) as NSString).substring(with: NSRange(location: q, length: leadingWhitespace(l))))
        case .list(let p):
            return (quote(p), String(repeating: " ", count: max(0, styles[p].prefix - quotePrefixLength(p))))
        case .quote(let l):
            return (quote(l), "")
        }
    }

    /// Le niveau de liste (`LineStyle.indent`) d'un élément posé dans ce conteneur.
    func targetItemIndent(_ c: DropGap.Container) -> Int {
        switch c {
        case .document: 1
        case .toggle(let i): i < toggles.count ? styles[toggles[i].summaryLine].indent + 1 : 1
        case .list(let p): styles[p].indent + 1
        case .quote: 1
        }
    }

    /// Les chiffres du numéro d'un élément de liste numérotée.
    func listNumberRange(_ l: Int) -> NSRange? {
        guard case .number = styles[l].marker,
              let regex = try? NSRegularExpression(pattern: #"^((?:\s*>\s?)*\s*)(\d+)[.)]"#) else { return nil }
        let content = lines.content(l)
        guard let m = regex.firstMatch(in: content, range: NSRange(location: 0, length: (content as NSString).length)) else { return nil }
        let r = m.range(at: 2)
        return NSRange(location: lines.starts[l] + r.location, length: r.length)
    }

    /// Un élément de liste de ce niveau juste avant la ligne `l`, dans la même liste (les lignes de `skipping`
    /// mises à part).
    func hasPreviousItem(before l: Int, indent: Int, skipping: ClosedRange<Int>) -> Bool {
        var k = l - 1
        while k >= 0 {
            if skipping.contains(k) || isBlankLine(k) || styles[k].indent > indent { k -= 1; continue }
            if styles[k].indent == indent {
                if isListItem(k) { return true }
                k -= 1
                continue
            }
            return false
        }
        return false
    }

    /// L'espacement d'une liste : la fin de ligne seule (liste serrée) ou avec une ligne vide (liste aérée), lu
    /// autour de l'élément de la ligne `l`.
    func listSpacing(near l: Int?, ending: String) -> String {
        guard let l else { return ending }
        if let n = ((l + 1)..<max(l + 1, lines.count)).first(where: { !isBlankLine($0) }), styles[n].indent > 0 {
            return string.substring(with: NSRange(location: lines.contentEnds[l], length: lines.starts[n] - lines.contentEnds[l]))
        }
        if let p = (0..<l).last(where: { !isBlankLine($0) }), styles[p].indent > 0 {
            return string.substring(with: NSRange(location: lines.contentEnds[p], length: lines.starts[l] - lines.contentEnds[p]))
        }
        return ending
    }

    /// Le début caché d'un élément, tel qu'il est écrit, case vide pour une tâche (un nouvel élément au-dessus).
    func itemPrefix(_ l: Int) -> String {
        let p = (lines.content(l) as NSString).substring(to: min(styles[l].prefix, (lines.content(l) as NSString).length))
        return p.replacingOccurrences(of: "[x]", with: "[ ]").replacingOccurrences(of: "[X]", with: "[ ]")
    }
}
