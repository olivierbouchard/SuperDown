import Foundation

/// Le texte qu'une copie met dans le presse-papiers : le markdown de la sélection, sans les lignes vides cachées
/// qui, collées ailleurs, feraient des sauts de ligne qu'on ne voyait pas dans la page (issue #23). Le fichier
/// n'est pas touché.
public enum CopiedText {
    /// Une ligne vide cachée est retirée de la copie dans deux cas : elle précède tout le texte copié, ou elle
    /// sépare deux éléments d'une liste. Les autres (entre deux paragraphes, avant ou après une liste) restent :
    /// le markdown en a besoin.
    public static func markdown(_ selection: NSRange, in a: Analysis) -> String {
        let lines = a.lines
        let original = a.string.substring(with: selection)
        func isBlank(_ l: Int) -> Bool { lines.content(l).allSatisfy { $0 == " " || $0 == "\t" } }
        func hasText(_ s: String) -> Bool { !s.allSatisfy(\.isWhitespace) }

        var result = ""
        var copied = selection.location
        var started = false
        for l in lines.line(containing: selection.location)...lines.line(containing: selection.upperBound) {
            guard a.styles[l].isHidden, isBlank(l) else { continue }
            let line = NSRange(location: lines.starts[l], length: lines.nextStarts[l] - lines.starts[l])
            let removed = NSIntersectionRange(line, selection)
            guard removed.length > 0 else { continue }
            let before = a.string.substring(with: NSRange(location: copied, length: removed.location - copied))
            let after = a.string.substring(with: NSRange(location: removed.upperBound,
                                                         length: selection.upperBound - removed.upperBound))
            let leading = !started && !hasText(before) && hasText(after)
            guard leading || separatesItems(l) else { continue }
            result += before
            started = started || hasText(before)
            copied = removed.upperBound
        }
        result += a.string.substring(with: NSRange(location: copied, length: selection.upperBound - copied))
        return result.isEmpty ? original : result

        func separatesItems(_ l: Int) -> Bool {
            var previous = l - 1
            while previous >= 0, isBlank(previous) { previous -= 1 }
            var next = l + 1
            while next < lines.count, isBlank(next) { next += 1 }
            return previous >= 0 && next < lines.count && a.styles[previous].indent > 0 && a.styles[next].marker != nil
        }
    }
}
