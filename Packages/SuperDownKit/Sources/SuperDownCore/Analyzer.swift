import Foundation
import Markdown

/// Analyse un texte markdown : ce qui est caché, l'allure de chaque ligne, les mises en forme.
///
/// Le texte n'est jamais modifié : l'analyse ne fait que repérer des passages (positions UTF-16). Les blocs
/// et les mises en forme viennent de `swift-markdown` (cmark-gfm) ; l'en-tête YAML et les lignes vides sont
/// traités ici.
public enum Analyzer {
    public static func analyze(_ text: NSString, isToggleOpen: (Int, ToggleBlock) -> Bool = { $1.hasOpenAttribute }) -> Analysis {
        analyze(text, resolveToggles: { $0.enumerated().map(isToggleOpen) })
    }

    public static func analyze(_ text: NSString, resolveToggles: ([ToggleBlock]) -> [Bool]) -> Analysis {
        analyze(text, resolveToggles: resolveToggles, parallelAbove: parallelThreshold, pieceLength: parallelPieceLength)
    }

    /// `parallelAbove` : longueur à partir de laquelle l'analyse se fait en morceaux en parallèle ; `pieceLength` :
    /// longueur visée d'un morceau (les tests les réduisent).
    static func analyze(_ text: NSString, resolveToggles: ([ToggleBlock]) -> [Bool], parallelAbove: Int,
                        pieceLength: Int) -> Analysis {
        let lines = TextLines(text)
        // Gros texte : en morceaux, en parallèle (`ParallelAnalysis`) ; sans repliable (`parallelPieces` les refuse).
        if text.length >= parallelAbove, let pieces = parallelPieces(text, lines: lines, pieceLength: pieceLength) {
            _ = resolveToggles([])
            var a = finish(pieces)
            // `hasGlobalRisk` a été cherché dans tout le texte : rien.
            a.globalRisk = false
            return a
        }
        let builder = Builder(lines)
        builder.run(resolveToggles: resolveToggles)
        return builder.result()
    }

    /// Ce que l'analyse d'un texte trouve, avant la fin du texte (le passage caché qui suit la dernière ligne visible).
    struct Pieces {
        var lines: TextLines
        var styles: [LineStyle]
        var hidden: [HiddenRange]
        var spans: [InlineSpan]
        var elements: [InlineElement]
        var escapes: Set<Int>
        var toggles: [ToggleBlock]
        var images: [ImageItem]
        var equations: [EquationItem]
        var tables: [TableBlock]
        var frontMatterEnd: Int
    }

    /// L'analyse d'un morceau de texte (repliables tous ouverts), sans la fin de texte : pour l'analyse partielle.
    static func pieces(_ text: NSString) -> Pieces {
        let b = Builder(TextLines(text))
        b.run(resolveToggles: { $0.map(\.hasOpenAttribute) })
        return b.pieces()
    }

    /// L'analyse d'une seule ligne du corps d'un tableau, hors liste (à profondeur de citation `quote`), dans tout le
    /// texte : pour l'analyse partielle d'une frappe dans une cellule.
    static func tableBodyRow(_ lines: TextLines, line l: Int, quote: Int) -> (Pieces, TableRow) {
        let b = Builder(lines)
        b.styles[l].quote = quote
        let row = b.tableRow(l, base: b.leadingPrefixLength(l, quote: quote, maxIndent: 0), header: false)
        b.prefix(l)
        return (b.pieces(), row)
    }

    /// Termine l'analyse : tout ce qui suit la dernière ligne visible est caché, sa fin de ligne comprise (le curseur
    /// ne peut pas se poser sur une ligne cachée en fin de texte).
    static func finish(_ p: Pieces) -> Analysis {
        let lines = p.lines
        let last = lines.count - 1
        var hidden = p.hidden
        var lastVisibleEnd: Int?
        if p.styles[last].isHidden {
            let k = p.styles.lastIndex(where: { !$0.isHidden })
            let end = k.map { lines.contentEnds[$0] - p.styles[$0].suffix } ?? 0
            lastVisibleEnd = end
            if k != nil, lines.length > end { hidden.append(HiddenRange(NSRange(location: end, length: lines.length - end), .left)) }
        }
        let map = HiddenMap(hidden, string: lines.string, lastVisibleEnd: lastVisibleEnd)
        var a = Analysis(lines: lines, styles: p.styles, spans: p.spans, elements: p.elements, escapes: p.escapes,
                         toggles: p.toggles, images: p.images.sorted { $0.range.location < $1.range.location },
                         equations: p.equations.sorted { $0.range.location < $1.range.location },
                         tables: p.tables, hidden: map)
        a.rawHidden = p.hidden
        a.yamlEnd = p.frontMatterEnd
        return a
    }
}

private struct MatchedToggle {
    let block: ToggleBlock
    let titleRange: NSRange
    var depth: Int
}

private struct MatchedEquation {
    let item: EquationItem
    let quote: Int
}

private final class Builder {
    let lines: TextLines
    var styles: [LineStyle]
    /// Ligne déjà rangée dans un bloc (pour repérer les lignes vides entre les blocs).
    var covered: [Bool]
    /// Colonne du contenu des éléments de liste (indentation à cacher sur les lignes de suite).
    var listContentIndent: [Int]
    var hidden: [HiddenRange] = []
    var spans: [InlineSpan] = []
    var elements: [InlineElement] = []
    var escapes = Set<Int>()
    var toggles: [ToggleBlock] = []
    var images: [ImageItem] = []
    var equations: [EquationItem] = []
    var tables: [TableBlock] = []
    /// Analyse du texte d'une cellule de tableau (`<br>`, barres protégées dans le code).
    var inTable = false
    var positionTransform: ((SourceLocation) -> Int)?
    var frontMatterEnd = -1
    /// Le HTML dans le texte (`<span title="…">`) : jamais d'adresse cliquable dedans (`autolinks`).
    var inlineHTML: [NSRange] = []
    /// Les libellés de notes de bas de page définis (`Footnotes.candidateLabels`) : cmark ne lit pas leurs appels.
    lazy var footnoteLabels = Footnotes.candidateLabels(lines)

    init(_ lines: TextLines) {
        self.lines = lines
        styles = Array(repeating: LineStyle(), count: lines.count)
        covered = Array(repeating: false, count: lines.count)
        listContentIndent = Array(repeating: 0, count: lines.count)
    }

    func pieces() -> Analyzer.Pieces {
        spans.sort { $0.range.location < $1.range.location }
        elements.sort { $0.whole.location < $1.whole.location }
        return Analyzer.Pieces(lines: lines, styles: styles, hidden: hidden, spans: spans, elements: elements, escapes: escapes,
                               toggles: toggles, images: images, equations: equations, tables: tables, frontMatterEnd: frontMatterEnd)
    }

    func result() -> Analysis { Analyzer.finish(pieces()) }

    // MARK: Déroulé

    func run(resolveToggles: ([ToggleBlock]) -> [Bool]) {
        frontMatterEnd = frontMatter()
        let matched = scanToggles(after: frontMatterEnd)
        let matchedEquations = scanBlockEquations(after: frontMatterEnd, toggles: matched)
        toggles = matched.map(\.block)
        let openStates = resolveToggles(toggles)

        var blankedLines = Set<Int>()
        for m in matched {
            blankedLines.insert(m.block.startLine)
            blankedLines.insert(m.block.summaryLine)
            blankedLines.insert(m.block.endLine)
        }
        for m in matchedEquations {
            if let span = m.item.blockLines {
                for l in span { blankedLines.insert(l) }
            }
        }

        var source = ""
        source.reserveCapacity(lines.length)
        for l in 0..<lines.count {
            if l <= frontMatterEnd {
                source += "\n"
            } else if blankedLines.contains(l) {
                let qLen = quotePrefixLength(l, depth: Int.max)
                if qLen > 0 {
                    source += lines.string.substring(with: NSRange(location: lines.starts[l], length: qLen))
                }
                let termLen = lines.nextStarts[l] - lines.contentEnds[l]
                if termLen > 0 {
                    source += lines.string.substring(with: NSRange(location: lines.contentEnds[l], length: termLen))
                }
            } else {
                source += neutralizedLine(l)
            }
        }

        let document = Document(parsing: source)
        for child in document.children { block(child, quote: 0, list: 0) }
        emptyListMarkers()

        for m in matchedEquations {
            guard let span = m.item.blockLines else { continue }
            let l0 = span.lowerBound
            covered[l0] = true
            styles[l0].kind = .equation
            styles[l0].quote = max(styles[l0].quote, m.quote)
            let start = lines.starts[l0] + quotePrefixLength(l0, depth: styles[l0].quote)
            hide(start, lines.contentEnds[l0], .right)
            if span.upperBound > l0 {
                for l in (l0 + 1)...span.upperBound {
                    styles[l].quote = max(styles[l].quote, m.quote)
                    hideLine(l)
                }
            }
            equations.append(m.item)
        }

        for (i, m) in matched.enumerated() {
            let t = m.block
            for l in t.startLine...t.endLine {
                styles[l].toggle = max(styles[l].toggle, m.depth)
            }
            if t.startLine < t.summaryLine {
                hideLine(t.startLine)
            }
            let sLine = t.summaryLine
            covered[sLine] = true
            styles[sLine].kind = .text
            styles[sLine].marker = .toggle(open: openStates[i])
            styles[sLine].prefix = m.titleRange.location - lines.starts[sLine]
            styles[sLine].suffix = lines.contentEnds[sLine] - m.titleRange.upperBound
            hide(m.titleRange.upperBound, lines.contentEnds[sLine], .left)
            inlinesIn(m.titleRange)
            hideLine(t.endLine)
        }

        extendCallouts()
        footnotes()
        blankLines(after: frontMatterEnd)
        prefixes()

        for (i, m) in matched.enumerated() where !openStates[i] {
            let t = m.block
            let bodyStart = lines.starts[t.summaryLine + 1]
            let bodyEnd = lines.nextStarts[t.endLine]
            hidden.removeAll { $0.range.location >= bodyStart && $0.range.upperBound <= bodyEnd }
            for l in (t.summaryLine + 1)...t.endLine {
                styles[l].marker = nil
                styles[l].suffix = 0
                hideLine(l)
            }
        }

        spans.sort { $0.range.location < $1.range.location }
        elements.sort { $0.whole.location < $1.whole.location }
    }

