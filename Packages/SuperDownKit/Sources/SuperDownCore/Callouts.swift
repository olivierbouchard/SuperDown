import Foundation

/// Le type d'un encadré (callout) : les cinq types de GitHub (`> [!NOTE]` …). Les types d'Obsidian prennent la couleur
/// la plus proche (`init(name:)`) ; un type inconnu (`[!bidule]`) s'affiche comme une note.
public enum CalloutKind: String, CaseIterable, Hashable, Sendable {
    case note, tip, important, warning, caution

    /// Le type d'un nom écrit entre `[!` et `]`, casse indifférente : les cinq de GitHub, puis les types et alias
    /// d'Obsidian rapprochés des cinq couleurs (Q144). Les noms de GitHub l'emportent : `important` et `caution`, qui
    /// sont chez Obsidian des alias de `tip` et `warning`, gardent ici le violet et le rouge de GitHub. `nil` : inconnu.
    public init?(name: String) {
        let n = name.lowercased()
        if let k = CalloutKind(rawValue: n) {
            self = k
            return
        }
        switch n {
        case "abstract", "summary", "tldr", "info", "todo", "quote", "cite": self = .note
        case "hint", "success", "check", "done": self = .tip
        case "question", "help", "faq", "example": self = .important
        case "attention": self = .warning
        case "failure", "fail", "missing", "danger", "error", "bug": self = .caution
        default: return nil
        }
    }

    /// Le titre affiché quand l'encadré n'en a pas (clé de traduction).
    public var title: String {
        switch self {
        case .note: "Note"
        case .tip: "Tip"
        case .important: "Important"
        case .warning: "Warning"
        case .caution: "Caution"
        }
    }
}

/// Le repérage d'un encadré : `[!TYPE]` au tout début du premier paragraphe d'une citation, suivi d'un repli
/// d'Obsidian facultatif (`-` ou `+`), puis de la fin de la ligne ou d'un blanc et d'un titre.
public enum Callout {
    /// Le repli d'Obsidian écrit après le type : `-` replié à l'ouverture, `+` déplié.
    public enum Fold: Equatable, Sendable { case collapsed, expanded }

    public struct Marker: Equatable, Sendable {
        public var kind: CalloutKind
        /// Longueur (UTF-16) du marqueur et des blancs qui le suivent : la partie cachée après les `> `.
        public var length: Int
        /// Le titre écrit après le type, ou `nil`.
        public var title: String?
        /// Le nom du type tel qu'il est écrit (`NOTE`, `danger`…), et où il commence (UTF-16, dans le texte lu).
        public var name: String = ""
        public var nameOffset = 2
        public var fold: Fold?

        /// Le titre du type quand le fichier n'en écrit pas : `nil` pour les cinq types de GitHub (titre traduit,
        /// `CalloutKind.title`), sinon le nom écrit, initiale en capitale (`[!danger]` → « Danger »), comme Obsidian.
        public var typeTitle: String? {
            let n = name.lowercased()
            guard CalloutKind(rawValue: n) == nil, let first = n.first else { return nil }
            return first.uppercased() + n.dropFirst()
        }
    }

    /// Le marqueur au début de `text` (le contenu d'une ligne après ses marques de citation), ou `nil`.
    public static func marker(_ text: Substring) -> Marker? {
        let u = Array(text.utf16)
        guard u.count >= 4, u[0] == 0x5B, u[1] == 0x21 else { return nil } // [!
        var i = 2
        while i < u.count, isTypeChar(u[i]) { i += 1 }
        guard i > 2, i < u.count, u[i] == 0x5D else { return nil } // ]
        let name = String(utf16CodeUnits: Array(u[2..<i]), count: i - 2)
        i += 1
        var fold: Fold?
        if i < u.count, u[i] == 0x2D || u[i] == 0x2B { // - +
            fold = u[i] == 0x2D ? .collapsed : .expanded
            i += 1
        }
        guard i == u.count || u[i] == 0x20 || u[i] == 0x09 else { return nil }
        while i < u.count, u[i] == 0x20 || u[i] == 0x09 { i += 1 }
        let rest = String(utf16CodeUnits: Array(u[i...]), count: u.count - i).trimmingCharacters(in: .whitespaces)
        return Marker(kind: CalloutKind(name: name) ?? .note, length: i, title: rest.isEmpty ? nil : rest,
                      name: name, nameOffset: 2, fold: fold)
    }

