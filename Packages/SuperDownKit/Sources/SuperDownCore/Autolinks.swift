import Foundation

/// Une adresse écrite telle quelle dans le texte (`https://…`, `www.…`, `nom@domaine.fr`), reconnue comme un lien.
public struct Autolink: Hashable, Sendable {
    /// L'adresse dans le texte (ponctuation finale exclue).
    public var range: NSRange
    /// Où mène le lien : l'adresse telle quelle, `https://` devant `www.`, `mailto:` devant un courriel.
    public var destination: String

    public init(range: NSRange, destination: String) {
        self.range = range
        self.destination = destination
    }
}

/// Les adresses web cliquables (Q152, 3/11), selon l'extension « autolink » de GFM (GitHub) : `http://`, `https://`,
/// `www.` et les courriels. Rien n'est écrit dans le fichier : l'analyse en fait des liens à l'affichage seulement.
///
/// Règles (spécification GFM, comportement de cmark-gfm ; idées reprises, pas son code) :
/// - `www.` en début de texte, après une espace ou après `*`, `_`, `~`, `(` ; `http://` et `https://` (sans
///   distinction de casse) pas collés à une lettre avant ;
/// - un domaine : lettres, chiffres, `-`, `_`, séparés par des `.` ; au moins un point pour `www.` ; pas de `_` dans
///   ses deux derniers segments ;
/// - la suite va jusqu'à une espace ou un `<` ; puis la ponctuation finale est retirée (`?!.,:*_~'"`), une `)` non
///   appariée aussi, et un `;` (avec l'entité qu'il finit, `&hl;`) ;
/// - un courriel : `[a-zA-Z0-9.+-_]+@` puis un domaine d'au moins un point, finissant par une lettre (un `.` final
///   est retiré) ; pas de `/` juste avant (c'est un morceau d'adresse web).
/// Écart voulu : une espace insécable (U+00A0, U+202F…) finit aussi l'adresse, car en français elle précède `:`, `!`
/// et `?` ; cmark-gfm la garderait dans le lien.
public enum Autolinks {
    /// Les adresses de `range`, hors des passages `excluded` (code, liens, images, HTML…) : une adresse ne commence
    /// pas dans l'un d'eux et s'arrête au premier qu'elle rencontre.
    public static func find(in string: NSString, range: NSRange, excluded: [NSRange] = []) -> [Autolink] {
        guard range.length >= 4 else { return [] }
        let excluded = excluded.filter { NSIntersectionRange($0, range).length > 0 }.sorted { $0.location < $1.location }
        var out: [Autolink] = []
        var i = range.location
        // Fin de la dernière adresse trouvée : un courriel ne remonte pas avant elle.
        var lastEnd = range.location
        while i < range.upperBound {
            if let ex = excluded.first(where: { NSLocationInRange(i, $0) }) {
                i = ex.upperBound
                lastEnd = max(lastEnd, i)
                continue
            }
            // Une adresse s'arrête à la fin du passage, ou au premier passage exclu qui suit.
            let end = excluded.first(where: { $0.location > i })?.location ?? range.upperBound
            let stop = min(end, range.upperBound)
            let c = string.character(at: i)
            var found: Autolink?
            if c == 0x68 || c == 0x48 {
                found = web(string, at: i, from: range.location, end: stop)
            } else if c == 0x77 {
                found = www(string, at: i, from: range.location, end: stop)
            } else if c == 0x40 {
                found = email(string, at: i, from: lastEnd, end: stop)
            }
            if let found {
                out.append(found)
                i = found.range.upperBound
                lastEnd = i
            } else {
                i += 1
            }
        }
        return out
    }

    public static func find(in s: String) -> [Autolink] {
        let ns = s as NSString
        return find(in: ns, range: NSRange(location: 0, length: ns.length))
    }