    /// L'en-tête YAML (`---` … `---` ou `...` en tout début de texte) : jamais affiché en mode Notion (il porte
    /// l'icône et la couverture de la page ; le mode brut le montre). Rend sa dernière ligne.
    /// Sans ligne après la clôture, il n'y aurait nulle part où poser le curseur : il reste alors affiché tel quel.
    func frontMatter() -> Int {
        guard let l = PageHeader.closingLine(lines) else { return -1 }
        let hide = l < lines.count - 1
        for k in 0...l {
            styles[k].kind = .raw
            covered[k] = true
            if hide { hideLine(k) }
        }
        return l
    }

    func lineInfo(_ l: Int) -> (quote: Int, leadingSpaces: Int, trimmedStart: Int, trimmedEnd: Int, trimmed: String) {
        let s = lines.content(l).utf16
        var i = s.startIndex
        var q = 0
        var afterQuote = 0
        while true {
            var spaces = 0
            var j = i
            var m = afterQuote
            while j < s.endIndex, s[j] == 0x20, spaces < 3 {
                j = s.index(after: j)
                spaces += 1
                m += 1
            }
            guard j < s.endIndex, s[j] == 0x3E else { break }
            j = s.index(after: j)
            m += 1
            if j < s.endIndex, s[j] == 0x20 || s[j] == 0x09 {
                j = s.index(after: j)
                m += 1
            }
            i = j
            afterQuote = m
            q += 1
        }
        var leading = 0
        while i < s.endIndex, s[i] == 0x20 || s[i] == 0x09 {
            i = s.index(after: i)
            leading += 1
        }
        let trimmedStart = lines.starts[l] + afterQuote + leading
        var endIdx = s.endIndex
        var trailing = 0
        while endIdx > i {
            let prev = s.index(before: endIdx)
            if s[prev] == 0x20 || s[prev] == 0x09 {
                endIdx = prev
                trailing += 1
            } else {
                break
            }
        }
        let trimmedEnd = max(trimmedStart, lines.contentEnds[l] - trailing)
        let trimmed = lines.string.substring(with: NSRange(location: trimmedStart, length: trimmedEnd - trimmedStart))
        return (q, leading, trimmedStart, trimmedEnd, trimmed)
    }

    /// Repère et apparie les blocs `<details>` / `<summary>` / `</details>` hors des blocs de code clôturés.
    func scanToggles(after frontMatterEnd: Int) -> [MatchedToggle] {
        struct OpenItem {
            let startLine: Int
            let summaryLine: Int
            let hasOpenAttribute: Bool
            let titleRange: NSRange
            let quote: Int
        }
        var stack: [OpenItem] = []
        var result: [MatchedToggle] = []
        var fence: (char: Character, count: Int, quote: Int)?

        func parseDetailsOpen(_ s: String) -> (tagLen: Int, hasOpen: Bool)? {
            let lower = s.lowercased()
            guard lower.hasPrefix("<details") else { return nil }
            let ns = lower as NSString
            guard ns.length > 8 else { return nil }
            let next = ns.character(at: 8)
            guard next == 0x3E || next == 0x20 || next == 0x09 else { return nil }
            let closeRange = ns.range(of: ">")
            guard closeRange.location != NSNotFound else { return nil }
            let tagLen = closeRange.location + 1
            let attrs = ns.substring(with: NSRange(location: 8, length: closeRange.location - 8))
            let parts = attrs.split { $0 == " " || $0 == "\t" }
            let hasOpen = parts.contains { $0 == "open" || $0.hasPrefix("open=") }
            return (tagLen, hasOpen)
        }

        func parseSummary(_ s: String) -> (openLen: Int, closeLen: Int)? {
            let lower = s.lowercased()
            guard lower.hasPrefix("<summary"), lower.hasSuffix("</summary>") else { return nil }
            let ns = lower as NSString
            guard ns.length >= 19 else { return nil }
            let next = ns.character(at: 8)
            guard next == 0x3E || next == 0x20 || next == 0x09 else { return nil }
            let closeRange = ns.range(of: ">")
            guard closeRange.location != NSNotFound, closeRange.location + 1 + 10 <= ns.length else { return nil }
            return (closeRange.location + 1, 10)
        }

        var l = frontMatterEnd + 1
        while l < lines.count {
            let info = lineInfo(l)
            if let f = fence {
                if info.quote < f.quote {
                    fence = nil
                } else {
                    let count = info.trimmed.prefix { $0 == f.char }.count
                    if count >= f.count, info.trimmed.dropFirst(count).allSatisfy({ $0 == " " || $0 == "\t" }) {
                        fence = nil
                    }
                    l += 1
                    continue
                }
            }
            if info.leadingSpaces < 4, info.trimmed.hasPrefix("```") || info.trimmed.hasPrefix("~~~") {
                let ch = info.trimmed.first!
                let count = info.trimmed.prefix { $0 == ch }.count
                if ch == "~" || !info.trimmed.dropFirst(count).contains("`") {
                    fence = (ch, count, info.quote)
                    l += 1
                    continue
                }
            }
            if let det = parseDetailsOpen(info.trimmed) {
                let nsTrimmed = info.trimmed as NSString
                if det.tagLen == nsTrimmed.length, l + 1 < lines.count {
                    let nextInfo = lineInfo(l + 1)
                    if nextInfo.quote == info.quote, let sum = parseSummary(nextInfo.trimmed) {
                        let tStart = nextInfo.trimmedStart + sum.openLen
                        let tEnd = nextInfo.trimmedEnd - sum.closeLen
                        stack.append(OpenItem(startLine: l, summaryLine: l + 1, hasOpenAttribute: det.hasOpen,
                                              titleRange: NSRange(location: tStart, length: max(0, tEnd - tStart)),
                                              quote: info.quote))
                        l += 2
                        continue
                    }
                } else if det.tagLen < nsTrimmed.length {
                    let afterDetails = nsTrimmed.substring(from: det.tagLen)
                    let ws = afterDetails.utf16.prefix { $0 == 0x20 || $0 == 0x09 }.count
                    let rem = (afterDetails as NSString).substring(from: ws)
                    if let sum = parseSummary(rem) {
                        let tStart = info.trimmedStart + det.tagLen + ws + sum.openLen
                        let tEnd = info.trimmedEnd - sum.closeLen
                        stack.append(OpenItem(startLine: l, summaryLine: l, hasOpenAttribute: det.hasOpen,
                                              titleRange: NSRange(location: tStart, length: max(0, tEnd - tStart)),
                                              quote: info.quote))
                        l += 1
                        continue
                    }
                }
            }
            if info.trimmed.lowercased() == "</details>", let idx = stack.lastIndex(where: { $0.quote == info.quote }) {
                let item = stack[idx]
                stack.removeSubrange(idx..<stack.count)
                let title = lines.string.substring(with: item.titleRange)
                let block = ToggleBlock(startLine: item.startLine, summaryLine: item.summaryLine, endLine: l,
                                        hasOpenAttribute: item.hasOpenAttribute, title: title)
                result.append(MatchedToggle(block: block, titleRange: item.titleRange, depth: idx + 1))
            }
            l += 1
        }
        return result.sorted { $0.block.startLine < $1.block.startLine }
    }

    // MARK: Blocs

    func lineSpan(_ m: Markup) -> ClosedRange<Int>? {
        guard let r = m.range else { return nil }
        let l0 = r.lowerBound.line - 1
        var l1 = r.upperBound.line - 1
        if r.upperBound.column <= 1, l1 > l0 { l1 -= 1 }
        guard l0 >= 0, l0 < lines.count else { return nil }
        return l0...min(max(l0, l1), lines.count - 1)
    }

    func position(_ s: SourceLocation) -> Int {
        if let positionTransform { return positionTransform(s) }
        return lines.offset(line: s.line, column: s.column)
    }

    func children(_ m: Markup, quote: Int, list: Int) {
        for child in m.children { block(child, quote: quote, list: list) }
    }

