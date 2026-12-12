import Foundation

/// Les passages cachés d'un texte, et les règles du curseur qui en découlent.
///
/// Un « paquet » est une suite de passages cachés qui se touchent. Toutes les positions d'un paquet (ses
/// deux bords compris) sont au même endroit à l'écran : le curseur n'en garde qu'une, la position
/// « représentante », choisie selon l'accroche (`Attach`). Les flèches avancent d'un caractère visible.
public struct HiddenMap {
    public let segments: [HiddenRange]
    public let length: Int
    private let string: NSString
    /// Fin de la dernière ligne visible, quand la dernière ligne du texte est cachée : un paquet qui touche la
    /// fin du texte se représente par cette position.
    public let lastVisibleEnd: Int?
    /// `hiddenBefore[k]` : nombre de caractères cachés dans les segments avant le k-ième.
    private let hiddenBefore: [Int]

    public init(_ ranges: [HiddenRange], string: NSString, lastVisibleEnd: Int?) {
        self.string = string
        self.length = string.length
        self.lastVisibleEnd = lastVisibleEnd
        let sorted = ranges.filter { $0.range.length > 0 }.sorted { $0.range.location < $1.range.location }
        var merged: [HiddenRange] = []
        for r in sorted {
            if var last = merged.last, r.range.location < last.range.upperBound {
                let end = max(last.range.upperBound, r.range.upperBound)
                last.range = NSRange(location: last.range.location, length: end - last.range.location)
                if r.attach == .right { last.attach = .right }
                merged[merged.count - 1] = last
            } else {
                merged.append(r)
            }
        }
        segments = merged
        var counts: [Int] = []
        counts.reserveCapacity(merged.count + 1)
        var total = 0
        for s in merged {
            counts.append(total)
            total += s.range.length
        }
        counts.append(total)
        hiddenBefore = counts
    }

    public static func empty(_ string: NSString) -> HiddenMap {
        HiddenMap([], string: string, lastVisibleEnd: nil)
    }

    /// Indice du premier segment qui finit à `p` ou après.
    private func firstSegment(endingAtOrAfter p: Int) -> Int {
        var lo = 0
        var hi = segments.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if segments[mid].range.upperBound < p { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// Le segment qui contient le caractère `i`.
    private func segment(containing i: Int) -> Int? {
        let k = firstSegment(endingAtOrAfter: i + 1)
        guard k < segments.count, segments[k].range.location <= i else { return nil }
        return k
    }

    public func isHidden(_ i: Int) -> Bool { segment(containing: i) != nil }

    /// Le paquet de passages cachés qui touche la position `p` (bords compris), et sa position représentante.
    public func run(at p: Int) -> (start: Int, end: Int, representative: Int)? {
        let k = firstSegment(endingAtOrAfter: p)
        guard k < segments.count, segments[k].range.location <= p else { return nil }
        var i = k
        while i > 0, segments[i - 1].range.upperBound == segments[i].range.location { i -= 1 }
        var j = k
        while j + 1 < segments.count, segments[j].range.upperBound == segments[j + 1].range.location { j += 1 }
        let start = segments[i].range.location
        let end = segments[j].range.upperBound
        var representative = start
        for s in segments[i...j] where s.attach == .right { representative = s.range.upperBound }
        if end == length, let last = lastVisibleEnd { representative = min(max(last, start), end) }
        return (start, end, representative)
    }

    /// La position où le curseur se pose réellement quand on le met en `p`.
    public func normalize(_ p: Int) -> Int {
        let p = min(max(p, 0), length)
        return run(at: p)?.representative ?? p
    }

    /// Nombre de caractères visibles avant la position `p`.
    public func visibleIndex(_ p: Int) -> Int {
        let k = firstSegment(endingAtOrAfter: p)
        var hidden = hiddenBefore[k]
        if k < segments.count, segments[k].range.location < p {
            hidden += p - segments[k].range.location
        }
        return p - hidden
    }

    /// Le curseur avance d'un caractère visible.
    public func position(after p: Int) -> Int {
        var q = p
        while q < length, let k = segment(containing: q) { q = segments[k].range.upperBound }
        guard q < length else { return normalize(length) }
        return normalize(string.rangeOfComposedCharacterSequence(at: q).upperBound)
    }

    /// Le curseur recule d'un caractère visible.
    public func position(before p: Int) -> Int {
        var q = p - 1
        while q >= 0, let k = segment(containing: q) { q = segments[k].range.location - 1 }
        guard q >= 0 else { return normalize(0) }
        return normalize(string.rangeOfComposedCharacterSequence(at: q).location)
    }

    /// Le caractère visible avant `p` (son étendue), ou rien au début du texte.
    public func visibleCharacter(before p: Int) -> NSRange? {
        var q = p - 1
        while q >= 0, let k = segment(containing: q) { q = segments[k].range.location - 1 }
        guard q >= 0 else { return nil }
        return string.rangeOfComposedCharacterSequence(at: q)
    }

    /// Le caractère visible à partir de `p`, ou rien à la fin du texte.
    public func visibleCharacter(atOrAfter p: Int) -> NSRange? {
        var q = p
        while q < length, let k = segment(containing: q) { q = segments[k].range.upperBound }
        guard q < length else { return nil }
        return string.rangeOfComposedCharacterSequence(at: q)
    }

    /// Une sélection ne commence ni ne finit au milieu d'un paquet caché ; un curseur seul est normalisé.
    public func snap(_ r: NSRange) -> NSRange {
        if r.length == 0 { return NSRange(location: normalize(r.location), length: 0) }
        var s = r.location
        var e = r.upperBound
        if let run = run(at: s), run.start < s, s < run.end { s = run.start }
        if let run = run(at: e), run.start < e, e < run.end { e = run.end }
        return NSRange(location: s, length: e - s)
    }
}
