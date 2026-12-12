import Foundation

/// Les notes de bas de page de GitHub (audit MD-7, Q109) : un appel `[^1]` ou `[^nom]` dans le texte, une
/// définition `[^1]: texte` en tête de ligne, au premier niveau (hors citation et hors liste), dont les lignes
/// suivantes du même paragraphe (indentées ou non) sont la suite.
///
/// Comme sur GitHub, les notes sont numérotées 1, 2, 3 dans l'ordre de leur premier appel, quel que soit le
/// libellé (comparé sans tenir compte de la casse) ; un appel sans définition et une définition sans appel restent
/// du texte normal ; rien n'est reconnu dans le code. Les définitions restent où elles sont dans le fichier.
/// L'analyse ne change jamais le texte.
public enum Footnotes {
    /// Un appel : `[^`, un libellé sans blanc ni `]`, `]` (comme GitHub).
    static let referencePattern = try! NSRegularExpression(pattern: #"\[\^([^\]\s]+)\]"#)
    /// Une définition : jusqu'à 3 espaces, `[^libellé]:`, puis les blancs qui suivent (cachés avec elle).
    static let definitionPattern = try! NSRegularExpression(pattern: #"^ {0,3}\[\^([^\]\s]+)\]:[ \t]*"#)

    static func key(_ label: String) -> String { label.lowercased() }

    /// Les libellés des lignes qui ressemblent à une définition, avant l'analyse (dans le code compris : cmark ne
    /// doit pas lire ces lignes, ni leurs appels, comme des liens par référence).
    static func candidateLabels(_ lines: TextLines) -> Set<String> {
        let s = lines.string
        guard s.range(of: "[^").location != NSNotFound else { return [] }
        var out = Set<String>()
        for l in 0..<lines.count {
            let r = NSRange(location: lines.starts[l], length: min(lines.contentEnds[l] - lines.starts[l], 5))
            guard s.range(of: "[^", range: r).location != NSNotFound else { continue }
            let content = lines.content(l)
            if let m = definitionPattern.firstMatch(in: content, range: NSRange(location: 0, length: (content as NSString).length)) {
                out.insert(key((content as NSString).substring(with: m.range(at: 1))))
            }
        }
        return out
    }

    /// La ligne `line` telle que cmark doit la lire : les `[` et `]` des appels et des définitions de `labels`
    /// remplacés par `a` (même longueur en UTF-8 et en UTF-16), sauf un appel échappé (`\[^1]`) ou suivi de `(`
    /// (un lien `[^1](adresse)`).
    static func neutralize(_ line: String, labels: Set<String>) -> String {
        guard !labels.isEmpty, line.contains("[^") else { return line }
        let ns = line as NSString
        var chars = [unichar](repeating: 0, count: ns.length)
        ns.getCharacters(&chars, range: NSRange(location: 0, length: ns.length))
        var changed = false
        for m in referencePattern.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            let r = m.range
            guard labels.contains(key(ns.substring(with: m.range(at: 1)))), !isEscaped(r.location, chars),
                  r.upperBound >= chars.count || chars[r.upperBound] != 0x28 else { continue }
            chars[r.location] = 0x61
            chars[r.upperBound - 1] = 0x61
            changed = true
        }
        return changed ? String(utf16CodeUnits: chars, count: chars.count) : line
    }

    /// Un nombre impair de `\` juste avant `i`.
    static func isEscaped(_ i: Int, _ chars: [unichar]) -> Bool {
        var n = 0
        var j = i - 1
        while j >= 0, chars[j] == 0x5C {
            n += 1
            j -= 1
        }
        return n % 2 == 1
    }

    /// Une définition reconnue : sa première ligne, la dernière, la longueur de `[^libellé]: `.
    struct Definition {
        let first: Int
        var last: Int
        let marker: Int
    }

    /// Repère les notes une fois les blocs analysés (avant les débuts de ligne, que `prefix` cache) : numéros des
    /// lignes de définition et longueur de leur début caché, appels cachés sauf leur `]`, qui porte le numéro.
    /// `excluded` : le code, les liens, les images, les équations (aucun appel n'y est reconnu).
    static func resolve(lines: TextLines, styles: inout [LineStyle], spans: inout [InlineSpan], elements: inout [InlineElement],
                        hidden: inout [HiddenRange], excluded: [NSRange]) {
        let s = lines.string
        guard s.range(of: "[^").location != NSNotFound else { return }

        func atTopLevel(_ st: LineStyle) -> Bool {
            st.kind == .text && st.quote == 0 && st.indent == 0 && st.marker == nil && st.callout == nil
        }
        func blank(_ l: Int) -> Bool { lines.content(l).allSatisfy { $0 == " " || $0 == "\t" } }
        func definitionMatch(_ l: Int) -> NSTextCheckingResult? {
            guard atTopLevel(styles[l]) else { return nil }
            let r = NSRange(location: lines.starts[l], length: min(lines.contentEnds[l] - lines.starts[l], 5))
            guard s.range(of: "[^", range: r).location != NSNotFound else { return nil }
            let content = lines.content(l)
            return definitionPattern.firstMatch(in: content, range: NSRange(location: 0, length: (content as NSString).length))
        }

        // Les définitions (la première d'un libellé l'emporte), avec leur suite.
        var definitions: [String: Definition] = [:]
        /// Toutes les lignes qui commencent une définition (gagnante ou non) : leur `[^libellé]:` n'est pas un appel.
        var markers: [Int: Int] = [:]
        var l = 0
        while l < lines.count {
            guard let m = definitionMatch(l) else {
                l += 1
                continue
            }
            let label = key((lines.content(l) as NSString).substring(with: m.range(at: 1)))
            var d = Definition(first: l, last: l, marker: m.range.length)
            markers[l] = m.range.length
            while d.last + 1 < lines.count, atTopLevel(styles[d.last + 1]), !blank(d.last + 1), definitionMatch(d.last + 1) == nil {
                d.last += 1
            }
            if definitions[label] == nil { definitions[label] = d }
            l = d.last + 1
        }
        guard !definitions.isEmpty else { return }

        // Les appels, dans l'ordre du texte, hors du code, des liens, des images et des équations.
        let callable: Set<LineStyle.Kind> = [.text, .table]
        var references: [(whole: NSRange, label: String)] = []
        var excludedNear: [NSRange] = []
        var candidateLines = Set<Int>()
        for l in 0..<lines.count {
            let st = styles[l]
            guard callable.contains(st.kind) || { if case .heading = st.kind { true } else { false } }() else { continue }
            let r = NSRange(location: lines.starts[l], length: lines.contentEnds[l] - lines.starts[l])
            if s.range(of: "[^", range: r).location != NSNotFound { candidateLines.insert(l) }
        }
        guard !candidateLines.isEmpty else { return }
        for r in excluded + hidden.map(\.range) where r.length > 0 {
            let l0 = lines.line(containing: r.location)
            let l1 = lines.line(containing: r.upperBound - 1)
            if (l0...l1).contains(where: candidateLines.contains) { excludedNear.append(r) }
        }
        var chars = [unichar](repeating: 0, count: s.length)
        s.getCharacters(&chars, range: NSRange(location: 0, length: s.length))
        for l in candidateLines.sorted() {
            let start = lines.starts[l] + (markers[l] ?? 0)
            let r = NSRange(location: start, length: lines.contentEnds[l] - start)
            for m in referencePattern.matches(in: s as String, range: r) {
                let label = key(s.substring(with: m.range(at: 1)))
                guard definitions[label] != nil, !isEscaped(m.range.location, chars),
                      !excludedNear.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) else { continue }
                references.append((m.range, label))
            }
        }
        guard !references.isEmpty else { return }

        // Les numéros, dans l'ordre des premiers appels ; une définition sans appel reste du texte.
        var numbers: [String: Int] = [:]
        for ref in references where numbers[ref.label] == nil { numbers[ref.label] = numbers.count + 1 }
        var notes: [String: String] = [:]
        for (label, d) in definitions {
            guard let n = numbers[label] else { continue }
            var parts: [String] = []
            for k in d.first...d.last {
                styles[k].footnote = n
                if k == d.first {
                    styles[k].footnoteFirst = true
                    styles[k].prefix = d.marker
                    parts.append((lines.content(k) as NSString).substring(from: d.marker))
                } else {
                    let content = lines.content(k)
                    let indent = content.utf16.prefix { $0 == 0x20 || $0 == 0x09 }.count
                    styles[k].prefix = indent
                    parts.append((content as NSString).substring(from: indent))
                }
            }
            notes[label] = parts.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        }
        for ref in references {
            guard let n = numbers[ref.label] else { continue }
            let content = NSRange(location: ref.whole.upperBound - 1, length: 1)
            hidden.append(HiddenRange(NSRange(location: ref.whole.location, length: ref.whole.length - 1), .left))
            spans.append(InlineSpan(range: content, style: .footnote(number: n, note: notes[ref.label] ?? "")))
            elements.append(InlineElement(whole: ref.whole, content: content))
        }
    }