    func block(_ m: Markup, quote: Int, list: Int) {
        guard let span = lineSpan(m) else { return }
        switch m {
        case is BlockQuote:
            for l in span {
                styles[l].quote = max(styles[l].quote, quote + 1)
                covered[l] = true
            }
            if quote == 0, list == 0 { callout(m, span) }
            children(m, quote: quote + 1, list: list)
        case let ul as UnorderedList:
            for case let item as ListItem in ul.children {
                listItem(item, number: nil, quote: quote, depth: list + 1)
            }
        case let ol as OrderedList:
            var n = Int(ol.startIndex)
            for case let item as ListItem in ol.children {
                listItem(item, number: n, quote: quote, depth: list + 1)
                n += 1
            }
        case let h as Heading:
            heading(h, span)
        case let p as Paragraph:
            for l in span { covered[l] = true }
            if span.count == 1, blockImage(p, line: span.lowerBound) { break }
            let spansBefore = spans.count
            let imagesBefore = images.count
            let elementsBefore = elements.count
            let htmlBefore = inlineHTML.count
            inlines(p)
            wikiImages(in: p)
            wikiLinks(in: p)
            if let r = range(p) {
                inlineEquations(in: r, spansFrom: spansBefore, imagesFrom: imagesBefore)
                autolinks(in: r, spansFrom: spansBefore, imagesFrom: imagesBefore, elementsFrom: elementsBefore,
                          htmlFrom: htmlBefore)
                highlights(in: r, spansFrom: spansBefore, imagesFrom: imagesBefore, elementsFrom: elementsBefore,
                           htmlFrom: htmlBefore)
            }
        case let c as CodeBlock:
            codeBlock(c, span)
        case is ThematicBreak:
            let l = span.lowerBound
            covered[l] = true
            styles[l].kind = .rule
            let start = lines.starts[l] + quotePrefixLength(l, depth: styles[l].quote)
            hide(start, lines.contentEnds[l], .right)
        case let html as HTMLBlock where span.count == 1 && htmlImage(html.rawHTML, at: range(html), line: span.lowerBound):
            covered[span.lowerBound] = true
        case let t as Table where span.count >= 2:
            // Des lignes de paragraphe juste avant le tableau : cmark fait commencer le tableau avec elles et ne donne
            // pas la position du paragraphe. L'en-tête est la ligne juste au-dessus de la séparation (GFM).
            let header = max(span.lowerBound, span.upperBound - 1 - t.body.childCount)
            if header > span.lowerBound { paragraphLines(span.lowerBound..<header) }
            table(header...span.upperBound)
        default:
            // HTML, et le reste : tels quels.
            for l in span {
                covered[l] = true
                styles[l].kind = .raw
            }
        }
    }

    /// Analyse les lignes `range` à part (les autres lignes vidées, pour garder leurs numéros et leurs positions) :
    /// les lignes de paragraphe qu'un tableau a prises avec lui.
    func paragraphLines(_ range: Range<Int>) {
        var source = ""
        for l in 0..<lines.count {
            if range.contains(l) {
                source += neutralizedLine(l)
            } else if l + 1 < lines.count {
                source += "\n"
            }
        }
        for child in Document(parsing: source).children { block(child, quote: 0, list: 0) }
    }

    /// Un encadré (`Callouts.swift`) : la citation `span`, au premier niveau, commence par un paragraphe dont la
    /// première ligne commence par `[!TYPE]`. Le marqueur rejoint le début caché de cette ligne.
    func callout(_ m: Markup, _ span: ClosedRange<Int>) {
        let l0 = span.lowerBound
        guard let first = m.child(at: 0), first is Paragraph, lineSpan(first)?.lowerBound == l0 else { return }
        let rest = trimmedAfterQuote(l0)
        guard let marker = Callout.marker(rest) else { return }
        let content = lines.content(l0)
        styles[l0].prefix = content.utf16.distance(from: content.startIndex, to: rest.startIndex) + marker.length
        styles[l0].callout = marker.kind
        styles[l0].calloutFirst = true
    }

    /// L'encadré s'étend sur toutes les lignes citées qui suivent son titre (la fin donnée par cmark est trop courte
    /// quand un tableau finit la citation). Après l'analyse des blocs, quand toutes les profondeurs sont connues.
    func extendCallouts() {
        var l = 0
        while l < lines.count {
            guard styles[l].calloutFirst, let kind = styles[l].callout else {
                l += 1
                continue
            }
            var end = l
            while end + 1 < lines.count, styles[end + 1].quote > 0, !styles[end + 1].calloutFirst {
                end += 1
                styles[end].callout = kind
            }
            styles[end].calloutLast = true
            l = end + 1
        }
    }

    func listItem(_ item: ListItem, number: Int?, quote: Int, depth: Int) {
        guard let span = lineSpan(item), let range = item.range else { return }
        let l0 = span.lowerBound
        // CommonMark accepte un marqueur vide sans espace ; pendant la frappe il reste du texte.
        if let marker = emptyListMarker(l0), !marker.hasSpace { return }
        for l in span {
            styles[l].indent = depth
            covered[l] = true
        }
        let lineStart = lines.starts[l0]
        var contentStart = lines.contentEnds[l0]
        if let first = item.children.first(where: { _ in true }), let fr = first.range, fr.lowerBound.line == range.lowerBound.line {
            contentStart = position(fr.lowerBound)
        }
        styles[l0].prefix = max(0, contentStart - lineStart)
        let quoteLength = quotePrefixLength(l0, depth: styles[l0].quote)
        for l in span where l != l0 { listContentIndent[l] = max(0, contentStart - lineStart - quoteLength) }
        if let box = item.checkbox {
            styles[l0].marker = .task(checked: box == .checked)
            let prefixText = lines.content(l0).utf16.prefix(styles[l0].prefix)
            if let open = prefixText.firstIndex(of: 0x5B) { // [
                let i = prefixText.distance(from: prefixText.startIndex, to: open)
                styles[l0].taskBox = NSRange(location: lineStart + i, length: 3)
            }
        } else if let number {
            styles[l0].marker = .number(number)
        } else {
            styles[l0].marker = .bullet(level: depth - 1)
        }
        children(item, quote: quote, list: depth)
    }

    func heading(_ h: Heading, _ span: ClosedRange<Int>) {
        let l0 = span.lowerBound
        for l in span { covered[l] = true }
        let content = lines.content(l0)
        let afterMarker = content.utf16.index(content.utf16.startIndex, offsetBy: min(styles[l0].prefix, content.utf16.count))
        let firstLine = content[afterMarker...].drop { $0 == " " || $0 == "\t" || $0 == ">" }
        let afterHashes = firstLine.drop { $0 == "#" }
        // Un titre `# Titre` tient sur une ligne (même après la puce d'une liste : `- # Titre`) et ses `#` sont suivis
        // d'un blanc ou de la fin de ligne ; un titre souligné en a au moins deux (`#titre` puis `---`).
        let atx = firstLine.hasPrefix("#") && (afterHashes.isEmpty || afterHashes.first == " " || afterHashes.first == "\t") && span.count == 1
        if atx {
            styles[l0].kind = .heading(h.level)
            let lineStart = lines.starts[l0]
            let children = Array(h.children)
            if let first = children.first?.range, let last = children.last?.range {
                styles[l0].prefix = position(first.lowerBound) - lineStart
                // `# Titre ##` : les dièses de fermeture sont cachés.
                let end = min(position(last.upperBound), lines.contentEnds[l0])
                let tail = lines.string.substring(with: NSRange(location: end, length: lines.contentEnds[l0] - end))
                // Seulement une vraie fermeture (au moins un dièse) : des espaces seuls sont du texte en cours de frappe.
                if tail.contains("#"), tail.allSatisfy({ $0 == " " || $0 == "#" || $0 == "\t" }) { hide(end, lines.contentEnds[l0], .left) }
            } else {
                styles[l0].prefix = lines.contentEnds[l0] - lineStart
            }
        } else if emptyListMarker(span.upperBound) == nil {
            // Titre souligné (`===` ou `---` sur la ligne suivante) : la ligne de soulignement est cachée.
            for l in span where l != span.upperBound { styles[l].kind = .heading(h.level) }
            hideLine(span.upperBound)
        }
        let spansBefore = spans.count
        let imagesBefore = images.count
        let elementsBefore = elements.count
        let htmlBefore = inlineHTML.count
        inlines(h)
        if let r = contentRange(h) {
            inlineEquations(in: r, spansFrom: spansBefore, imagesFrom: imagesBefore)
            autolinks(in: r, spansFrom: spansBefore, imagesFrom: imagesBefore, elementsFrom: elementsBefore,
                      htmlFrom: htmlBefore)
            highlights(in: r, spansFrom: spansBefore, imagesFrom: imagesBefore, elementsFrom: elementsBefore,
                       htmlFrom: htmlBefore)
        }
    }

    func codeBlock(_ c: CodeBlock, _ span: ClosedRange<Int>) {
        let first = trimmedAfterQuote(span.lowerBound)
        let fence = first.hasPrefix("```") ? "```" : first.hasPrefix("~~~") ? "~~~" : nil
        var info = c.language ?? ""
        if info.isEmpty, let fence {
            let rest = first.dropFirst(fence.count).trimmingCharacters(in: .whitespaces)
            info = rest
        }
        let lang = DocumentKind.CodeLanguage(info: info)
        for l in span {
            covered[l] = true
            styles[l].kind = .code
            styles[l].codeLanguage = lang
        }
        if fence != nil { styles[span.lowerBound].codeOpeningFence = true }
        var contentLines = span
        if let fence, span.count >= 3 || (span.count == 2 && !trimmedAfterQuote(span.upperBound).hasPrefix(fence)) {
            hideLine(span.lowerBound)
            var last = span.upperBound
            if span.count >= 2, trimmedAfterQuote(last).hasPrefix(fence) {
                hideLine(last)
                last -= 1
            }
            contentLines = (span.lowerBound + 1)...last
        }
        styles[contentLines.lowerBound].codeFirst = true
        styles[contentLines.upperBound].codeLast = true
    }

    // MARK: Lignes vides et débuts de ligne