    /// Le marqueur d'une ligne entière (avec ses `>` et ses blancs de tête), `nameOffset` compté depuis le début de la
    /// ligne. Seulement pour une ligne déjà reconnue comme titre d'encadré (`LineStyle.calloutFirst`).
    public static func marker(inLine line: String) -> Marker? {
        let u = line.utf16
        var i = u.startIndex
        var skipped = 0
        while i < u.endIndex, u[i] == 0x3E || u[i] == 0x20 || u[i] == 0x09 { // > espace tab
            i = u.index(after: i)
            skipped += 1
        }
        guard let start = i.samePosition(in: line), var m = marker(line[start...]) else { return nil }
        m.nameOffset += skipped
        return m
    }

    /// Lettres, chiffres, `-` et `_` (les types d'Obsidian comme `[!my-type]`).
    static func isTypeChar(_ c: UInt16) -> Bool {
        (0x41...0x5A).contains(c) || (0x61...0x7A).contains(c) || (0x30...0x39).contains(c) || c == 0x2D || c == 0x5F
    }

    /// Le titre écrit de l'encadré qui commence à la ligne `l`, ou `nil` (titre du type).
    public static func title(line l: Int, in a: Analysis) -> String? {
        guard a.styles[l].calloutFirst else { return nil }
        let content = a.lines.content(l)
        let u = content.utf16
        let skip = a.quotePrefixLength(l)
        guard let start = u.index(u.startIndex, offsetBy: skip, limitedBy: u.endIndex),
              let start = start.samePosition(in: content) else { return nil }
        return marker(content[start...])?.title
    }

    // MARK: Changer de type (menu de l'icône)

    /// Change le type de l'encadré dont le titre est à la ligne `l` : seul le mot du marqueur est réécrit (`[!NOTE]` →
    /// `[!WARNING]`), dans la casse d'origine quand elle est simple (tout en capitales, tout en minuscules, initiale
    /// seule), en capitales sinon ; le repli (`-`/`+`) et le titre écrit restent. `nil` : pas un titre d'encadré, ou
    /// déjà de ce type (un `[!danger]` est déjà rouge : il garde son nom). `caret` : le curseur, décalé s'il suit le mot.
    public static func retype(line l: Int, to kind: CalloutKind, caret: Int, in a: Analysis) -> Edit? {
        guard l < a.styles.count, a.styles[l].calloutFirst, let m = marker(inLine: String(a.lines.content(l))),
              (CalloutKind(name: m.name) ?? .note) != kind else { return nil }
        let word = cased(kind.rawValue, like: m.name)
        let range = NSRange(location: a.lines.starts[l] + m.nameOffset, length: (m.name as NSString).length)
        let delta = (word as NSString).length - range.length
        return Edit([Edit.Change(range, word)], caret: caret >= range.upperBound ? caret + delta : caret)
    }

    /// `word` (en minuscules) dans la casse de `original`.
    static func cased(_ word: String, like original: String) -> String {
        let letters = original.filter(\.isLetter)
        if !letters.isEmpty, letters.allSatisfy(\.isLowercase) { return word }
        if let f = letters.first, f.isUppercase, letters.dropFirst().allSatisfy(\.isLowercase), letters.count > 1 {
            return word.prefix(1).uppercased() + word.dropFirst()
        }
        return word.uppercased()
    }

    // MARK: Repli (`[!note]-`, `[!note]+`)