    /// Le texte (espaces et fins de ligne au bord ignorés) n'est qu'une adresse : où elle mène ; sinon `nil`.
    public static func single(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines) as NSString
        let found = find(in: t, range: NSRange(location: 0, length: t.length))
        guard found.count == 1, found[0].range == NSRange(location: 0, length: t.length) else { return nil }
        return found[0].destination
    }

    // MARK: Les trois formes

    /// `http://…` ou `https://…` à la position `i`.
    static func web(_ s: NSString, at i: Int, from start: Int, end: Int) -> Autolink? {
        if i > start, isASCIILetter(s.character(at: i - 1)) { return nil }
        let rest = NSRange(location: i, length: end - i)
        var domainStart: Int?
        for scheme in ["https://", "http://"] {
            if s.range(of: scheme, options: [.anchored, .caseInsensitive], range: rest).location != NSNotFound {
                domainStart = i + (scheme as NSString).length
                break
            }
        }
        guard let d = domainStart, let domainEnd = domain(s, from: d, end: end, needsDot: false) else { return nil }
        let linkEnd = trimmed(s, start: i, end: pathEnd(s, from: domainEnd, end: end))
        guard linkEnd > d else { return nil }
        let r = NSRange(location: i, length: linkEnd - i)
        return Autolink(range: r, destination: s.substring(with: r))
    }

    /// `www.…` à la position `i`.
    static func www(_ s: NSString, at i: Int, from start: Int, end: Int) -> Autolink? {
        if i > start {
            let p = s.character(at: i - 1)
            guard isSpace(p) || p == 0x2A || p == 0x5F || p == 0x7E || p == 0x28 else { return nil }
        }
        guard end - i > 4, s.range(of: "www.", options: .anchored, range: NSRange(location: i, length: end - i)).location != NSNotFound,
              let domainEnd = domain(s, from: i, end: end, needsDot: true) else { return nil }
        let linkEnd = trimmed(s, start: i, end: pathEnd(s, from: domainEnd, end: end))
        // Au moins un caractère après `www.`.
        guard linkEnd > i + 4 else { return nil }
        let r = NSRange(location: i, length: linkEnd - i)
        return Autolink(range: r, destination: "https://" + s.substring(with: r))
    }

    /// Un courriel autour du `@` à la position `at`, sans remonter avant `from`.
    static func email(_ s: NSString, at: Int, from: Int, end: Int) -> Autolink? {
        var b = at
        while b > from {
            let c = s.character(at: b - 1)
            if isASCIIAlnum(c) || c == 0x2E || c == 0x2B || c == 0x2D || c == 0x5F { b -= 1; continue }
            // Un `/` avant le `@` : un morceau d'adresse web, pas un courriel.
            if c == 0x2F { return nil }
            break
        }
        guard b < at else { return nil }
        var e = at + 1
        var dots = 0
        while e < end {
            let c = s.character(at: e)
            if isASCIIAlnum(c) || c == 0x2D || c == 0x5F {
                e += 1
            } else if c == 0x2E, e + 1 < end, isASCIIAlnum(s.character(at: e + 1)) {
                dots += 1
                e += 1
            } else {
                break
            }
        }
        // Un `.` final (fin de phrase) n'est pas pris ; le courriel finit par une lettre.
        guard dots > 0, e > at + 1 else { return nil }
        let last = s.character(at: e - 1)
        guard isASCIILetter(last) else { return nil }
        let linkEnd = trimmed(s, start: b, end: e)
        guard linkEnd > at + 1 else { return nil }
        let r = NSRange(location: b, length: linkEnd - b)
        return Autolink(range: r, destination: "mailto:" + s.substring(with: r))
    }

    // MARK: Morceaux

    /// La fin du domaine qui commence à `d`, ou `nil` s'il n'est pas valable.
    static func domain(_ s: NSString, from d: Int, end: Int, needsDot: Bool) -> Int? {
        var i = d
        var dots = 0
        var underscoresBefore = 0
        var underscores = 0
        while i < end {
            let c = s.character(at: i)
            if c == 0x5F {
                underscores += 1
            } else if c == 0x2E {
                underscoresBefore = underscores
                underscores = 0
                dots += 1
            } else if !(isHostChar(c) || c == 0x2D) {
                break
            }
            i += 1
        }
        guard i > d, underscoresBefore == 0, underscores == 0, !needsDot || dots > 0 else { return nil }
        return i
    }

    /// La suite de l'adresse : jusqu'à une espace ou un `<`.
    static func pathEnd(_ s: NSString, from p: Int, end: Int) -> Int {
        var i = p
        while i < end {
            let c = s.character(at: i)
            if isSpace(c) || c == 0x3C { break }
            i += 1
        }
        return i
    }

    /// Retire de la fin de `start..<end` la ponctuation finale, une `)` non appariée et un `;` d'entité.
    static func trimmed(_ s: NSString, start: Int, end: Int) -> Int {
        var e = end
        while e > start {
            let c = s.character(at: e - 1)
            if "?!.,:*_~'\"".utf16.contains(c) {
                e -= 1
            } else if c == 0x3B {
                // `&hl;` : toute l'entité part ; sinon le `;` seul.
                var k = e - 2
                while k >= start, isASCIILetter(s.character(at: k)) || isASCIIDigit(s.character(at: k)) { k -= 1 }
                if k >= start, k < e - 2, s.character(at: k) == 0x26 { e = k } else { e -= 1 }
            } else if c == 0x29 {
                var open = 0, close = 0
                for k in start..<e {
                    let ch = s.character(at: k)
                    if ch == 0x28 { open += 1 } else if ch == 0x29 { close += 1 }
                }
                guard close > open else { break }
                e -= 1
            } else {
                break
            }
        }
        return e
    }

    static func isASCIILetter(_ c: unichar) -> Bool { (c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A }
    static func isASCIIDigit(_ c: unichar) -> Bool { c >= 0x30 && c <= 0x39 }
    static func isASCIIAlnum(_ c: unichar) -> Bool { isASCIILetter(c) || isASCIIDigit(c) }

    /// Espace, tabulation, fin de ligne, et les espaces d'Unicode (insécables comprises).
    static func isSpace(_ c: unichar) -> Bool {
        if c < 0x80 { return c == 0x20 || (c >= 0x09 && c <= 0x0D) }
        guard let u = Unicode.Scalar(c) else { return false }
        return u.properties.isWhitespace || c == 0x200B
    }

    /// Un caractère de nom de domaine : ni espace ni ponctuation (lettres et chiffres de toutes les écritures).
    static func isHostChar(_ c: unichar) -> Bool {
        if c < 0x80 { return isASCIIAlnum(c) }
        // Moitié d'une paire de substitution (émoji, écritures rares) : gardée.
        guard let u = Unicode.Scalar(c) else { return true }
        if u.properties.isWhitespace { return false }
        switch u.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation,
             .finalPunctuation, .otherPunctuation, .spaceSeparator, .lineSeparator, .paragraphSeparator, .control, .format:
            return false
        default:
            return true
        }
    }
}