    /// Une ligne réduite à un marqueur, avec ou sans blanc après (hors marques de citation et indentation).
    func emptyListMarker(_ l: Int) -> (number: Int?, hasSpace: Bool)? {
        let info = lineInfo(l)
        let token = info.trimmed
        let number: Int?
        if token == "-" || token == "*" || token == "+" {
            number = nil
        } else {
            guard token.last == "." || token.last == ")" else { return nil }
            let digits = token.dropLast()
            guard (1...9).contains(digits.count), digits.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
                  let n = Int(digits) else { return nil }
            number = n
        }
        return (number, info.trimmedEnd < lines.contentEnds[l])
    }

    /// Un élément vide ne peut pas interrompre un paragraphe en CommonMark. Après l'arbre, on lui donne
    /// néanmoins sa puce dès l'espace, en reprenant la profondeur et la colonne de contenu du parent.
    /// Les blocs de code, HTML, titres réels et autres blocs gardent leur interprétation.
    func emptyListMarkers() {
        for l in 0..<lines.count where styles[l].kind == .text && styles[l].marker == nil {
            guard let marker = emptyListMarker(l), marker.hasSpace else { continue }
            let info = lineInfo(l)
            let nested = styles[l].indent > 0 && info.leadingSpaces >= listContentIndent[l]
            let depth = nested ? styles[l].indent + 1 : 1
            styles[l].indent = depth
            styles[l].marker = marker.number.map { .number($0) } ?? .bullet(level: depth - 1)
            styles[l].prefix = lines.contentEnds[l] - lines.starts[l]
            covered[l] = true
        }
    }

    /// Dans une suite de lignes vides entre deux blocs, une sur deux est cachée en commençant par la première :
    /// une ligne vide sépare deux blocs (comme un espace entre paragraphes), deux lignes vides font un bloc vide.
    func blankLines(after frontMatterEnd: Int) {
        // Un document vide garde sa ligne : c'est là qu'on écrit.
        if lines.count == 1, frontMatterEnd < 0, lines.content(0).allSatisfy({ $0 == " " || $0 == "\t" }) {
            styles[0].kind = .empty
            return
        }
        // Une page réduite à son en-tête garde aussi sa ligne : c'est là qu'on écrit.
        if frontMatterEnd >= 0, lines.count == frontMatterEnd + 2, lines.content(lines.count - 1).allSatisfy({ $0 == " " || $0 == "\t" }) {
            styles[lines.count - 1].kind = .empty
            covered[lines.count - 1] = true
            return
        }
        var runIndex = 0
        for l in (frontMatterEnd + 1)..<lines.count {
            let kind = styles[l].kind
            let blank = kind != .code && kind != .raw && kind != .hidden
                && lines.content(l).allSatisfy { $0 == " " || $0 == "\t" }
                && styles[l].quote == 0
            guard blank else {
                runIndex = 0
                continue
            }
            if runIndex % 2 == 0 {
                hideLine(l)
            } else {
                styles[l].kind = .empty
                covered[l] = true
            }
            runIndex += 1
        }
    }

    /// Cache le début de chaque ligne : symboles de bloc (`# `, `- `), marques de citation, indentation des
    /// lignes de suite d'un élément de liste.
    func prefixes() {
        for l in 0..<lines.count { prefix(l) }
    }

    func prefix(_ l: Int) {
        let style = styles[l]
        guard style.kind != .hidden, style.kind != .raw, style.kind != .rule else { return }
        // Marqueurs de liste et titres : déjà mesurés. Sinon, marques de citation et indentation de liste.
        var length = style.prefix
        if length == 0, style.marker == nil, style.quote > 0 || style.indent > 0 {
            let maxIndent = style.indent == 0 ? 0 : style.kind == .code ? listContentIndent[l] : Int.max
            length = leadingPrefixLength(l, quote: style.quote, maxIndent: maxIndent)
        }
        styles[l].prefix = length
        if length > 0 { hide(lines.starts[l], lines.starts[l] + length, .right) }
    }

    func quotePrefixLength(_ l: Int, depth: Int) -> Int { leadingPrefixLength(l, quote: depth, maxIndent: 0) }

    /// Longueur des marques de citation (`> `, jusqu'à 3 espaces avant chacune) puis d'au plus `maxIndent`
    /// blancs, au début de la ligne.
    func leadingPrefixLength(_ l: Int, quote: Int, maxIndent: Int) -> Int {
        let s = lines.content(l).utf16
        var i = s.startIndex
        var n = 0
        for _ in 0..<quote {
            var spaces = 0
            var j = i
            var m = n
            while j < s.endIndex, s[j] == 0x20, spaces < 3 {
                j = s.index(after: j)
                spaces += 1
                m += 1
            }
            guard j < s.endIndex, s[j] == 0x3E else { break } // >
            j = s.index(after: j)
            m += 1
            if j < s.endIndex, s[j] == 0x20 || s[j] == 0x09 {
                j = s.index(after: j)
                m += 1
            }
            i = j
            n = m
        }
        var w = 0
        while i < s.endIndex, s[i] == 0x20 || s[i] == 0x09, w < maxIndent {
            i = s.index(after: i)
            n += 1
            w += 1
        }
        return n
    }

    func trimmedAfterQuote(_ l: Int) -> Substring {
        let c = lines.content(l)
        let skip = quotePrefixLength(l, depth: styles[l].quote)
        let utf16 = c.utf16
        let start = utf16.index(utf16.startIndex, offsetBy: min(skip, utf16.count))
        return c[start...].drop { $0 == " " || $0 == "\t" }
    }

    /// Cache une ligne entière. Si c'est la dernière (sans fin de ligne), cache la fin de la ligne d'avant.
    func hideLine(_ l: Int) {
        styles[l].kind = .hidden
        styles[l].prefix = 0
        covered[l] = true
        if lines.hasTerminator(l) {
            hide(lines.starts[l], lines.nextStarts[l], .right)
        } else if l > 0 {
            hide(lines.contentEnds[l - 1], lines.contentEnds[l], .left)
        } else {
            hide(0, lines.contentEnds[0], .right)
        }
    }

    func hide(_ start: Int, _ end: Int, _ attach: Attach) {
        guard end > start else { return }
        hidden.append(HiddenRange(NSRange(location: start, length: end - start), attach))
    }

    // MARK: Dans le texte

    /// Longueur des symboles d'ouverture ou de fermeture d'une emphase (`*` / `_` : 1, `**` / `__` : 2).
    /// Dans `cmark-gfm`, une suite `***` (ou `___`) partagée entre gras et italique donne aux deux nœuds le bord
    /// extérieur de la suite entière : chaque nœud reprend ses propres symboles autour de son contenu.
    private func delimiterLength(_ m: Markup) -> Int {
        m is Strong ? 2 : m is Emphasis ? 1 : 0
    }

    func range(_ m: Markup) -> NSRange? {
        guard let r = m.range else { return nil }
        var s = position(r.lowerBound)
        var e = position(r.upperBound)
        let d = delimiterLength(m)
        if d > 0 {
            var left = d, cur = m
            while let first = cur.child(at: 0) {
                let fd = delimiterLength(first)
                if fd == 0 {
                    if let fr = first.range { s = max(s, position(fr.lowerBound) - left) }
                    break
                }
                left += fd
                cur = first
            }
            var right = d
            cur = m
            while cur.childCount > 0, let last = cur.child(at: cur.childCount - 1) {
                let ld = delimiterLength(last)
                if ld == 0 {
                    if let lr = last.range { e = min(e, position(lr.upperBound) + right) }
                    break
                }
                right += ld
                cur = last
            }
        }
        return e >= s ? NSRange(location: s, length: e - s) : nil
    }

    func contentRange(_ m: Markup) -> NSRange? {
        let children = Array(m.children)
        guard let first = children.first, let last = children.last,
              let a = range(first), let b = range(last) else { return nil }
        return NSRange(location: a.location, length: b.upperBound - a.location)
    }

    func inlinesIn(_ titleRange: NSRange) {
        guard titleRange.length > 0 else { return }
        let sub = "x " + Self.neutralizeEquations(in: lines.string.substring(with: titleRange) as NSString)
        let subLines = TextLines(sub as NSString)
        positionTransform = { loc in
            max(titleRange.location, titleRange.location + subLines.offset(line: loc.line, column: loc.column) - 2)
        }
        let spansBefore = spans.count
        let imagesBefore = images.count
        let elementsBefore = elements.count
        let htmlBefore = inlineHTML.count
        let doc = Document(parsing: sub)
        for child in doc.children { inlines(child) }
        positionTransform = nil
        inlineEquations(in: titleRange, spansFrom: spansBefore, imagesFrom: imagesBefore)
        autolinks(in: titleRange, spansFrom: spansBefore, imagesFrom: imagesBefore, elementsFrom: elementsBefore,
                  htmlFrom: htmlBefore)
        highlights(in: titleRange, spansFrom: spansBefore, imagesFrom: imagesBefore, elementsFrom: elementsBefore,
                   htmlFrom: htmlBefore)
    }

    func inlines(_ m: Markup) {
        let children = Array(m.children)
        var underlineOpen: NSRange?
        for child in children {
            if let html = child as? InlineHTML, let r = range(html) {
                inlineHTML.append(r)
                let tag = html.rawHTML.lowercased()
                if tag == "<u>" {
                    underlineOpen = r
                } else if inTable, Self.lineBreakPattern.firstMatch(in: tag, range: NSRange(location: 0, length: (tag as NSString).length)) != nil {
                    // `<br>` dans une cellule : un petit ↵ dessiné sur son `>`, effacé d'un coup.
                    let mark = NSRange(location: r.upperBound - 1, length: 1)
                    hide(r.location, mark.location, .left)
                    spans.append(InlineSpan(range: mark, style: .lineBreak))
                    elements.append(InlineElement(whole: r, content: mark))
                } else if tag == "</u>", let open = underlineOpen {
                    let content = NSRange(location: open.upperBound, length: r.location - open.upperBound)
                    if content.length > 0 {
                        hide(open.location, open.upperBound, .left)
                        hide(r.location, r.upperBound, .left)
                        spans.append(InlineSpan(range: content, style: .underline))
                        elements.append(InlineElement(whole: NSRange(location: open.location, length: r.upperBound - open.location), content: content))
                    }
                    underlineOpen = nil
                }
                continue
            }
            inline(child)
        }
    }