    /// Les encadrés repliables du texte (marqueur suivi de `-` ou `+`), dans l'ordre.
    public static func folds(in a: Analysis) -> [CalloutFold] {
        var out: [CalloutFold] = []
        let lines = a.lines
        var l = 0
        while l < a.styles.count {
            guard a.styles[l].calloutFirst else {
                l += 1
                continue
            }
            var end = l
            while end + 1 < a.styles.count, a.styles[end + 1].callout != nil, !a.styles[end + 1].calloutFirst { end += 1 }
            if let m = marker(inLine: String(lines.content(l))), let fold = m.fold {
                out.append(CalloutFold(line: l, endLine: end, startsCollapsed: fold == .collapsed, title: m.title ?? ""))
            }
            l = end + 1
        }
        return out
    }

    /// Les états (replié : `true`) des encadrés repliables `new`, repris de `old` : même nombre, ils restent ; sinon
    /// ceux d'avant et d'après la modification restent (même ligne et même titre au début, même titre à la fin), et un
    /// encadré nouveau arrive **déplié** (même avec `-` : on est en train de l'écrire). À l'ouverture du fichier, l'état
    /// vient du marqueur (`startsCollapsed`) : ce n'est pas cette fonction. Comme les blocs repliables.
    public static func carry(_ old: [CalloutFold], _ states: [Bool], to new: [CalloutFold]) -> [Bool] {
        guard states.count == old.count else { return new.map { _ in false } }
        if new.count == old.count { return states }
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix].line == new[prefix].line,
              old[prefix].title == new[prefix].title { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
              old[old.count - 1 - suffix].title == new[new.count - 1 - suffix].title { suffix += 1 }
        return (0..<new.count).map { i in
            if i < prefix { return states[i] }
            if i >= new.count - suffix { return states[old.count - (new.count - i)] }
            return false
        }
    }

    /// L'analyse avec les encadrés repliables `folds` repliés ou non (`collapsed`) : le titre porte l'état (chevron) et
    /// ferme la boîte ; le corps d'un encadré replié est caché comme celui d'un bloc repliable fermé. Le texte ne change
    /// jamais. Un encadré déjà replié (analyse reprise par l'analyse partielle) le reste ; le déplier demande une
    /// analyse complète : `nil`.
    public static func applyFolds(_ a: Analysis, folds: [CalloutFold], collapsed: [Bool]) -> Analysis? {
        guard !folds.isEmpty, folds.count == collapsed.count else { return a }
        let lines = a.lines
        var styles = a.styles
        var hidden = a.rawHidden
        var changed = false
        for (f, c) in zip(folds, collapsed) {
            let t = f.line
            guard t < styles.count, f.endLine < styles.count else { return nil }
            if styles[t].calloutFolded == true {
                if c { continue }
                return nil
            }
            guard c else {
                if styles[t].calloutFolded != false {
                    styles[t].calloutFolded = false
                    changed = true
                }
                continue
            }
            styles[t].calloutFolded = true
            changed = true
            guard f.endLine > t else { continue }
            styles[t].calloutLast = true
            let bodyStart = lines.starts[t + 1]
            let bodyEnd = lines.nextStarts[f.endLine]
            hidden.removeAll { $0.range.location >= bodyStart && $0.range.upperBound <= bodyEnd }
            for l in (t + 1)...f.endLine {
                styles[l].kind = .hidden
                styles[l].prefix = 0
                styles[l].suffix = 0
                styles[l].marker = nil
                styles[l].taskBox = nil
                styles[l].calloutLast = false
                // Comme `Builder.hideLine`.
                if lines.hasTerminator(l) {
                    hidden.append(HiddenRange(NSRange(location: lines.starts[l], length: lines.nextStarts[l] - lines.starts[l]), .right))
                } else if lines.contentEnds[l] > lines.contentEnds[l - 1] {
                    hidden.append(HiddenRange(NSRange(location: lines.contentEnds[l - 1],
                                                      length: lines.contentEnds[l] - lines.contentEnds[l - 1]), .left))
                }
            }
        }
        guard changed else { return a }
        var r = Analyzer.finish(Analyzer.Pieces(lines: lines, styles: styles, hidden: hidden, spans: a.spans,
                                                elements: a.elements, escapes: a.escapes, toggles: a.toggles,
                                                images: a.images, equations: a.equations, tables: a.tables,
                                                frontMatterEnd: a.yamlEnd))
        r.globalRisk = a.globalRisk
        r.region = a.region
        return r
    }
}

