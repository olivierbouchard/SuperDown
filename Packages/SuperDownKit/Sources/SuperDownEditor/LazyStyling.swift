import AppKit
import SuperDownCore

/// La mise en forme des gros documents (décision Q111) : la partie visible d'abord, le reste par morceaux, en
/// arrière-plan, sans bloquer la frappe. Le texte n'est jamais touché, seulement ses attributs.
///
/// Pourquoi par morceaux, dans l'ordre du texte : `NSTextStorage` range ses attributs en « plages » (une suite de
/// caractères aux mêmes attributs) dans un tableau. Poser un attribut au milieu d'un texte déjà découpé en milliers de
/// plages déplace en mémoire toutes celles qui suivent ; les passes sur tout le texte (lignes, puis mises en forme,
/// puis passages cachés, puis tableaux) le faisaient à chaque passage : 12 à 27 s pour 2 Mo (mesuré). Morceau par
/// morceau, dans l'ordre, ce qui suit le morceau est encore une seule plage : presque rien à déplacer.
///
/// Le résultat est le même qu'une mise en forme d'un seul coup : chaque opération du `Styler` ne regarde que les
/// caractères qu'elle touche, et un morceau ne coupe jamais un tableau ni un bloc de code (tests `MiseEnFormeParMorceauxTests`).
extension EditorController {
    /// Il reste des lignes à mettre en forme.
    public var isStylingPending: Bool { !unstyledLines.isEmpty }

    /// L'index des passages de l'analyse en cours (refait seulement quand l'analyse change).
    var styleIndex: StyleIndex {
        if let cached = styleIndexCache, cached.version == analysisVersion { return cached.index }
        let index = StyleIndex(analysis)
        styleIndexCache = (analysisVersion, index)
        return index
    }

    /// Remet en forme les lignes `range` après un changement du texte (`oldLineCount` : nombre de lignes d'avant ;
    /// `prefix`, `suffix` : lignes inchangées au début et à la fin, d'après les empreintes).
    func styleChangedLines(_ range: Range<Int>, oldLineCount: Int, prefix: Int, suffix: Int) {
        shiftUnstyledLines(oldLineCount: oldLineCount, newLineCount: analysis.lines.count, prefix: prefix, suffix: suffix,
                           replaced: range)
        if range.count > styleTuning.lazyThreshold {
            unstyledLines.insert(integersIn: range)
            styleVisibleLines()
            scheduleBackgroundStyling()
            return
        }
        // Un tableau ou un bloc de code dont une partie attend encore : tout le bloc (les largeurs des colonnes se
        // mesurent sur le texte mis en forme).
        if !unstyledLines.isEmpty {
            let aligned = alignedLines(range)
            if unstyledLines.intersects(integersIn: aligned) {
                styleInOrder(aligned)
                return
            }
        }
        Styler.style(lines: range, in: analysis, storage: storage, theme: theme,
                     images: { [unowned self] in imageDisplay(line: $0) },
                     wikiLinkMissing: { [unowned self] in wikiLinkMissing($0) },
                     pageLinkMissing: { [unowned self] in pageLinkMissing($0) })
        layoutTables(restyled: range)
    }

    /// Tout est à remettre en forme (thème, mode brut quitté, genre du document) : gros document, d'abord la partie
    /// visible. Les attributs d'avant sont effacés d'un coup (une seule plage) : remettre en forme un texte déjà
    /// découpé déplacerait ses plages à chaque morceau.
    /// Rend `false` si le document est petit (mise en forme d'un seul coup, comme avant).
    func restyleAllLazily() -> Bool {
        let n = analysis.lines.count
        guard n > styleTuning.lazyThreshold else {
            unstyledLines = IndexSet()
            return false
        }
        storage.setAttributes([:], range: NSRange(location: 0, length: storage.length))
        unstyledLines = IndexSet(integersIn: 0..<n)
        styleVisibleLines()
        scheduleBackgroundStyling()
        return true
    }