    func inline(_ m: Markup) {
        switch m {
        case is Strong: delimited(m, .strong)
        case is Emphasis: delimited(m, .emphasis)
        case is Strikethrough: delimited(m, .strike)
        case let code as InlineCode:
            guard let whole = range(code) else { return }
            let text = lines.string.substring(with: whole).utf16
            let ticks = text.prefix { $0 == 0x60 }.count
            guard ticks > 0, whole.length > 2 * ticks else { return }
            let content = NSRange(location: whole.location + ticks, length: whole.length - 2 * ticks)
            hide(whole.location, content.location, .left)
            hide(content.upperBound, whole.upperBound, .left)
            spans.append(InlineSpan(range: content, style: .code))
            elements.append(InlineElement(whole: whole, content: content))
        case let link as Link:
            guard let whole = range(link), let content = contentRange(link) else { return }
            if content != whole {
                hide(whole.location, content.location, .left)
                hide(content.upperBound, whole.upperBound, .left)
                elements.append(InlineElement(whole: whole, content: content))
            }
            spans.append(InlineSpan(range: content, style: .link(link.destination ?? "")))
            inlines(link)
        case let image as Image:
            inlineImage(image)
        case let text as Text:
            guard let r = range(text) else { return }
            escapesIn(r)
        case is LineBreak:
            if let r = range(m), r.length > 0, lines.char(r.location) == 0x5C { hide(r.location, r.location + 1, .left) }
        default:
            inlines(m)
        }
    }

    func delimited(_ m: Markup, _ style: InlineStyle) {
        guard let whole = range(m), let content = contentRange(m) else { return }
        hide(whole.location, content.location, .left)
        hide(content.upperBound, whole.upperBound, .left)
        spans.append(InlineSpan(range: content, style: style))
        elements.append(InlineElement(whole: whole, content: content))
        inlines(m)
    }

    /// Les `\` qui protègent un signe de ponctuation sont cachés.
    func escapesIn(_ r: NSRange) {
        var i = r.location
        while i < r.upperBound - 1 {
            if lines.char(i) == 0x5C, isASCIIPunctuation(lines.char(i + 1)) {
                hide(i, i + 1, .left)
                escapes.insert(i)
                i += 2
            } else {
                i += 1
            }
        }
    }
}

// MARK: Images

extension Builder {
    /// `![[nom]]`, `![[nom|200]]`, `![[nom#titre]]` (syntaxe d'Obsidian, que cmark lit comme du texte).
    static let wikiPattern = try! NSRegularExpression(pattern: #"!\[\[([^\[\]\n|#]+)(#[^\[\]\n|]*)?(?:\|([^\[\]\n]*))?\]\]"#)
    static let imgTagPattern = try! NSRegularExpression(pattern: #"^<img\s[^>]*>$"#, options: [.caseInsensitive])

    /// Un paragraphe d'une seule ligne qui n'est qu'une image : un bloc. Toute la ligne est cachée, le curseur
    /// n'y a qu'une position (sa fin), comme sur un séparateur.
    func blockImage(_ p: Paragraph, line l: Int) -> Bool {
        guard let whole = range(p) else { return false }
        let children = Array(p.children)
        var item: ImageItem?
        if children.count == 1, let image = children[0] as? Image, let r = range(image), r == whole {
            item = markdownImage(image, r)
        } else if children.count == 1, let html = children[0] as? InlineHTML, let r = range(html), r == whole {
            item = imgTag(html.rawHTML, r)
        } else {
            let text = lines.string.substring(with: whole) as NSString
            if let m = Self.wikiPattern.firstMatch(in: text as String, range: NSRange(location: 0, length: text.length)),
               m.range.length == text.length {
                item = wikiImage(m, offset: whole.location, in: text)
            }
        }
        guard var image = item else { return false }
        image.line = l
        images.append(image)
        styles[l].kind = .image
        hide(whole.location, lines.contentEnds[l], .right)
        return true
    }

    /// `<img src="…" width="…">` seul sur sa ligne (bloc HTML).
    func htmlImage(_ raw: String, at r: NSRange?, line l: Int) -> Bool {
        guard let r else { return false }
        let start = lines.starts[l] + quotePrefixLength(l, depth: styles[l].quote)
        let text = lines.string.substring(with: NSRange(location: start, length: lines.contentEnds[l] - start))
        let lead = text.utf16.prefix { $0 == 0x20 || $0 == 0x09 }.count
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let tagRange = NSRange(location: start + lead, length: (trimmed as NSString).length)
        guard r.location <= tagRange.location, var image = imgTag(trimmed, tagRange) else { return false }
        image.line = l
        images.append(image)
        styles[l].kind = .image
        hide(tagRange.location, lines.contentEnds[l], .right)
        return true
    }

    /// Lit une balise `<img …>` (src, alt, width) placée à `r` dans le texte.
    func imgTag(_ tag: String, _ r: NSRange) -> ImageItem? {
        let ns = tag as NSString
        guard Self.imgTagPattern.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)) != nil else { return nil }
        func attribute(_ name: String) -> (value: String, range: NSRange)? {
            let pattern = #"\s"# + name + #"\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>"']+))"#
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)) else { return nil }
            for g in 1...3 where m.range(at: g).location != NSNotFound {
                return (ns.substring(with: m.range(at: g)), m.range(at: g))
            }
            return nil
        }
        guard let src = attribute("src") else { return nil }
        let width = attribute("width").flatMap { Int($0.value.trimmingCharacters(in: CharacterSet(charactersIn: "px "))) }
        return ImageItem(syntax: .html, range: r, source: src.value,
                         sourceRange: NSRange(location: r.location + src.range.location, length: src.range.length),
                         alt: attribute("alt")?.value ?? "", width: width, line: nil)
    }

    /// `![alt](chemin "titre")` : le chemin est relu dans le texte (cmark le rend déjà décodé), pour pouvoir le
    /// réécrire tel qu'il est écrit.
    func markdownImage(_ image: Image, _ whole: NSRange) -> ImageItem {
        let altStart = whole.location + 2
        let altEnd = contentRange(image)?.upperBound ?? altStart
        var item = ImageItem(syntax: .markdown, range: whole, source: image.source ?? "", sourceRange: nil,
                             alt: image.plainText, width: nil, line: nil)
        // `![Un chat|300](x.png)` : la largeur d'Obsidian, à la fin du texte alternatif (Q152, 11/11).
        if let o = ImageEditing.obsidianWidth(inAlt: item.alt) {
            item.width = o.width
            item.alt = o.alt
        }
        let s = lines.string
        let end = whole.upperBound
        guard altEnd + 1 < end, s.character(at: altEnd) == 0x5D, s.character(at: altEnd + 1) == 0x28 else { return item } // ](
        var i = altEnd + 2
        while i < end, s.character(at: i) == 0x20 || s.character(at: i) == 0x09 { i += 1 }
        guard i < end else { return item }
        if s.character(at: i) == 0x3C { // <
            var j = i + 1
            while j < end, s.character(at: j) != 0x3E { j += 1 }
            guard j < end else { return item }
            item.sourceRange = NSRange(location: i + 1, length: j - i - 1)
        } else {
            var j = i
            var depth = 0
            while j < end {
                let c = s.character(at: j)
                if c == 0x5C, j + 1 < end { j += 2; continue }
                if c == 0x20 || c == 0x09 { break }
                if c == 0x28 { depth += 1 }
                if c == 0x29 { if depth == 0 { break }; depth -= 1 }
                j += 1
            }
            item.sourceRange = NSRange(location: i, length: j - i)
        }
        if let r = item.sourceRange { item.source = s.substring(with: r) }
        return item
    }

    func wikiImage(_ m: NSTextCheckingResult, offset: Int, in text: NSString) -> ImageItem {
        let name = text.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
        var width: Int?
        if m.range(at: 3).location != NSNotFound {
            // La taille est le dernier segment : `![[x|300]]`, `![[x|300x200]]`, `![[x|un chat|300]]`.
            let last = text.substring(with: m.range(at: 3)).split(separator: "|", omittingEmptySubsequences: false).last
            width = last.flatMap { ImageEditing.sizeWidth(String($0)) }
        }
        let r = m.range(at: 1)
        return ImageItem(syntax: .wiki, range: NSRange(location: offset + m.range.location, length: m.range.length), source: name,
                         sourceRange: NSRange(location: offset + r.location, length: r.length), alt: "", width: width, line: nil)
    }

    /// Une image dans une phrase : une étiquette qui montre son texte alternatif, ou le nom du fichier s'il est vide.
    func inlineImage(_ image: Image) {
        guard let whole = range(image) else { return }
        let item = markdownImage(image, whole)
        images.append(item)
        if let alt = contentRange(image), alt.length > 0 {
            label(item, content: alt)
            inlines(image)
        } else if let src = item.sourceRange, src.length > 0 {
            label(item, content: fileName(in: src))
        }
    }

    /// La fin d'un chemin, après le dernier `/` (ou tout le chemin s'il finit par `/`).
    func fileName(in src: NSRange) -> NSRange {
        let slash = lines.string.range(of: "/", options: .backwards, range: src)
        guard slash.location != NSNotFound, slash.upperBound < src.upperBound else { return src }
        return NSRange(location: slash.upperBound, length: src.upperBound - slash.upperBound)
    }

    func label(_ item: ImageItem, content: NSRange) {
        let whole = item.range
        hide(whole.location, content.location, .left)
        hide(content.upperBound, whole.upperBound, .left)
        spans.append(InlineSpan(range: content, style: .image(item.source)))
        elements.append(InlineElement(whole: whole, content: content))
    }

    /// Les `![[nom]]` dans une phrase (hors du code) : des étiquettes.
    func wikiImages(in p: Paragraph) {
        guard let whole = range(p), lines.string.range(of: "![[", options: [], range: whole).location != NSNotFound else { return }
        let text = lines.string.substring(with: whole) as NSString
        let code = spans.filter { $0.style == .code && NSIntersectionRange($0.range, whole).length > 0 }.map(\.range)
        for m in Self.wikiPattern.matches(in: text as String, range: NSRange(location: 0, length: text.length)) {
            let item = wikiImage(m, offset: whole.location, in: text)
            guard !code.contains(where: { NSIntersectionRange($0, item.range).length > 0 || NSLocationInRange(item.range.location, $0) }),
                  let src = item.sourceRange else { continue }
            images.append(item)
            label(item, content: fileName(in: src))
        }
    }
}

