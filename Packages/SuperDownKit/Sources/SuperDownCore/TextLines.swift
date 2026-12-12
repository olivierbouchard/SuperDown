import Foundation

/// Les lignes d'un texte, en positions UTF-16 (celles de `NSString` et de la zone de texte).
///
/// Une ligne va de `starts[i]` à `contentEnds[i]` (sans sa fin de ligne) ; la suivante commence à
/// `nextStarts[i]`. Les fins de ligne reconnues sont `\n`, `\r\n` et `\r`, comme dans cmark. Un texte qui
/// finit par une fin de ligne a une dernière ligne vide (celle où se pose le curseur après).
public final class TextLines {
    public let string: NSString
    public private(set) var starts: [Int] = []
    public private(set) var contentEnds: [Int] = []
    public private(set) var nextStarts: [Int] = []
    private var cache: [Int: String] = [:]

    public init(_ string: NSString) {
        self.string = string
        let n = string.length
        var buffer = [unichar](repeating: 0, count: n)
        string.getCharacters(&buffer, range: NSRange(location: 0, length: n))
        var start = 0
        var i = 0
        while i < n {
            let c = buffer[i]
            if c == 10 || c == 13 {
                starts.append(start)
                contentEnds.append(i)
                if c == 13, i + 1 < n, buffer[i + 1] == 10 { i += 1 }
                i += 1
                nextStarts.append(i)
                start = i
            } else {
                i += 1
            }
        }
        starts.append(start)
        contentEnds.append(n)
        nextStarts.append(n)
    }

    public var count: Int { starts.count }
    public var length: Int { string.length }

    public func hasTerminator(_ line: Int) -> Bool { nextStarts[line] > contentEnds[line] }

    /// La ligne qui contient la position `p` (une position en fin de ligne appartient à cette ligne).
    public func line(containing p: Int) -> Int {
        var lo = 0
        var hi = starts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if starts[mid] <= p { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// Le texte de la ligne, sans sa fin de ligne.
    public func content(_ line: Int) -> String {
        if let s = cache[line] { return s }
        var s = string.substring(with: NSRange(location: starts[line], length: contentEnds[line] - starts[line]))
        s.makeContiguousUTF8()
        cache[line] = s
        return s
    }

    /// Convertit une position de cmark (ligne et colonne à partir de 1, colonne en octets UTF-8) en position
    /// UTF-16 dans le texte.
    public func offset(line l1: Int, column c1: Int) -> Int {
        let l = l1 - 1
        guard l >= 0 else { return 0 }
        guard l < count else { return length }
        let start = starts[l]
        let want = c1 - 1
        if want <= 0 { return start }
        let s = content(l)
        let utf8 = s.utf8
        if want >= utf8.count {
            // Au-delà du contenu : la fin de ligne (cmark compte parfois le caractère de fin de ligne).
            return min(contentEnds[l] + (want - utf8.count), nextStarts[l])
        }
        var index = utf8.index(utf8.startIndex, offsetBy: want)
        while index < utf8.endIndex, UTF8.isContinuation(utf8[index]) { index = utf8.index(after: index) }
        return start + s.utf16.distance(from: s.startIndex, to: index)
    }

    /// Le caractère UTF-16 à la position `i`.
    public func char(_ i: Int) -> unichar { string.character(at: i) }
}