    /// Décale les lignes en attente après un changement : les lignes d'avant `prefix` gardent leur numéro, celles des
    /// `suffix` dernières suivent la variation du nombre de lignes, celles du milieu sont remises en forme (`replaced`).
    private func shiftUnstyledLines(oldLineCount: Int, newLineCount: Int, prefix: Int, suffix: Int, replaced: Range<Int>) {
        guard !unstyledLines.isEmpty else { return }
        var next = IndexSet()
        let delta = newLineCount - oldLineCount
        for r in unstyledLines.rangeView {
            let before = r.clamped(to: 0..<min(prefix, oldLineCount))
            if !before.isEmpty { next.insert(integersIn: before) }
            let tailStart = max(prefix, oldLineCount - suffix)
            let after = r.clamped(to: tailStart..<oldLineCount)
            if !after.isEmpty { next.insert(integersIn: (after.lowerBound + delta)..<(after.upperBound + delta)) }
        }
        next.remove(integersIn: replaced)
        next.remove(integersIn: newLineCount..<max(newLineCount, next.last.map { $0 + 1 } ?? 0))
        unstyledLines = next
    }

    /// Étend `range` pour ne couper ni un tableau ni un bloc de code.
    func alignedLines(_ range: Range<Int>) -> Range<Int> {
        let styles = analysis.styles
        let n = styles.count
        var lo = max(0, min(range.lowerBound, n))
        var hi = max(lo, min(range.upperBound, n))
        let index = styleIndex
        var changed = true
        while changed {
            changed = false
            while lo > 0, lo < n, styles[lo].kind == .code, styles[lo - 1].kind == .code { lo -= 1; changed = true }
            while hi > 0, hi < n, styles[hi].kind == .code, styles[hi - 1].kind == .code { hi += 1; changed = true }
            if let t = index.table(containing: lo), t.lowerBound < lo { lo = t.lowerBound; changed = true }
            if hi > 0, let t = index.table(containing: hi - 1), t.upperBound > hi { hi = t.upperBound; changed = true }
        }
        return lo..<hi
    }

    /// Met en forme `range` morceau par morceau, dans l'ordre du texte (`range` est déjà aligné sur les blocs).
    func styleInOrder(_ range: Range<Int>) {
        var l = range.lowerBound
        while l < range.upperBound {
            let chunk = alignedLines(l..<min(range.upperBound, l + styleTuning.chunkLines))
            styleChunk(chunk)
            l = max(chunk.upperBound, l + 1)
        }
    }

    private func styleChunk(_ chunk: Range<Int>) {
        guard !chunk.isEmpty else { return }
        let a = analysis
        let start = a.lines.starts[chunk.lowerBound]
        let end = a.lines.nextStarts[chunk.upperBound - 1]
        storage.beginEditing()
        Styler.style(lines: chunk, in: a, storage: storage, theme: theme,
                     images: { [unowned self] in imageDisplay(line: $0) },
                     wikiLinkMissing: { [unowned self] in wikiLinkMissing($0) },
                     pageLinkMissing: { [unowned self] in pageLinkMissing($0) },
                     slices: styleIndex.slices(start: start, end: end, in: a))
        layoutTables(restyled: chunk)
        storage.endEditing()
        unstyledLines.remove(integersIn: chunk)
    }

    /// Met en forme ce qui attend dans les lignes `first...last`, avec `visibleBefore` lignes visibles avant et
    /// `visibleAfter` après (les lignes cachées, sans hauteur, ne comptent pas).
    func styleLines(_ first: Int, through last: Int) {
        guard !unstyledLines.isEmpty, !isRaw, documentKind.isMarkdown, analysis.lines.length == storage.length else { return }
        let styles = analysis.styles
        let n = styles.count
        guard n > 0 else { return }
        var lo = max(0, min(first, n - 1))
        var seen = 0
        while lo > 0, seen < styleTuning.visibleBefore {
            lo -= 1
            if !styles[lo].isHidden, styles[lo].kind != .hidden { seen += 1 }
        }
        var hi = max(lo, min(last, n - 1))
        seen = 0
        while hi < n, seen < styleTuning.visibleAfter {
            if !styles[hi].isHidden, styles[hi].kind != .hidden { seen += 1 }
            hi += 1
        }
        let window = lo..<hi
        guard unstyledLines.intersects(integersIn: window) else { return }
        // Seulement les morceaux en attente, dans l'ordre.
        let waiting = unstyledLines.intersection(IndexSet(integersIn: window))
        for r in waiting.rangeView {
            styleInOrder(alignedLines(r))
        }
        if unstyledLines.isEmpty { stylingFinished() }
    }