// MARK: Liens entre pages

extension Builder {
    /// `[[nom]]`, `[[nom|libellé]]`, `[[nom#titre]]` (syntaxe d'Obsidian, que cmark lit comme du texte).
    static var wikiLinkPattern: NSRegularExpression { WikiLinks.syntax }

    /// Les `[[nom]]` d'un paragraphe (hors du code, des liens et des images) : le nom, ou le libellé, reste visible ;
    /// les crochets, le `#titre` et le `|` sont cachés comme les symboles d'un lien.
    func wikiLinks(in p: Paragraph) {
        guard let whole = range(p), lines.string.range(of: "[[", options: [], range: whole).location != NSNotFound else { return }
        let text = lines.string.substring(with: whole) as NSString
        let taken = spans.filter {
            switch $0.style {
            case .code, .link, .image: NSIntersectionRange($0.range, whole).length > 0
            default: false
            }
        }.map(\.range) + images.map(\.range).filter { NSIntersectionRange($0, whole).length > 0 }
        for m in Self.wikiLinkPattern.matches(in: text as String, range: NSRange(location: 0, length: text.length)) {
            let link = NSRange(location: whole.location + m.range.location, length: m.range.length)
            let name = text.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty,
                  !taken.contains(where: { NSIntersectionRange($0, link).length > 0 || NSLocationInRange(link.location, $0) }) else { continue }
            let label = m.range(at: 3)
            let shown = label.location != NSNotFound && label.length > 0 ? label : m.range(at: 1)
            let content = NSRange(location: whole.location + shown.location, length: shown.length)
            hide(link.location, content.location, .left)
            hide(content.upperBound, link.upperBound, .left)
            spans.append(InlineSpan(range: content, style: .wikiLink(name)))
            elements.append(InlineElement(whole: link, content: content))
        }
    }
}

extension Builder {
    /// Les adresses écrites telles quelles (`https://…`, `www.…`, courriels ; `Autolinks`, Q152) du bloc
    /// `container` deviennent des liens, hors du code, des liens, des images, des équations et du HTML. Rien n'est
    /// caché : l'adresse reste visible entière. Une mise en forme dont un symbole est dans l'adresse
    /// (`https://x.fr/*a*b`) est défaite, comme sur GitHub, où l'adresse est lue avant elle.
    /// `…From` : où commencent, dans chaque tableau, ce que l'analyse de ce bloc a ajouté (seul regardé : pas de
    /// parcours de tout le document à chaque bloc).
    func autolinks(in container: NSRange, spansFrom: Int, imagesFrom: Int, elementsFrom: Int, htmlFrom: Int) {
        let s = lines.string
        guard container.length >= 4,
              s.range(of: "://", options: [], range: container).location != NSNotFound
                || s.range(of: "www.", options: [], range: container).location != NSNotFound
                || s.range(of: "@", options: [], range: container).location != NSNotFound else { return }
        var excluded = images[imagesFrom...].map(\.range) + inlineHTML[htmlFrom...]
        let blockElements = elements[elementsFrom...]
        for span in spans[spansFrom...] {
            switch span.style {
            case .code, .link, .wikiLink, .image, .math, .lineBreak, .footnote:
                excluded.append(span.range)
                if let el = blockElements.first(where: { $0.content == span.range }) { excluded.append(el.whole) }
            default:
                break
            }
        }
        let l0 = lines.line(containing: container.location)
        let l1 = lines.line(containing: max(container.location, container.upperBound - 1))
        var found: [Autolink] = []
        for l in l0...l1 {
            let lineStart = lines.starts[l] + quotePrefixLength(l, depth: styles[l].quote)
            let lineEnd = lines.contentEnds[l]
            guard lineEnd > lineStart else { continue }
            let scan = NSIntersectionRange(container, NSRange(location: lineStart, length: lineEnd - lineStart))
            guard scan.length >= 4 else { continue }
            found += Autolinks.find(in: s, range: scan, excluded: excluded)
        }
        for link in found {
            let r = link.range
            var undone: [InlineElement] = []
            elements[elementsFrom...].removeAll { el in
                guard NSIntersectionRange(el.opener, r).length > 0 || NSIntersectionRange(el.closer, r).length > 0,
                      let i = spans[spansFrom...].firstIndex(where: {
                          $0.range == el.content && [.strong, .emphasis, .strike, .underline, .highlight].contains($0.style)
                      }) else { return false }
                spans.remove(at: i)
                undone.append(el)
                return true
            }
            if !undone.isEmpty {
                hidden.removeAll { h in undone.contains { $0.opener == h.range || $0.closer == h.range } }
            }
            spans.append(InlineSpan(range: r, style: .link(link.destination)))
        }
    }

    /// Les surlignages `==texte==` (`Highlights`, Q152 5/11) du bloc `container`, une fois ses mises en forme et ses
    /// adresses trouvées : symboles cachés (accrochés à gauche, comme ceux du gras), le texte entre eux surligné.
    func highlights(in container: NSRange, spansFrom: Int, imagesFrom: Int, elementsFrom: Int, htmlFrom: Int) {
        let s = lines.string
        guard container.length >= 5, s.range(of: "==", options: .literal, range: container).location != NSNotFound else { return }
        var excluded = images[imagesFrom...].map(\.range) + inlineHTML[htmlFrom...]
        let blockElements = Array(elements[elementsFrom...])
        var nesting: [InlineElement] = []
        for span in spans[spansFrom...] {
            let el = blockElements.first { $0.content == span.range }
            switch span.style {
            case .code, .wikiLink, .image, .math, .lineBreak, .footnote:
                excluded.append(el?.whole ?? span.range)
            case .link:
                guard let el else {
                    // Une adresse écrite telle quelle (`Autolinks`) : rien dedans.
                    excluded.append(span.range)
                    continue
                }
                if lines.char(el.whole.location) == 0x3C {
                    // `<https://…>` : l'adresse entière.
                    excluded.append(el.whole)
                } else {
                    // `[texte](adresse)` : le texte peut être surligné, pas l'adresse.
                    excluded += [el.opener, el.closer]
                    nesting.append(el)
                }
            default:
                if let el { nesting.append(el) }
            }
        }
        let pairs = Highlights.find(in: s, range: container, excluded: excluded, elements: nesting,
                                    escaped: { $0 > 0 && self.escapes.contains($0 - 1) })
        for p in pairs {
            hide(p.whole.location, p.content.location, .left)
            hide(p.content.upperBound, p.whole.upperBound, .left)
            spans.append(InlineSpan(range: p.content, style: .highlight))
            elements.append(InlineElement(whole: p.whole, content: p.content))
        }
    }

    /// Les notes de bas de page (`Footnotes.swift`), hors du code, des liens, des images et des équations.
    func footnotes() {
        guard !footnoteLabels.isEmpty else { return }
        var excluded = images.map(\.range)
        for span in spans {
            switch span.style {
            case .code, .link, .wikiLink, .image, .math: excluded.append(span.range)
            default: break
            }
        }
        Footnotes.resolve(lines: lines, styles: &styles, spans: &spans, elements: &elements, hidden: &hidden, excluded: excluded)
    }
}

func isASCIIPunctuation(_ c: unichar) -> Bool {
    (0x21...0x2F).contains(c) || (0x3A...0x40).contains(c) || (0x5B...0x60).contains(c) || (0x7B...0x7E).contains(c)
}

// MARK: Tableaux