    // MARK: Aller et retour

    /// La première ligne de la définition de la note `number`.
    public static func definitionLine(number: Int, in a: Analysis) -> Int? {
        a.styles.firstIndex { $0.footnoteFirst && $0.footnote == number }
    }

    /// Le premier appel de la note `number`, en entier (`[^libellé]`).
    public static func firstReference(number: Int, in a: Analysis) -> NSRange? {
        guard let span = a.spans.first(where: { if case .footnote(number, _) = $0.style { true } else { false } }) else { return nil }
        return a.elements.first { $0.content == span.range }?.whole
    }

    // MARK: Menu « / »

    /// « Footnote » : `[^n]` au curseur (`n` : le plus grand numéro déjà pris, plus un) et `[^n]: ` à la fin du texte,
    /// juste après les définitions s'il y en a déjà en fin de texte, sinon après une ligne vide ; le curseur va dans
    /// la définition.
    public static func insertion(at p: Int, in a: Analysis) -> Edit {
        let lines = a.lines
        let s = lines.string
        var highest = 0
        for m in referencePattern.matches(in: s as String, range: NSRange(location: 0, length: s.length)) {
            if let n = Int(s.substring(with: m.range(at: 1))) { highest = max(highest, n) }
        }
        let label = "[^\(highest + 1)]"
        let ending = EditRules.lineEnding(in: a)
        let last = (0..<lines.count).last { !lines.content($0).allSatisfy { $0 == " " || $0 == "\t" } }
        let end = last.map { lines.contentEnds[$0] } ?? 0
        let definition: String
        if let last {
            let afterNotes = a.styles[last].footnote != nil || definitionPattern.firstMatch(in: lines.content(last),
                range: NSRange(location: 0, length: (lines.content(last) as NSString).length)) != nil
            definition = (afterNotes ? ending : ending + ending) + label + ": "
        } else {
            definition = ending + ending + label + ": "
        }
        let reference = NSRange(location: min(p, end), length: 0)
        let caret = end + (label as NSString).length + (definition as NSString).length
        if reference.location == end {
            return Edit([Edit.Change(reference, label + definition)], caret: caret)
        }
        return Edit([Edit.Change(reference, label), Edit.Change(NSRange(location: end, length: 0), definition)], caret: caret)
    }
}
