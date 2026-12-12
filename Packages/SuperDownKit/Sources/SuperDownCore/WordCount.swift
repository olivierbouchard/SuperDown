import Foundation

/// Le nombre de mots et de caractères d'un texte (Q152).
///
/// - Un **mot** est une suite de caractères sans espace qui contient au moins une lettre ou un chiffre, comme dans Word,
///   Pages ou Google Docs : `l'été`, `porte-monnaie`, `9:30`, `1,234.56` comptent pour un. Les tirets cadratin (—) et
///   demi-cadratin (–) séparent, comme les espaces (insécables compris). La ponctuation seule (`«`, `!`, `%`) et les
///   émojis seuls ne sont pas des mots. Chaque idéogramme chinois ou japonais et chaque kana compte pour un mot (le
///   japonais et le chinois ne mettent pas d'espaces ; c'est la règle de Word).
/// - Les **caractères** sont ceux qu'on voit : un émoji composé (famille, drapeau, teinte) ou une lettre et son accent
///   combiné comptent pour un ; les espaces comptent, les fins de ligne non.
///
/// Le compte se fait en une passe sur le texte UTF-16, sans en faire de copie (`MesureNombreDeMotsTests`).
public struct WordCount: Equatable, Sendable {
    public var words: Int
    public var characters: Int

    public init(words: Int, characters: Int) {
        self.words = words
        self.characters = characters
    }

    public static let zero = WordCount(words: 0, characters: 0)

    /// Le compte d'un texte tel quel (fichier de code, `.txt`).
    public static func count(_ text: String) -> WordCount {
        let s = text as NSString
        return count(s, in: NSRange(location: 0, length: s.length))
    }

    /// Le compte d'un passage d'un texte tel quel.
    public static func count(_ text: NSString, in range: NSRange) -> WordCount {
        scan(text, NSIntersectionRange(range, NSRange(location: 0, length: text.length)), hidden: [], from: 0)
    }

    /// Le compte du texte visible d'une page markdown en mode Notion (de tout le texte, ou du passage `range`) : sans
    /// les symboles cachés, sans l'en-tête YAML (caché par l'analyse, comme les symboles), sans les adresses des liens.
    public static func visible(_ analysis: Analysis, in range: NSRange? = nil) -> WordCount {
        let s = analysis.string
        let r = range.map { NSIntersectionRange($0, NSRange(location: 0, length: s.length)) } ?? NSRange(location: 0, length: s.length)
        let segs = analysis.hidden.segments
        // Le premier passage caché qui finit après le début de `r` (une sélection dans un gros texte ne parcourt que
        // ses propres passages).
        var lo = 0
        var hi = segs.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if segs[mid].range.upperBound <= r.location { lo = mid + 1 } else { hi = mid }
        }
        return scan(s, r, hidden: segs, from: lo)
    }

    /// Lit le passage `r` par blocs de 4 096 unités UTF-16 (jamais de copie de tout le texte) et compte ce qui n'est
    /// pas caché. Un passage caché qui contient une fin de ligne, une tabulation ou une barre `|` (entre deux cellules
    /// d'un tableau) sépare deux mots ; les autres (`**`, `](adresse)`) non : `**gras**suite` reste un seul mot, comme
    /// à l'écran.
    private static func scan(_ s: NSString, _ r: NSRange, hidden segs: [HiddenRange], from first: Int) -> WordCount {
        guard r.length > 0 else { return .zero }
        let capacity = 4096
        let b = UnsafeMutablePointer<unichar>.allocate(capacity: capacity)
        defer { b.deallocate() }
        var counter = Counter()
        var k = first
        var q = r.location
        while q < r.upperBound {
            let n = min(capacity, r.upperBound - q)
            s.getCharacters(b, range: NSRange(location: q, length: n))
            var i = 0
            while i < n {
                let pos = q + i
                while k < segs.count, segs[k].range.upperBound <= pos { k += 1 }
                if k < segs.count, segs[k].range.location <= pos {
                    // Dans un passage caché : jusqu'à sa fin (ou celle du bloc).
                    let stop = min(segs[k].range.upperBound - q, n)
                    while i < stop {
                        switch b[i] {
                        case 0x0A, 0x0D, 0x09, 0x7C: counter.separate()
                        default: break
                        }
                        i += 1
                    }
                } else {
                    // Visible : jusqu'au prochain passage caché (ou la fin du bloc).
                    let stop = k < segs.count ? min(segs[k].range.location - q, n) : n
                    while i < stop {
                        counter.feed(unit: b[i])
                        i += 1
                    }
                }
            }
            q += n
        }
        return counter.result
    }
}