/// Un encadré repliable d'Obsidian : la ligne du titre, la dernière ligne, l'état écrit dans le fichier (`-` replié),
/// et le titre écrit (pour le retrouver après une modification, `Callout.carry`).
public struct CalloutFold: Hashable, Sendable {
    public var line: Int
    public var endLine: Int
    public var startsCollapsed: Bool
    public var title: String

    public init(line: Int, endLine: Int, startsCollapsed: Bool, title: String) {
        self.line = line
        self.endLine = endLine
        self.startsCollapsed = startsCollapsed
        self.title = title
    }
}

public extension EditRules {
    /// Entrée dans un encadré (hors liste) : la ligne suivante reste dans l'encadré (`> `). Sur la dernière ligne,
    /// vide, Entrée sort de l'encadré. `nil` hors encadré.
    internal static func calloutNewline(at p: Int, line l: Int, in a: Analysis) -> Edit? {
        let s = a.styles[l]
        guard s.callout != nil, s.quote == 1, s.indent == 0 else { return nil }
        switch s.kind {
        case .text, .heading, .empty: break
        default: return nil
        }
        let lines = a.lines
        let ending = lineEnding(in: a)
        let contentStart = lines.starts[l] + s.prefix
        let visibleEnd = lines.contentEnds[l] - s.suffix
        if !s.calloutFirst, s.calloutLast, visibleEnd == contentStart, s.quote > 0 {
            return toParagraph(line: l, in: a)
        }
        if !s.calloutFirst, p == contentStart, visibleEnd > contentStart {
            let above = "> " + ending
            return Edit([Edit.Change(NSRange(location: lines.starts[l], length: 0), above)],
                        caret: p + (above as NSString).length)
        }
        let (closers, openers) = splitMarks(at: p, in: a)
        let text = closers + ending + "> " + openers
        return Edit([Edit.Change(NSRange(location: p, length: 0), text)], caret: p + (text as NSString).length)
    }

    /// Un encadré vide (`> [!NOTE]` puis une ligne `> ` pour le corps), à la place de la ligne vide du curseur, ou
    /// après le bloc du curseur. Le curseur va dans le corps.
    static func insertCallout(at p: Int, in a: Analysis) -> Edit {
        let lines = a.lines
        let ending = lineEnding(in: a)
        let callout = "> [!NOTE]" + ending + "> "
        let l = lines.line(containing: p)
        let s = a.styles[l]
        let blank = lines.content(l).allSatisfy { $0 == " " || $0 == "\t" }
        let nextIsText = { (k: Int) in k + 1 < lines.count && !lines.content(k + 1).allSatisfy { $0 == " " || $0 == "\t" } }
        if s.kind == .empty || (blank && lines.count == 1) {
            let r = NSRange(location: lines.starts[l], length: lines.contentEnds[l] - lines.starts[l])
            let text = callout + (nextIsText(l) ? ending : "")
            return Edit([Edit.Change(r, text)], caret: r.location + (callout as NSString).length)
        }
        let last = s.isHidden ? l : a.blockLines(containing: l).upperBound
        let at = lines.contentEnds[last]
        let head = ending + ending + callout
        let text = head + (nextIsText(last) ? ending : "")
        return Edit([Edit.Change(NSRange(location: at, length: 0), text)], caret: at + (head as NSString).length)
    }
}
