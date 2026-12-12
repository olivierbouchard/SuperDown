import Foundation

/// Le surligneur d'Obsidian, `==texte==` (Q152, 5/11), que cmark ne connaît pas : il est cherché après son analyse,
/// bloc par bloc, comme les adresses web (`Autolinks`). Idées reprises d'Obsidian et de la règle du barré `~~` de
/// GFM ; pas de code repris.
///
/// Règles :
/// - un symbole est une suite d'exactement deux `=` (`===` ne compte pas, comme `~~~` pour le barré de cmark-gfm) ;
///   un `=` protégé (`\=`) n'en fait pas partie ;
/// - il ouvre s'il est suivi d'un non-blanc, il ferme s'il est précédé d'un non-blanc (début et fin du bloc comptent
///   comme des blancs) : `a == b` reste du texte, `x==y==z` surligne `y` (comme Obsidian) ;
/// - un fermant va avec l'ouvrant le plus proche (ceux d'entre eux sont oubliés), dans le même bloc (paragraphe,
///   titre ou cellule de tableau), sur une ou plusieurs lignes ;
/// - jamais dans les passages `excluded` (code, équation, adresse, image, HTML, destination d'un lien) ; jamais à
///   cheval sur une autre mise en forme (`**a ==b** c==`) : les deux symboles sont dans les mêmes éléments.
public enum Highlights {
    /// Un surlignage : l'étendue de ses deux symboles et du texte entre eux.
    public struct Pair: Equatable, Sendable {
        public var whole: NSRange
        public var content: NSRange { NSRange(location: whole.location + 2, length: whole.length - 4) }
    }

    /// Les surlignages de `range`. `escaped(i)` : le caractère `i` est protégé par un `\` ; `elements` : les mises en
    /// forme du bloc (ni l'un ni l'autre symbole n'en sort seul).
    static func find(in s: NSString, range: NSRange, excluded: [NSRange], elements: [InlineElement],
                     escaped: (Int) -> Bool) -> [Pair] {
        guard range.length >= 5, s.range(of: "==", options: .literal, range: range).location != NSNotFound else { return [] }
        func isExcluded(_ i: Int) -> Bool { excluded.contains { NSLocationInRange(i, $0) } }
        func isEqual(_ i: Int) -> Bool { s.character(at: i) == 0x3D && !escaped(i) && !isExcluded(i) }
        func isBlank(_ i: Int) -> Bool {
            guard i >= range.location, i < range.upperBound else { return true }
            guard let u = Unicode.Scalar(s.character(at: i)) else { return false }
            return CharacterSet.whitespacesAndNewlines.contains(u)
        }
        /// Le même contexte : dans les mêmes éléments (contenu), pour les deux symboles.
        func sameContext(_ a: Int, _ b: Int) -> Bool {
            elements.allSatisfy { e in
                NSLocationInRange(a, e.content) == NSLocationInRange(b, e.content)
                    && NSLocationInRange(a, e.whole) == NSLocationInRange(b, e.whole)
            }
        }
        var openers: [Int] = []
        var out: [Pair] = []
        var i = range.location
        while i < range.upperBound {
            guard isEqual(i) else {
                i += 1
                continue
            }
            var j = i + 1
            while j < range.upperBound, isEqual(j) { j += 1 }
            defer { i = j }
            guard j - i == 2 else { continue }
            let canOpen = !isBlank(j)
            let canClose = !isBlank(i - 1)
            if canClose, let k = openers.lastIndex(where: { sameContext($0, i) }) {
                out.append(Pair(whole: NSRange(location: openers[k], length: j - openers[k])))
                openers.removeSubrange(k...)
            } else if canOpen {
                openers.append(i)
            }
        }
        return out
    }
}