/// Le compteur, nourri scalaire Unicode après scalaire Unicode.
struct Counter {
    private(set) var words = 0
    private(set) var characters = 0
    private var tokenHasWord = false
    /// Le scalaire d'avant était un liant invisible (ZWJ) : celui-ci fait partie du même caractère (émoji composé).
    private var afterJoiner = false
    /// Nombre de drapeaux régionaux à la suite : un drapeau en prend deux.
    private var regionalRun = 0

    var result: WordCount {
        var end = self
        end.flushLead()
        return WordCount(words: end.words + (end.tokenHasWord ? 1 : 0), characters: end.characters)
    }

    /// Un passage caché qui sépare deux mots.
    mutating func separate() {
        flushLead()
        endToken()
        afterJoiner = false
        regionalRun = 0
    }

    private mutating func endToken() {
        if tokenHasWord { words += 1 }
        tokenHasWord = false
    }

    /// Une moitié de paire de substitution (un émoji, un idéogramme rare) en attente de sa seconde moitié.
    private var pendingLead: unichar?

    /// Une moitié de paire seule (texte abîmé) : un caractère de remplacement.
    private mutating func flushLead() {
        guard pendingLead != nil else { return }
        pendingLead = nil
        feed("\u{FFFD}")
    }

    /// Une unité UTF-16 du texte.
    mutating func feed(unit c: unichar) {
        if let lead = pendingLead {
            pendingLead = nil
            if UTF16.isTrailSurrogate(c) {
                feed(Unicode.Scalar(0x10000 + ((UInt32(lead) - 0xD800) << 10) + (UInt32(c) - 0xDC00)) ?? "\u{FFFD}")
                return
            }
            feed("\u{FFFD}")
        }
        if UTF16.isLeadSurrogate(c) {
            pendingLead = c
        } else {
            feed(Unicode.Scalar(c) ?? "\u{FFFD}")
        }
    }

    mutating func feed(_ u: Unicode.Scalar) {
        let v = u.value
        // Le plus courant d'abord, sans consulter les tables Unicode.
        if v < 0x80 {
            afterJoiner = false
            regionalRun = 0
            switch v {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A:
                characters += 1
                tokenHasWord = true
            case 0x0A...0x0D:
                endToken()
            case 0x09, 0x20:
                characters += 1
                endToken()
            default:
                characters += 1
            }
            return
        }
        countCharacter(u)
        let p = u.properties
        if v == 0x2014 || v == 0x2013 || v == 0x85 || v == 0x2028 || v == 0x2029 || p.isWhitespace {
            endToken()
            return
        }
        let kana = (0x3040...0x30FF).contains(v) || (0x31F0...0x31FF).contains(v) || (0xFF66...0xFF9F).contains(v)
        if (kana || p.isIdeographic) && v != 0x30FC && v != 0x30FB && v != 0x30A0 {
            endToken()
            words += 1
            return
        }
        switch p.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            tokenHasWord = true
        default:
            break
        }
    }

    /// Un scalaire hors ASCII : un caractère de plus, sauf s'il prolonge le précédent (accent combiné, sélecteur de
    /// variante, liant ZWJ et ce qui le suit, teinte de peau, étiquette, second drapeau régional) ou s'il finit la ligne.
    /// Une approximation des règles d'Unicode (UAX #29) qui suffit pour le texte courant, bien plus rapide qu'elles.
    private mutating func countCharacter(_ u: Unicode.Scalar) {
        let v = u.value
        if v == 0x85 || v == 0x2028 || v == 0x2029 {
            afterJoiner = false
            regionalRun = 0
            return
        }
        if afterJoiner {
            afterJoiner = v == 0x200D
            return
        }
        if v == 0x200D {
            afterJoiner = true
            return
        }
        if (0x1F1E6...0x1F1FF).contains(v) {
            regionalRun += 1
            if regionalRun % 2 == 1 { characters += 1 }
            return
        }
        regionalRun = 0
        if v == 0x200C || (0xFE00...0xFE0F).contains(v) || (0x1F3FB...0x1F3FF).contains(v) || (0xE0020...0xE007F).contains(v)
            || (0xE0100...0xE01EF).contains(v) {
            return
        }
        switch u.properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .spacingMark: return
        default: characters += 1
        }
    }
}