extension Builder {
    static let lineBreakPattern = try! NSRegularExpression(pattern: #"^<br\s*/?>$"#)

    /// Un tableau : cellules découpées ici (les positions de cmark-gfm dans les cellules ne sont pas sûres), barres
    /// et blancs de bord cachés, la ligne `| --- |` cachée ; l'espace (ou la barre) juste avant chaque cellule reste
    /// visible : c'est la place du curseur au début de la cellule.
    func table(_ span: ClosedRange<Int>) {
        let header = span.lowerBound
        var rows: [TableRow] = []
        var delimiter: TableRow?
        for l in span {
            covered[l] = true
            let base = styles[l].prefix > 0 ? styles[l].prefix
                : leadingPrefixLength(l, quote: styles[l].quote, maxIndent: styles[l].indent > 0 ? listContentIndent[l] : 0)
            if l == header + 1 {
                delimiter = TableSplitter.row(lines.string, line: l, start: lines.starts[l] + base, end: lines.contentEnds[l])
                hideLine(l)
                continue
            }
            rows.append(tableRow(l, base: base, header: l == header))
        }
        guard let delimiter else { return }
        tables.append(TableBlock(startLine: header, endLine: span.upperBound,
                                 alignments: delimiter.cells.map { TableSplitter.alignment(lines.string, $0) },
                                 rows: rows, delimiter: delimiter))
    }

    /// Une ligne de tableau (en-tête ou corps) : ses cellules, ses passages cachés, les mises en forme des cellules.
    /// `base` : la longueur du début de ligne avant le tableau (marques de citation, retrait de liste).
    func tableRow(_ l: Int, base: Int, header: Bool) -> TableRow {
        let row = TableSplitter.row(lines.string, line: l, start: lines.starts[l] + base, end: lines.contentEnds[l])
        styles[l].kind = .table
        styles[l].tableHeader = header
        guard let first = row.cells.first else { return row }
        styles[l].prefix = first.content.location - lines.starts[l]
        for (k, cell) in row.cells.enumerated() {
            if k > 0 { hide(row.cells[k - 1].content.upperBound, cell.slot ?? cell.content.location, .left) }
            cellInlines(cell.content)
        }
        let end = row.cells[row.cells.count - 1].content.upperBound
        styles[l].suffix = lines.contentEnds[l] - end
        hide(end, lines.contentEnds[l], .left)
        return row
    }

    /// Les mises en forme d'une cellule, analysées à part (comme GFM, qui découpe les cellules d'abord). Une cellule
    /// sans aucun signe n'a rien à analyser.
    func cellInlines(_ r: NSRange) {
        guard r.length > 0 else { return }
        let text = lines.string.substring(with: r)
        guard text.contains(where: { "*_`~[<!\\&$".contains($0) }) || text.contains("://") || text.contains("www.")
                || text.contains("==") else { return }
        let before = spans.count
        inTable = true
        inlinesIn(r)
        inTable = false
        // GFM retire le `\` de `\|` même dans du code : il y est caché aussi.
        for span in spans[before...] where span.style == .code {
            var i = span.range.location
            while i < span.range.upperBound - 1 {
                if lines.char(i) == 0x5C, lines.char(i + 1) == 0x7C {
                    hide(i, i + 1, .left)
                    escapes.insert(i)
                }
                i += 1
            }
        }
    }
}

// MARK: Équations

extension Builder {
    /// Repère les équations en bloc `$$…$$` (sur une ou plusieurs lignes) hors des blocs de code clôturés ou indentés.
    func scanBlockEquations(after frontMatterEnd: Int, toggles: [MatchedToggle]) -> [MatchedEquation] {
        struct OpenBlock {
            let startLine: Int
            let trimmedStart: Int
            let quote: Int
        }
        var openBlock: OpenBlock?
        var result: [MatchedEquation] = []
        var fence: (char: Character, count: Int, quote: Int)?
        var toggleLines = Set<Int>()
        for m in toggles {
            toggleLines.insert(m.block.startLine)
            toggleLines.insert(m.block.summaryLine)
            toggleLines.insert(m.block.endLine)
        }

        func hasUnescapedDollar(in r: NSRange) -> Bool {
            var i = r.location
            while i < r.upperBound {
                let c = lines.char(i)
                if c == 0x5C { i += 2; continue }
                if c == 0x24 { return true }
                i += 1
            }
            return false
        }

        var l = frontMatterEnd + 1
        while l < lines.count {
            let info = lineInfo(l)
            if let f = fence {
                if info.quote < f.quote {
                    fence = nil
                } else {
                    let count = info.trimmed.prefix { $0 == f.char }.count
                    if info.leadingSpaces < 4, count >= f.count, info.trimmed.dropFirst(count).allSatisfy({ $0 == " " || $0 == "\t" }) {
                        fence = nil
                    }
                    l += 1
                    continue
                }
            }
            if toggleLines.contains(l) {
                openBlock = nil
                l += 1
                continue
            }
            if let open = openBlock {
                if info.quote < open.quote {
                    openBlock = nil
                } else if info.quote == open.quote, info.leadingSpaces < 4, info.trimmed == "$$" {
                    let whole = NSRange(location: open.trimmedStart, length: info.trimmedEnd - open.trimmedStart)
                    let latexRange: NSRange
                    let latex: String
                    if l == open.startLine + 1 {
                        latexRange = NSRange(location: lines.contentEnds[open.startLine], length: 0)
                        latex = ""
                    } else {
                        let firstLine = open.startLine + 1
                        let lastLine = l - 1
                        let lStart = lines.starts[firstLine] + quotePrefixLength(firstLine, depth: open.quote)
                        let lEnd = lines.contentEnds[lastLine]
                        latexRange = NSRange(location: lStart, length: max(0, lEnd - lStart))
                        var parts: [String] = []
                        for k in firstLine...lastLine {
                            let s = lines.starts[k] + quotePrefixLength(k, depth: open.quote)
                            let e = max(s, lines.contentEnds[k])
                            parts.append(lines.string.substring(with: NSRange(location: s, length: e - s)))
                        }
                        latex = parts.joined(separator: "\n")
                    }
                    result.append(MatchedEquation(item: EquationItem(range: whole, latexRange: latexRange,
                                                                     latex: latex, blockLines: open.startLine...l),
                                                  quote: open.quote))
                    openBlock = nil
                    l += 1
                    continue
                } else {
                    l += 1
                    continue
                }
            }
            if info.leadingSpaces < 4, info.trimmed.hasPrefix("```") || info.trimmed.hasPrefix("~~~") {
                let ch = info.trimmed.first!
                let count = info.trimmed.prefix { $0 == ch }.count
                if ch == "~" || !info.trimmed.dropFirst(count).contains("`") {
                    fence = (ch, count, info.quote)
                    l += 1
                    continue
                }
            }
            if info.leadingSpaces < 4 {
                let nsTrimmed = info.trimmed as NSString
                if nsTrimmed.length >= 4, info.trimmed.hasPrefix("$$"), info.trimmed.hasSuffix("$$") {
                    let inner = NSRange(location: info.trimmedStart + 2, length: info.trimmedEnd - info.trimmedStart - 4)
                    if !hasUnescapedDollar(in: inner) {
                        let whole = NSRange(location: info.trimmedStart, length: info.trimmedEnd - info.trimmedStart)
                        let latex = lines.string.substring(with: inner).trimmingCharacters(in: .whitespaces)
                        result.append(MatchedEquation(item: EquationItem(range: whole, latexRange: inner,
                                                                         latex: latex, blockLines: l...l),
                                                      quote: info.quote))
                        l += 1
                        continue
                    }
                } else if info.trimmed == "$$" {
                    openBlock = OpenBlock(startLine: l, trimmedStart: info.trimmedStart, quote: info.quote)
                    l += 1
                    continue
                }
            }
            l += 1
        }
        return result
    }

    /// La ligne `l` avec l'intérieur de ses équations `$…$` neutralisé pour `cmark` (`_`, `*`, `\`, `<`, `[` remplacés
    /// par `a`, même nombre d'octets UTF-8 et d'unités UTF-16).
    func neutralizedLine(_ l: Int) -> String {
        Footnotes.neutralize(neutralizedEquations(l), labels: footnoteLabels)
    }

    func neutralizedEquations(_ l: Int) -> String {
        let full = NSRange(location: lines.starts[l], length: lines.nextStarts[l] - lines.starts[l])
        let contentLen = lines.contentEnds[l] - lines.starts[l]
        guard contentLen >= 3,
              lines.string.range(of: "$", options: [], range: NSRange(location: lines.starts[l], length: contentLen)).location != NSNotFound
        else {
            return lines.string.substring(with: full)
        }
        let content = lines.string.substring(with: NSRange(location: lines.starts[l], length: contentLen)) as NSString
        let term = lines.string.substring(with: NSRange(location: lines.contentEnds[l], length: lines.nextStarts[l] - lines.contentEnds[l]))
        return Self.neutralizeEquations(in: content) + term
    }

    static let markdownActiveInMath: Set<unichar> = [0x2A, 0x5F, 0x7E, 0x60, 0x5B, 0x5D, 0x3C, 0x3E, 0x5C, 0x26, 0x21, 0x23]

    static func neutralizeEquations(in s: NSString) -> String {
        let eqs = findInlineEquations(in: NSRange(location: 0, length: s.length), string: s)
        guard !eqs.isEmpty else { return s as String }
        var chars = [unichar](repeating: 0, count: s.length)
        s.getCharacters(&chars, range: NSRange(location: 0, length: s.length))
        var changed = false
        for eq in eqs where eq.length > 2 {
            for k in (eq.location + 1)..<(eq.upperBound - 1) where markdownActiveInMath.contains(chars[k]) {
                chars[k] = 0x61 // 'a'
                changed = true
            }
        }
        return changed ? String(utf16CodeUnits: chars, count: chars.count) : (s as String)
    }