    /// Met en forme ce qui attend autour du caractère `location`.
    public func styleText(around location: Int) {
        guard !unstyledLines.isEmpty, analysis.lines.length == storage.length else { return }
        let l = analysis.lines.line(containing: max(0, min(location, analysis.lines.length)))
        styleLines(l, through: l)
    }

    /// Met en forme ce qui attend entre les caractères `start` et `end` (et autour).
    func styleText(from start: Int, to end: Int) {
        guard !unstyledLines.isEmpty, analysis.lines.length == storage.length else { return }
        let length = analysis.lines.length
        let a = analysis.lines.line(containing: max(0, min(start, length)))
        let b = analysis.lines.line(containing: max(0, min(max(start, end - 1), length)))
        styleLines(a, through: b)
    }

    /// La partie visible : celle de la dernière mise en page (si elle existe) et celle du curseur.
    func styleVisibleLines() {
        if let lm = textView.textLayoutManager, let range = lm.textViewportLayoutController.viewportRange,
           let cs = lm.textContentManager {
            styleText(around: cs.offset(from: cs.documentRange.location, to: range.location))
        }
        styleText(around: textView.selectedRange().location)
    }

    /// Au début de chaque mise en page de la partie visible (TextKit demande alors ses limites, `bounds`) : ce qui va
    /// s'afficher est mis en forme d'abord (défilement rapide, saut de la barre de défilement).
    func styleViewport(bounds: CGRect) {
        guard !unstyledLines.isEmpty, bounds.height > 0, let lm = textView.textLayoutManager,
              let cs = lm.textContentManager else { return }
        // Avant la première mise en page ou après un grand saut, TextKit ne connaît aucun fragment à cet endroit :
        // il les place d'abord (sur le texte encore brut, le temps de savoir quelles lignes seront visibles).
        let topPoint = CGPoint(x: bounds.minX, y: max(0, bounds.minY))
        let bottomPoint = CGPoint(x: bounds.minX, y: max(0, bounds.maxY))
        if lm.textLayoutFragment(for: topPoint) == nil || lm.textLayoutFragment(for: bottomPoint) == nil {
            lm.ensureLayout(for: bounds)
        }
        guard let top = lm.textLayoutFragment(for: topPoint) else { return }
        let bottom = lm.textLayoutFragment(for: bottomPoint)
        let doc = cs.documentRange.location
        // Pas de fragment en bas : la vue dépasse la fin du texte (`styleLines` ajoute `visibleAfter` lignes visibles).
        styleText(from: cs.offset(from: doc, to: top.rangeInElement.location),
                  to: cs.offset(from: doc, to: (bottom ?? top).rangeInElement.endLocation))
    }

    /// Après la mise en page de la partie visible : si une ligne en attente y est quand même (estimation de TextKit
    /// trop loin), elle est mise en forme ; TextKit la remet en page aussitôt.
    func styleViewportAfterLayout(_ controller: NSTextViewportLayoutController) {
        guard !unstyledLines.isEmpty, let range = controller.viewportRange, let lm = textView.textLayoutManager,
              let cs = lm.textContentManager, analysis.lines.length == storage.length else { return }
        let start = cs.offset(from: cs.documentRange.location, to: range.location)
        let end = cs.offset(from: cs.documentRange.location, to: range.endLocation)
        let lines = analysis.lines.line(containing: start)..<(analysis.lines.line(containing: max(start, end - 1)) + 1)
        guard unstyledLines.intersects(integersIn: lines) else { return }
        lateViewportStylings += 1
        styleText(from: start, to: end)
    }

    /// Lance (une fois) la mise en forme en arrière-plan : un tour à chaque passage de la boucle d'événements.
    func scheduleBackgroundStyling() {
        guard !backgroundStylingScheduled, !unstyledLines.isEmpty else { return }
        backgroundStylingScheduled = true
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated { self?.styleBackgroundSlice() }
        }
    }

    /// Un tour : des morceaux dans l'ordre du texte, jusqu'à `styleSliceBudget`.
    func styleBackgroundSlice() {
        backgroundStylingScheduled = false
        guard !unstyledLines.isEmpty else { return }
        guard !isRaw, documentKind.isMarkdown, analysis.lines.length == storage.length else {
            unstyledLines = IndexSet()
            return
        }
        let deadline = Date().addingTimeInterval(styleTuning.sliceBudget)
        repeat {
            guard let first = unstyledLines.rangeView.first else { break }
            styleInOrder(alignedLines(first.lowerBound..<min(first.upperBound, first.lowerBound + styleTuning.chunkLines)))
        } while Date() < deadline
        if unstyledLines.isEmpty { stylingFinished() } else { scheduleBackgroundStyling() }
    }

    /// Met en forme tout ce qui attend, tout de suite (image du document, tests).
    public func finishStyling() {
        guard !unstyledLines.isEmpty else { return }
        guard !isRaw, documentKind.isMarkdown, analysis.lines.length == storage.length else {
            unstyledLines = IndexSet()
            return
        }
        while let first = unstyledLines.rangeView.first {
            styleInOrder(alignedLines(first))
        }
        stylingFinished()
    }

    private func stylingFinished() {
        // La page entière n'a été mise en page qu'avec du texte en attente : refaite une fois tout en forme.
        layOutWholePageIfImages()
    }
}