public extension Analysis {
    /// Le lien `span` est une adresse écrite telle quelle (aucun symbole autour, pas même `<…>`) : l'analyse ne lui
    /// donne pas d'élément (`InlineElement`), car rien n'est caché.
    func isBareAutolink(_ span: InlineSpan) -> Bool {
        guard case .link = span.style else { return false }
        return !elements.contains { $0.content == span.range }
    }
}

public extension EditRules {
    /// Coller une adresse sur une sélection en fait un lien `[sélection](adresse)` (Notion, Obsidian, Bear) ; sur le
    /// texte d'un lien, son adresse change. `nil` : collage ordinaire (pas une adresse, pas de sélection, plusieurs
    /// lignes, code, équation, en-tête YAML, adresse nue sélectionnée, sélection qui coupe une mise en forme).
    static func pasteLink(_ pasted: String, selection r: NSRange, in a: Analysis) -> Edit? {
        guard r.length > 0, r.upperBound <= a.string.length, a.lines.length == a.string.length,
              let url = Autolinks.single(pasted) else { return nil }
        let selected = a.string.substring(with: r)
        guard !selected.contains(where: { $0 == "\n" || $0 == "\r" }) else { return nil }
        let l = a.lines.line(containing: r.location)
        switch a.styles[l].kind {
        case .text, .heading:
            break
        case .table:
            // Une `|` dans la cellule ou dans l'adresse casserait la ligne du tableau.
            guard !selected.contains("|"), !url.contains("|") else { return nil }
        default:
            return nil
        }
        if let header = a.pageHeaderRange, NSIntersectionRange(header, r).length > 0 || NSLocationInRange(r.location, header) { return nil }
        // Code, équation, image, lien `[[…]]`, note : collage ordinaire. Une adresse nue sélectionnée : remplacée.
        for span in a.spans where NSIntersectionRange(span.range, r).length > 0 {
            switch span.style {
            case .code, .math, .image, .wikiLink, .footnote, .lineBreak: return nil
            case .link where a.isBareAutolink(span): return nil
            default: continue
            }
        }
        if a.equations.contains(where: { NSIntersectionRange($0.range, r).length > 0 }) { return nil }
        // Sur le texte d'un lien : son adresse change (comme ⌘K).
        if let link = a.elements.first(where: { e in
            NSLocationInRange(r.location, e.content) && r.upperBound <= e.content.upperBound
                && a.spans.contains { $0.range == e.content && { if case .link = $0.style { true } else { false } }($0) }
        }) {
            return setLink(url, selection: NSRange(location: link.content.location, length: 0), in: a)
        }
        // Une mise en forme coupée par la sélection (un bout de `**gras**`) : le lien la casserait.
        for e in a.elements where NSIntersectionRange(e.whole, r).length > 0 {
            let inside = e.whole.location >= r.location && e.whole.upperBound <= r.upperBound
            let around = e.content.location <= r.location && r.upperBound <= e.content.upperBound
            guard inside || around else { return nil }
        }
        return linkEdit(url, around: r)
    }

    /// `[texte](adresse)` autour de `r` ; une adresse aux parenthèses non appariées va entre `<…>`.
    internal static func linkEdit(_ url: String, around r: NSRange) -> Edit {
        Edit([Edit.Change(NSRange(location: r.location, length: 0), "["),
              Edit.Change(NSRange(location: r.upperBound, length: 0), "](\(linkDestination(url)))")],
             caret: r.location + 1, selectionLength: r.length)
    }

    internal static func linkDestination(_ url: String) -> String {
        var depth = 0
        for c in url {
            if c == "(" { depth += 1 } else if c == ")" { depth -= 1 }
            if depth < 0 { break }
        }
        return depth == 0 ? url : "<\(url)>"
    }
}