    /// Repère les équations `$…$` dans `containerRange` (hors du code et des liens/URL).
    func inlineEquations(in containerRange: NSRange, spansFrom: Int, imagesFrom: Int) {
        guard containerRange.length >= 3,
              lines.string.range(of: "$", options: [], range: containerRange).location != NSNotFound else { return }
        var cmarkExcluded: [NSRange] = []
        for span in spans[spansFrom...] {
            switch span.style {
            case .code, .link, .wikiLink, .image, .lineBreak:
                cmarkExcluded.append(span.range)
            default:
                break
            }
        }
        for el in elements where NSIntersectionRange(el.whole, containerRange).length > 0 {
            if spans[spansFrom...].contains(where: {
                switch $0.style {
                case .code, .link, .wikiLink, .image, .lineBreak: return $0.range == el.content
                default: return false
                }
            }) {
                cmarkExcluded.append(el.whole)
            }
        }
        for img in images[imagesFrom...] {
            cmarkExcluded.append(img.range)
        }
        let l0 = lines.line(containing: containerRange.location)
        let l1 = lines.line(containing: max(containerRange.location, containerRange.upperBound - 1))
        for l in l0...l1 {
            let lineStart = lines.starts[l] + quotePrefixLength(l, depth: styles[l].quote)
            let lineEnd = lines.contentEnds[l]
            guard lineEnd > lineStart else { continue }
            let scanRange = NSIntersectionRange(containerRange, NSRange(location: lineStart, length: lineEnd - lineStart))
            guard scanRange.length >= 3 else { continue }
            let found = Self.findInlineEquations(in: scanRange, string: lines.string, extraExcluded: cmarkExcluded)
            for whole in found {
                let content = NSRange(location: whole.location + 1, length: whole.length - 2)
                let latex = lines.string.substring(with: content)
                escapes.subtract(whole.location..<whole.upperBound)
                hidden.removeAll { $0.range.location >= whole.location && $0.range.upperBound <= whole.upperBound }
                hide(whole.location, content.location, .left)
                hide(content.upperBound, whole.upperBound, .left)
                spans.append(InlineSpan(range: content, style: .math(latex)))
                elements.append(InlineElement(whole: whole, content: content))
                equations.append(EquationItem(range: whole, latexRange: content, latex: latex, blockLines: nil))
            }
        }
    }

    /// Passages d'une ligne où `$` ne peut ni ouvrir ni fermer une équation : code `` `…` ``, liens, URL.
    static func excludedInlineRanges(in range: NSRange, string: NSString) -> [NSRange] {
        var out: [NSRange] = []
        let end = range.upperBound
        var i = range.location
        while i < end {
            let c = string.character(at: i)
            if c == 0x5C {
                i += 2
                continue
            }
            if c == 0x60 {
                var ticks = 0
                while i + ticks < end, string.character(at: i + ticks) == 0x60 { ticks += 1 }
                var j = i + ticks
                var closeEnd: Int?
                while j < end {
                    if string.character(at: j) == 0x60 {
                        var cTicks = 0
                        while j + cTicks < end, string.character(at: j + cTicks) == 0x60 { cTicks += 1 }
                        if cTicks == ticks {
                            closeEnd = j + cTicks
                            break
                        }
                        j += cTicks
                    } else {
                        j += 1
                    }
                }
                if let closeEnd {
                    out.append(NSRange(location: i, length: closeEnd - i))
                    i = closeEnd
                } else {
                    i += ticks
                }
                continue
            }
            if c == 0x5D, i + 1 < end, string.character(at: i + 1) == 0x28 {
                var k = i + 2
                var depth = 0
                var closeParen: Int?
                while k < end {
                    let ch = string.character(at: k)
                    if ch == 0x5C { k += 2; continue }
                    if ch == 0x28 { depth += 1 }
                    else if ch == 0x29 {
                        if depth == 0 { closeParen = k; break }
                        depth -= 1
                    }
                    k += 1
                }
                if let closeParen {
                    out.append(NSRange(location: i, length: closeParen + 1 - i))
                    i = closeParen + 1
                    continue
                }
            }
            if c == 0x5B || (c == 0x21 && i + 1 < end && string.character(at: i + 1) == 0x5B) {
                let bracketStart = c == 0x21 ? i + 1 : i
                var j = bracketStart + 1
                var closeBracket: Int?
                while j < end {
                    let ch = string.character(at: j)
                    if ch == 0x5C { j += 2; continue }
                    if ch == 0x60 || ch == 0x5B { break }
                    if ch == 0x5D { closeBracket = j; break }
                    j += 1
                }
                if let closeBracket, closeBracket + 1 < end {
                    let next = string.character(at: closeBracket + 1)
                    if next == 0x28 {
                        var k = closeBracket + 2
                        var depth = 0
                        var closeParen: Int?
                        while k < end {
                            let ch = string.character(at: k)
                            if ch == 0x5C { k += 2; continue }
                            if ch == 0x28 { depth += 1 }
                            else if ch == 0x29 {
                                if depth == 0 { closeParen = k; break }
                                depth -= 1
                            }
                            k += 1
                        }
                        if let closeParen {
                            out.append(NSRange(location: i, length: closeParen + 1 - i))
                            i = closeParen + 1
                            continue
                        }
                    } else if next == 0x5B {
                        var k = closeBracket + 2
                        var closeRef: Int?
                        while k < end {
                            let ch = string.character(at: k)
                            if ch == 0x5C { k += 2; continue }
                            if ch == 0x5D { closeRef = k; break }
                            k += 1
                        }
                        if let closeRef {
                            out.append(NSRange(location: i, length: closeRef + 1 - i))
                            i = closeRef + 1
                            continue
                        }
                    } else if next == 0x3A {
                        out.append(NSRange(location: i, length: end - i))
                        return out
                    }
                }
            }
            if c == 0x3C {
                var j = i + 1
                var closeAngle: Int?
                while j < end {
                    let ch = string.character(at: j)
                    if ch == 0x20 || ch == 0x09 || ch == 0x3C { break }
                    if ch == 0x3E { closeAngle = j; break }
                    j += 1
                }
                if let closeAngle, closeAngle > i + 1 {
                    let inner = string.substring(with: NSRange(location: i + 1, length: closeAngle - i - 1)).lowercased()
                    if inner.contains("://") || inner.hasPrefix("mailto:") || inner.contains("@") {
                        out.append(NSRange(location: i, length: closeAngle + 1 - i))
                        i = closeAngle + 1
                        continue
                    }
                }
            }
            let rem = NSRange(location: i, length: end - i)
            if (c == 0x68 || c == 0x48 || c == 0x77 || c == 0x57),
               string.range(of: "https://", options: [.anchored, .caseInsensitive], range: rem).location != NSNotFound
                || string.range(of: "http://", options: [.anchored, .caseInsensitive], range: rem).location != NSNotFound
                || string.range(of: "www.", options: [.anchored, .caseInsensitive], range: rem).location != NSNotFound {
                var j = i
                while j < end {
                    let ch = string.character(at: j)
                    if ch == 0x20 || ch == 0x09 || ch == 0x3C || ch == 0x3E { break }
                    j += 1
                }
                out.append(NSRange(location: i, length: j - i))
                i = j
                continue
            }
            i += 1
        }
        return out
    }

    /// Trouve les équations `$…$` sur une ligne selon les règles de Pandoc : `$` ouvrant non suivi d'espace, `$`
    /// fermant non précédé d'espace ni suivi d'un chiffre, `\$` ignoré, rien dans le code ni les liens/URL.
    static func findInlineEquations(in range: NSRange, string: NSString, extraExcluded: [NSRange] = []) -> [NSRange] {
        guard range.length >= 3, string.range(of: "$", options: [], range: range).location != NSNotFound else { return [] }
        let excluded = excludedInlineRanges(in: range, string: string) + extraExcluded
        func excludedAt(_ p: Int) -> NSRange? {
            excluded.first { p >= $0.location && p < $0.upperBound }
        }
        var results: [NSRange] = []
        let end = range.upperBound
        var i = range.location
        while i < end {
            if let ex = excludedAt(i) {
                i = ex.upperBound
                continue
            }
            let c = string.character(at: i)
            if c == 0x5C {
                i += 2
                continue
            }
            if c == 0x24 {
                var dollars = 0
                while i + dollars < end, string.character(at: i + dollars) == 0x24 { dollars += 1 }
                if dollars > 1 {
                    i += dollars
                    continue
                }
                let openPos = i
                guard openPos + 1 < end else { break }
                let afterOpen = string.character(at: openPos + 1)
                guard afterOpen != 0x20, afterOpen != 0x09 else {
                    i += 1
                    continue
                }
                var j = openPos + 1
                var closePos: Int?
                var hitMultipleDollars = false
                while j < end {
                    if excludedAt(j) != nil { break }
                    let ch = string.character(at: j)
                    if ch == 0x5C {
                        j += 2
                        continue
                    }
                    if ch == 0x60 { break }
                    if ch == 0x24 {
                        if j + 1 < end, string.character(at: j + 1) == 0x24 {
                            hitMultipleDollars = true
                        } else {
                            closePos = j
                        }
                        break
                    }
                    j += 1
                }
                if let close = closePos, close > openPos + 1 {
                    let beforeClose = string.character(at: close - 1)
                    let afterClose: unichar = close + 1 < end ? string.character(at: close + 1) : 0
                    let validClose = beforeClose != 0x20 && beforeClose != 0x09 && !(0x30...0x39).contains(afterClose)
                    if validClose {
                        results.append(NSRange(location: openPos, length: close - openPos + 1))
                        i = close + 1
                        continue
                    } else {
                        i = close
                        continue
                    }
                } else if hitMultipleDollars {
                    var d = j
                    while d < end, string.character(at: d) == 0x24 { d += 1 }
                    i = d
                    continue
                }
            }
            i += 1
        }
        return results
    }
}