/// Les réglages de la mise en forme par morceaux (les tests les réduisent).
struct StyleTuning {
    /// Au-delà de ce nombre de lignes à remettre en forme d'un coup, la mise en forme devient paresseuse.
    var lazyThreshold = 2_000
    /// Taille d'un morceau (en lignes), avant de l'étendre jusqu'à la fin d'un tableau ou d'un bloc de code.
    var chunkLines = 256
    /// Le temps donné à chaque tour de mise en forme en arrière-plan : la frappe passe entre deux tours.
    var sliceBudget: TimeInterval = 0.008
    /// Autour de la partie visible : lignes visibles (non cachées) mises en forme avant et après le point demandé (un
    /// écran fait environ 60 lignes ; TextKit ajoute sa propre marge à la partie visible, `viewportBounds`).
    var visibleBefore = 60
    var visibleAfter = 120
}

/// Ce qui permet de mettre en forme un morceau sans parcourir toute l'analyse : où commencent les passages qui le
/// touchent, et où sont les tableaux.
struct StyleIndex {
    /// `spanEnds[i]` : la plus grande fin parmi `spans[0...i]` (les passages sont rangés par début).
    let spanEnds: [Int]
    /// Les passages sont bien rangés par début (sinon, tous sont parcourus : jamais un de moins).
    let spansSorted: Bool
    /// Les tableaux (première et dernière ligne + 1), rangés par première ligne.
    let tables: [Range<Int>]

    init(_ a: Analysis) {
        var ends: [Int] = []
        ends.reserveCapacity(a.spans.count)
        var m = Int.min
        var sorted = true
        var previous = Int.min
        for s in a.spans {
            m = max(m, s.range.upperBound)
            ends.append(m)
            if s.range.location < previous { sorted = false }
            previous = s.range.location
        }
        spanEnds = ends
        spansSorted = sorted
        tables = a.tables.map { $0.startLine..<($0.endLine + 1) }.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// Le premier indice de `0..<count` pour lequel `isAfter` est vrai (`isAfter` faux puis vrai).
    private static func first(_ count: Int, _ isAfter: (Int) -> Bool) -> Int {
        var lo = 0
        var hi = count
        while lo < hi {
            let mid = (lo + hi) / 2
            if isAfter(mid) { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }

    /// Les indices des passages et des passages cachés qui peuvent toucher `start..<end` (un peu plus, jamais moins).
    func slices(start: Int, end: Int, in a: Analysis) -> (spans: Range<Int>, hidden: Range<Int>) {
        let spans = a.spans
        var s0 = 0
        var s1 = spans.count
        if spansSorted, spanEnds.count == spans.count {
            s0 = Self.first(spans.count) { spanEnds[$0] > start }
            s1 = max(s0, Self.first(spans.count) { spans[$0].range.location >= end })
        }
        // Les passages cachés sont rangés et ne se chevauchent pas (`HiddenMap`).
        let hidden = a.hidden.segments
        let h0 = Self.first(hidden.count) { hidden[$0].range.upperBound > start }
        let h1 = max(h0, Self.first(hidden.count) { hidden[$0].range.location >= end })
        return (s0..<s1, h0..<h1)
    }

    /// Le tableau qui contient la ligne `l`.
    func table(containing l: Int) -> Range<Int>? {
        let i = Self.first(tables.count) { tables[$0].lowerBound > l }
        guard i > 0, tables[i - 1].contains(l) else { return nil }
        return tables[i - 1]
    }
}
