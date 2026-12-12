import Foundation

/// Les types de bloc du jalon 1 (menu « / », ⌘⌥0 à ⌘⌥8, « Transformer en »).
public enum BlockType: String, CaseIterable, Sendable {
    case text, heading1, heading2, heading3, heading4, heading5, heading6
    case bulleted, numbered, todo, toggle, quote, code, divider

    /// L'ordre des raccourcis ⌘⌥0 à ⌘⌥8 (Notion : texte, titres 1 à 3, tâche, puces, numérotée, repliable, code).
    public static let menuOrder: [BlockType] = [.text, .heading1, .heading2, .heading3, .todo, .bulleted, .numbered, .toggle, .code]

    var headingLevel: Int? {
        switch self {
        case .heading1: 1
        case .heading2: 2
        case .heading3: 3
        case .heading4: 4
        case .heading5: 5
        case .heading6: 6
        default: nil
        }
    }
}

/// Les symboles d'une mise en forme dans le texte, tels que l'app les écrit.
public extension InlineStyle {
    var marks: (open: String, close: String)? {
        switch self {
        case .strong: ("**", "**")
        case .emphasis: ("*", "*")
        case .strike: ("~~", "~~")
        case .code: ("`", "`")
        case .underline: ("<u>", "</u>")
        case .highlight: ("==", "==")
        case .link, .wikiLink, .image, .math, .lineBreak, .footnote: nil
        }
    }
}

extension Analysis {
    /// Longueur des marques de citation (`> `) au début de la ligne.
    func quotePrefixLength(_ l: Int) -> Int { quotePrefixLength(l, depth: styles[l].quote) }

    /// Longueur des `depth` premières marques de citation au début de la ligne.
    func quotePrefixLength(_ l: Int, depth: Int) -> Int {
        guard depth > 0 else { return 0 }
        let s = Array(lines.content(l).utf16)
        var i = 0
        for _ in 0..<depth {
            var j = i
            var spaces = 0
            while j < s.count, s[j] == 0x20, spaces < 3 { j += 1; spaces += 1 }
            guard j < s.count, s[j] == 0x3E else { break }
            j += 1
            if j < s.count, s[j] == 0x20 || s[j] == 0x09 { j += 1 }
            i = j
        }
        return i
    }

    /// Nombre de blancs au début de la ligne, après les marques de citation.
    func leadingWhitespace(_ l: Int) -> Int {
        let s = Array(lines.content(l).utf16)
        var i = quotePrefixLength(l)
        let start = i
        while i < s.count, s[i] == 0x20 || s[i] == 0x09 { i += 1 }
        return i - start
    }

    /// Les caractères visibles d'un passage, avec leur position dans le texte.
    func visibleCharacters(_ r: NSRange) -> [(char: unichar, at: Int)] {
        var out: [(unichar, Int)] = []
        var i = r.location
        while i < r.upperBound {
            if !hidden.isHidden(i) { out.append((string.character(at: i), i)) }
            i += 1
        }
        return out
    }

    /// Les lignes d'un bloc (pour Dupliquer, Supprimer, Déplacer) : un élément de liste avec ses sous-éléments,
    /// un paragraphe, une citation, un bloc de code avec ses clôtures, un bloc repliable.
    public func blockLines(containing l: Int) -> ClosedRange<Int> {
        if let t = toggles.first(where: { $0.startLine == l || $0.summaryLine == l || $0.endLine == l }) {
            return t.startLine...t.endLine
        }
        if let t = toggles.first(where: { $0.startLine <= l && l <= $0.endLine && styles[$0.summaryLine].marker == .toggle(open: false) }) {
            return t.startLine...t.endLine
        }
        let s = styles[l]
        if s.kind == .table || s.isHidden, let t = table(containing: l) { return t.startLine...t.endLine }
        if (s.kind == .equation || s.isHidden), s.indent == 0, s.quote == 0, let b = equation(onLine: l)?.blockLines { return b }
        var first = l
        var last = l
        if s.kind == .code {
            while first > 0, styles[first - 1].kind == .code { first -= 1 }
            while last + 1 < lines.count, styles[last + 1].kind == .code { last += 1 }
            if first > 0, styles[first - 1].isHidden, lines.content(first - 1).trimmingCharacters(in: .whitespaces).hasPrefix("```") || lines.content(first - 1).trimmingCharacters(in: .whitespaces).hasPrefix("~~~") { first -= 1 }
            if last + 1 < lines.count, styles[last + 1].isHidden, lines.content(last + 1).trimmingCharacters(in: .whitespaces).hasPrefix("```") || lines.content(last + 1).trimmingCharacters(in: .whitespaces).hasPrefix("~~~") { last += 1 }
            return first...last
        }
        if s.indent > 0 {
            if let m = EditRules.markerLine(for: l, in: self) { first = m }
            let level = styles[first].indent
            func continues(_ n: LineStyle) -> Bool {
                !n.isHidden && n.kind != .empty && (n.indent > level || (n.indent == level && n.marker == nil && n.indent > 0))
            }
            while last + 1 < lines.count {
                // Après une ligne vide cachée, l'élément continue si une de ses lignes suit (citation, paragraphe en retrait).
                var k = last + 1
                while k < lines.count, styles[k].isHidden, isBlankLine(k) { k += 1 }
                guard k < lines.count, continues(styles[k]) else { break }
                last = k
            }
            return first...last
        }
        if s.quote > 0 {
            if let b = equation(onLine: l)?.blockLines {
                first = min(first, b.lowerBound)
                last = max(last, b.upperBound)
            }
            while first > 0, styles[first - 1].quote > 0, !styles[first - 1].isHidden || equation(onLine: first - 1) != nil {
                if let b = equation(onLine: first - 1)?.blockLines { first = b.lowerBound } else { first -= 1 }
            }
            while last + 1 < lines.count, styles[last + 1].quote > 0, !styles[last + 1].isHidden || equation(onLine: last + 1) != nil {
                if let b = equation(onLine: last + 1)?.blockLines { last = b.upperBound } else { last += 1 }
            }
            return first...last
        }
        func continues(_ a: LineStyle, _ b: LineStyle) -> Bool {
            !b.isHidden && b.kind != .empty && b.marker == nil && a.kind == b.kind && a.quote == b.quote && b.indent == 0 && a.toggle == b.toggle
        }
        if case .heading = s.kind {
            if l + 1 < lines.count, styles[l + 1].isHidden,
               !lines.content(l + 1).trimmingCharacters(in: .whitespaces).isEmpty {
                return l...(l + 1)
            }
            return l...l
        }
        while first > 0, continues(s, styles[first - 1]) { first -= 1 }
        while last + 1 < lines.count, continues(s, styles[last + 1]) { last += 1 }
        return first...last
    }
}

public extension EditRules {
    // MARK: Type de bloc

    /// Transforme le bloc de la ligne `l` (le texte est gardé). `caret` : position du curseur à conserver.
    static func setBlockType(_ type: BlockType, line l: Int, caret: Int, in a: Analysis) -> Edit {
        let lines = a.lines
        let s = a.styles[l]
        let start = lines.starts[l]
        let contentStart = start + s.prefix
        let contentEnd = lines.contentEnds[l] - s.suffix
        let content = a.string.substring(with: NSRange(location: contentStart, length: max(0, contentEnd - contentStart)))
        let caretInContent = min(max(caret - contentStart, 0), max(0, contentEnd - contentStart))
        let ending = lineEnding(in: a)
        let leading = s.indent > 0 ? String(repeating: " ", count: a.leadingWhitespace(l)) : ""
        let isToggle = if case .toggle = s.marker { true } else { false }

        if isToggle, type != .toggle {
            let e = toParagraph(line: l, in: a)
            var prefix = ""
            switch type {
            case .text: prefix = ""
            case .heading1, .heading2, .heading3, .heading4, .heading5, .heading6:
                prefix = String(repeating: "#", count: type.headingLevel!) + " "
            case .bulleted: prefix = leading + "- "
            case .numbered: prefix = leading + "1. "
            case .todo: prefix = leading + "- [ ] "
            case .quote: prefix = "> "
            case .code:
                var changes = e.changes
                changes[0].replacement += "```" + ending
                changes[changes.count - 1].replacement = ending + "```"
                return Edit(changes, caret: e.caret + 3 + (ending as NSString).length + caretInContent)
            case .divider, .toggle: break
            }
            var changes = e.changes
            changes[0].replacement += prefix
            return Edit(changes, caret: e.caret + (prefix as NSString).length + caretInContent)
        }

        switch type {
        case .text:
            if s.indent > 0 || s.quote > 0 {
                let e = toParagraph(line: l, in: a)
                return Edit(e.changes, caret: e.caret + caretInContent)
            }
            return replacePrefix(l, with: "", caretInContent, a)
        case .heading1, .heading2, .heading3, .heading4, .heading5, .heading6:
            let prefix = String(repeating: "#", count: type.headingLevel!) + " "
            if s.indent > 0 || s.quote > 0 {
                let e = toParagraph(line: l, in: a)
                let at = e.caret
                var changes = e.changes
                changes[0].replacement += prefix
                return Edit(changes, caret: at + (prefix as NSString).length + caretInContent)
            }
            return replacePrefix(l, with: prefix, caretInContent, a)
        case .bulleted: return replacePrefix(l, with: leading + "- ", caretInContent, a)
        case .numbered: return replacePrefix(l, with: leading + "1. ", caretInContent, a)
        case .todo: return replacePrefix(l, with: leading + "- [ ] ", caretInContent, a)
        case .toggle:
            if isToggle { return Edit([], caret: caret) }
            let needsBlank = l > 0 && !a.styles[l - 1].isHidden && a.styles[l - 1].kind != .empty
                && (s.indent > 0 || s.quote > 0)
            let sep = needsBlank ? ending : ""
            let open = sep + "<details>" + ending + "<summary>"
            let close = "</summary>" + ending + ending + "</details>"
            return Edit([Edit.Change(NSRange(location: start, length: lines.contentEnds[l] - start), open + content + close)],
                        caret: start + (open as NSString).length + caretInContent)
        case .quote: return replacePrefix(l, with: "> ", caretInContent, a)
        case .code:
            let text = "```" + ending + content + ending + "```"
            return Edit([Edit.Change(NSRange(location: start, length: contentEnd - start), text)],
                        caret: start + 3 + (ending as NSString).length + caretInContent)
        case .divider:
            if content.trimmingCharacters(in: .whitespaces).isEmpty {
                let text = "---" + ending + ending
                return Edit([Edit.Change(NSRange(location: start, length: contentEnd - start), text)],
                            caret: start + (text as NSString).length)
            }
            let block = a.blockLines(containing: l)
            let end = lines.contentEnds[block.upperBound]
            let text = ending + ending + "---" + ending + ending
            return Edit([Edit.Change(NSRange(location: end, length: 0), text)], caret: end + (text as NSString).length)
        }
    }

    private static func replacePrefix(_ l: Int, with prefix: String, _ caretInContent: Int, _ a: Analysis) -> Edit {
        let start = a.lines.starts[l]
        let r = NSRange(location: start, length: a.styles[l].prefix)
        return Edit([Edit.Change(r, prefix)], caret: start + (prefix as NSString).length + caretInContent)
    }

    // MARK: Mise en forme dans le texte

    /// L'étendue `r` sans les symboles cachés de ses deux bords (`**==mot==**` : « mot » couvre tout le contenu
    /// visible du gras, même si les `==` cachés restent entre `**` et « mot »).
    private static func visibleBounds(_ r: NSRange, in a: Analysis) -> NSRange {
        var lo = r.location
        var hi = r.upperBound
        while lo < hi, a.hidden.isHidden(lo) { lo += 1 }
        while hi > lo, a.hidden.isHidden(hi - 1) { hi -= 1 }
        return NSRange(location: lo, length: hi - lo)
    }

    /// L'élément de ce style qui contient toute la sélection : ⌘B (…) le retire, et le bouton de la barre de mise en
    /// forme est enfoncé (`FormattingBar.isActive`, Q152 4/11).
    static func enclosingElement(_ style: InlineStyle, selection r: NSRange, in a: Analysis) -> InlineElement? {
        let v = visibleBounds(r, in: a)
        guard v.length > 0 else { return nil }
        return a.elements.first { e in
            a.spans.contains { $0.style == style && $0.range == e.content }
                && e.content.location <= v.location && v.upperBound <= e.content.upperBound
        }
    }

    /// ⌘B, ⌘I, ⌘U, ⌘⇧S, ⌘E sur une sélection : ajoute la mise en forme, ou la retire si toute la sélection l'a
    /// déjà. Sans sélection : rien (l'éditeur retient la mise en forme pour la prochaine frappe).
    static func toggleInline(_ style: InlineStyle, selection r: NSRange, in a: Analysis) -> Edit? {
        guard r.length > 0, let marks = style.marks else { return nil }
        let lines = a.lines
        // Sélection entièrement dans un élément de ce style : on le retire (ou on le coupe autour).
        if let e = enclosingElement(style, selection: r, in: a) {
            let s = a.string
            let v = visibleBounds(r, in: a)
            let c = visibleBounds(e.content, in: a)
            if v.location <= c.location, v.upperBound >= c.upperBound {
                return Edit([Edit.Change(e.opener, ""), Edit.Change(e.closer, "")],
                            caret: v.location - e.opener.length, selectionLength: v.length)
            }
            let open = s.substring(with: e.opener)
            let close = s.substring(with: e.closer)
            var closeAt = v.location
            var openAt = v.upperBound
            for inner in a.elements where inner.whole != e.whole
                && inner.whole.location >= e.content.location && inner.whole.upperBound <= e.content.upperBound {
                let ic = visibleBounds(inner.content, in: a)
                if v.location <= ic.location, v.upperBound >= c.upperBound || ic.upperBound <= v.upperBound {
                    closeAt = min(closeAt, inner.opener.location)
                }
                if v.upperBound >= ic.upperBound, v.location <= c.location || ic.location >= v.location {
                    openAt = max(openAt, inner.closer.upperBound)
                }
            }
            var changes: [Edit.Change] = []
            var caret = v.location
            if v.location > c.location {
                changes.append(Edit.Change(NSRange(location: closeAt, length: 0), close))
                caret += (close as NSString).length
            } else {
                changes.append(Edit.Change(e.opener, ""))
                caret -= e.opener.length
            }
            if v.upperBound < c.upperBound {
                changes.append(Edit.Change(NSRange(location: openAt, length: 0), open))
            } else {
                changes.append(Edit.Change(e.closer, ""))
            }
            return Edit(changes, caret: caret, selectionLength: v.length)
        }
        // Sinon, on entoure chaque ligne de la sélection (sans ses blancs de bord ni ses débuts cachés).
        var changes: [Edit.Change] = []
        // Les éléments du même style à l'intérieur perdent leurs symboles (pas d'imbrication inutile).
        for e in a.elements where NSIntersectionRange(e.whole, r) == e.whole && a.spans.contains(where: { $0.style == style && $0.range == e.content }) {
            changes.append(Edit.Change(e.opener, ""))
            changes.append(Edit.Change(e.closer, ""))
        }
        var firstStart: Int?
        var lastEnd = r.location
        let l0 = lines.line(containing: r.location)
        let l1 = lines.line(containing: max(r.location, r.upperBound - 1))
        // Chaque ligne à part ; dans un tableau, chaque cellule à part (jamais à cheval sur une barre).
        var pieces: [NSRange] = []
        for l in l0...l1 where !a.styles[l].isHidden {
            let cells = a.styles[l].kind == .table ? a.table(containing: l)?.rows.first { $0.line == l }?.cells.map(\.content) : nil
            for part in cells ?? [NSRange(location: lines.starts[l] + a.styles[l].prefix, length: lines.contentEnds[l] - lines.starts[l] - a.styles[l].prefix)] {
                let s = max(r.location, part.location)
                let e = min(r.upperBound, part.upperBound)
                if e > s || cells == nil { pieces.append(NSRange(location: s, length: max(0, e - s))) }
            }
        }
        for piece in pieces {
            var s = piece.location
            var e = piece.upperBound
            let chars = a.visibleCharacters(NSRange(location: s, length: max(0, e - s)))
            let isSpace: (unichar) -> Bool = { $0 == 0x20 || $0 == 0x09 }
            guard let first = chars.first(where: { !isSpace($0.char) }), let last = chars.last(where: { !isSpace($0.char) }) else { continue }
            s = first.at
            e = a.string.rangeOfComposedCharacterSequence(at: last.at).upperBound
            var openAt = s
            var closeAt = e
            if style != .code,
               let code = a.elements.first(where: { el in
                   el.content == NSRange(location: s, length: e - s)
                       && a.spans.contains { $0.style == .code && $0.range == el.content }
               }) {
                openAt = code.whole.location
                closeAt = code.whole.upperBound
            }
            changes.append(Edit.Change(NSRange(location: openAt, length: 0), marks.open))
            changes.append(Edit.Change(NSRange(location: closeAt, length: 0), marks.close))
            if firstStart == nil { firstStart = s }
            lastEnd = e
        }
        guard let start = firstStart else { return nil }
        let removedBefore = changes.filter { $0.range.length > 0 && $0.range.location < start }.reduce(0) { $0 + $1.range.length }
        let caret = start + (marks.open as NSString).length - removedBefore
        let removedInside = changes.filter { $0.range.length > 0 && $0.range.location >= start && $0.range.location < lastEnd }.reduce(0) { $0 + $1.range.length }
        let insertedInside = changes.filter { $0.range.length == 0 && $0.range.location > start && $0.range.location < lastEnd }
            .reduce(0) { $0 + ($1.replacement as NSString).length }
        return Edit(changes, caret: caret, selectionLength: lastEnd - start - removedInside + insertedInside)
    }

    /// ⌘K : fait un lien de la sélection, ou change l'adresse du lien où se trouve le curseur (adresse vide :
    /// le lien est retiré, le texte reste).
    static func setLink(_ url: String, selection r: NSRange, in a: Analysis) -> Edit? {
        if let span = a.spans.first(where: { if case .link = $0.style { return NSLocationInRange(r.location, $0.range) || r.location == $0.range.upperBound } else { return false } }),
           a.isBareAutolink(span), r.length == 0 || r == span.range {
            // Une adresse écrite telle quelle (Q152), curseur dedans ou toute sélectionnée : le texte reste, le lien
            // mène ailleurs. Vide ou la même : rien. Une autre sélection : un lien d'elle, comme ailleurs.
            guard case .link(let current) = span.style, !url.isEmpty, url != current,
                  url != a.string.substring(with: span.range) else { return nil }
            return linkEdit(url, around: span.range)
        }
        if let span = a.spans.first(where: { if case .link = $0.style { return NSLocationInRange(r.location, $0.range) || r.location == $0.range.upperBound } else { return false } }),
           let e = a.elements.first(where: { $0.content == span.range }) {
            // `<https://…>` : refait en `[texte](adresse)` (remplacer le `>` écrivait `<https://…](adresse)`).
            if !url.isEmpty, a.string.character(at: e.whole.location) == 0x3C {
                let text = a.string.substring(with: e.content)
                return Edit([Edit.Change(e.whole, "[\(text)](\(linkDestination(url)))")],
                            caret: e.whole.location + 1, selectionLength: e.content.length)
            }
            if url.isEmpty {
                return Edit([Edit.Change(e.opener, ""), Edit.Change(e.closer, "")],
                            caret: e.content.location - e.opener.length, selectionLength: e.content.length)
            }
            return Edit([Edit.Change(e.closer, "](\(url))")], caret: e.content.location, selectionLength: e.content.length)
        }
        guard r.length > 0, !url.isEmpty else { return nil }
        return Edit([Edit.Change(NSRange(location: r.location, length: 0), "["),
                     Edit.Change(NSRange(location: r.upperBound, length: 0), "](\(url))")],
                    caret: r.location + 1, selectionLength: r.length)
    }

    /// L'adresse du lien à la position `p`, s'il y en a un.
    static func linkURL(at p: Int, in a: Analysis) -> String? {
        for s in a.spans {
            if case .link(let url) = s.style, NSLocationInRange(p, s.range) || p == s.range.upperBound { return url }
        }
        return nil
    }

    // MARK: Listes : Tab et ⇧Tab

    /// Tab (`outdent` faux) ou ⇧Tab sur un élément de liste : il passe sous l'élément d'avant, ou en ressort.
    /// Ses sous-éléments suivent.
    static func indent(line l: Int, outdent: Bool, caret: Int, in a: Analysis) -> Edit? {
        let s = a.styles[l]
        guard s.marker != nil, s.indent > 0 else { return nil }
        let current = a.leadingWhitespace(l)
        var target = current
        if outdent {
            guard s.indent > 1 else { return nil }
            var k = l - 1
            while k >= 0, !(a.styles[k].marker != nil && a.styles[k].indent == s.indent - 1) { k -= 1 }
            guard k >= 0 else { return nil }
            target = a.leadingWhitespace(k)
        } else {
            var k = l - 1
            while k >= 0, a.styles[k].indent > s.indent || (a.styles[k].indent == s.indent && a.styles[k].marker == nil) { k -= 1 }
            guard k >= 0, a.styles[k].marker != nil, a.styles[k].indent == s.indent else { return nil }
            target = a.styles[k].prefix - a.quotePrefixLength(k)
        }
        let delta = target - current
        guard delta != 0 else { return nil }
        let block = a.blockLines(containing: l)
        var changes: [Edit.Change] = []
        var caretShift = 0
        for k in block where !a.styles[k].isHidden {
            let at = a.lines.starts[k] + a.quotePrefixLength(k)
            if delta > 0 {
                changes.append(Edit.Change(NSRange(location: at, length: 0), String(repeating: " ", count: delta)))
                if at <= caret { caretShift += delta }
            } else {
                let n = min(-delta, a.leadingWhitespace(k))
                changes.append(Edit.Change(NSRange(location: at, length: n), ""))
                if at < caret { caretShift -= min(n, caret - at) }
            }
        }
        return Edit(changes, caret: caret + caretShift)
    }

    // MARK: Dupliquer, Supprimer

    static func duplicateBlock(line l: Int, caret: Int, in a: Analysis) -> Edit {
        let lines = a.lines
        let block = a.blockLines(containing: l)
        let start = lines.starts[block.lowerBound]
        let end = lines.contentEnds[block.upperBound]
        let text = a.string.substring(with: NSRange(location: start, length: end - start))
        let ending = lineEnding(in: a)
        let separator = a.styles[block.lowerBound].indent > 0 ? ending : ending + ending
        let inserted = separator + text
        return Edit([Edit.Change(NSRange(location: end, length: 0), inserted)],
                    caret: end + (separator as NSString).length + (caret - start))
    }

    static func deleteBlock(line l: Int, in a: Analysis) -> Edit {
        let lines = a.lines
        let block = a.blockLines(containing: l)
        let first = block.lowerBound
        let last = block.upperBound
        var start = lines.starts[first]
        var end = lines.nextStarts[last]
        let isLastBlock = !((last + 1)..<lines.count).contains { !a.styles[$0].isHidden }
        if isLastBlock, let k = (0..<first).last(where: { !a.styles[$0].isHidden }) {
            // Dernier bloc : on retire depuis la fin du bloc d'avant ; la fin de ligne finale reste.
            start = lines.contentEnds[k]
            end = lines.contentEnds[last]
        } else if first > 0, a.styles[first - 1].isHidden {
            // Avec lui part la ligne vide cachée qui le sépare du bloc d'avant.
            start = lines.starts[first - 1]
        } else if last + 1 < lines.count, a.styles[last + 1].isHidden {
            end = lines.nextStarts[last + 1]
        }
        return Edit([Edit.Change(NSRange(location: start, length: end - start), "")], caret: start)
    }

    static func moveBlock(selection r: NSRange, up: Bool, in a: Analysis) -> Edit? {
        let lines = a.lines
        guard lines.count > 0 else { return nil }
        let selL0 = lines.line(containing: r.location)
        let selL1 = lines.line(containing: max(r.location, r.upperBound - 1))

        // Détermine le conteneur (sous-liste, corps d'un bloc repliable ouvert, ou document hors en-tête YAML).
        var container: ClosedRange<Int>
        var depth = 0
        let firstBlock = a.blockLines(containing: selL0)
        let lastBlock = a.blockLines(containing: selL1)
        let targetSpan = min(firstBlock.lowerBound, lastBlock.lowerBound)...max(firstBlock.upperBound, lastBlock.upperBound)
        let baseIndent = a.styles[firstBlock.lowerBound].indent
        if baseIndent > 1, a.styles[lastBlock.lowerBound].indent >= baseIndent {
            var c0 = firstBlock.lowerBound
            while c0 > 0, !a.styles[c0 - 1].isHidden, a.styles[c0 - 1].kind != .empty, a.styles[c0 - 1].indent >= baseIndent {
                c0 -= 1
            }
            var c1 = lastBlock.upperBound
            while c1 + 1 < lines.count, !a.styles[c1 + 1].isHidden, a.styles[c1 + 1].kind != .empty, a.styles[c1 + 1].indent >= baseIndent {
                c1 += 1
            }
            container = c0...c1
            depth = a.styles[c0].quote
        } else if let t = a.toggles.last(where: { $0.summaryLine < targetSpan.lowerBound && targetSpan.upperBound < $0.endLine }) {
            container = (t.summaryLine + 1)...(t.endLine - 1)
            depth = a.styles[t.startLine].quote
        } else if a.styles[targetSpan.lowerBound].quote > 0 {
            // Dans une citation à plusieurs blocs (liste citée) : on réordonne dedans.
            var c0 = targetSpan.lowerBound
            while c0 > 0, a.styles[c0 - 1].quote > 0 { c0 -= 1 }
            var c1 = targetSpan.upperBound
            while c1 + 1 < lines.count, a.styles[c1 + 1].quote > 0 { c1 += 1 }
            container = c0...c1
            depth = a.styles[c0].quote
            if container == targetSpan {
                container = a.frontMatterEnd...(lines.count - 1)
                depth = 0
            }
        } else {
            let start = a.frontMatterEnd
            guard start < lines.count else { return nil }
            container = start...(lines.count - 1)
        }

        // Découpe le conteneur en blocs frères successifs.
        let blocks = a.siblingBlocks(from: container.lowerBound, to: container.upperBound, quoteDepth: depth)

        guard let i0 = blocks.firstIndex(where: { $0.overlaps(targetSpan) }),
              let i1 = blocks.lastIndex(where: { $0.overlaps(targetSpan) }) else { return nil }
        if up {
            guard i0 > 0 else { return nil }
        } else {
            guard i1 + 1 < blocks.count else { return nil }
        }

        let movingRange = blocks[i0].lowerBound...blocks[i1].upperBound
        let neighborRange = up ? blocks[i0 - 1] : blocks[i1 + 1]
        let firstRange = up ? neighborRange : movingRange
        let secondRange = up ? movingRange : neighborRange

        let startOffset = lines.starts[firstRange.lowerBound]
        let firstEndOffset = lines.contentEnds[firstRange.upperBound]
        let secondStartOffset = lines.starts[secondRange.lowerBound]
        let endOffset = lines.contentEnds[secondRange.upperBound]

        var firstText = a.string.substring(with: NSRange(location: startOffset, length: firstEndOffset - startOffset))
        var secondText = a.string.substring(with: NSRange(location: secondStartOffset, length: endOffset - secondStartOffset))
        var sepText = a.string.substring(with: NSRange(location: firstEndOffset, length: secondStartOffset - firstEndOffset))
        let ending = lineEnding(in: a)

        // Si une liste numérotée change de premier élément, les deux éléments échangés gardent l'amorce en 1.
        let f0 = firstRange.lowerBound
        let s0 = secondRange.lowerBound
        if case .number = a.styles[f0].marker, case .number = a.styles[s0].marker,
           a.styles[f0].indent == a.styles[s0].indent,
           (up ? i0 - 1 : i0) == 0 || a.styles[blocks[(up ? i0 - 1 : i0) - 1].lowerBound].indent != a.styles[f0].indent {
            if let regex = try? NSRegularExpression(pattern: #"^((?:\s*>\s?)*\s*)(\d+[.)])"#),
               let m1 = regex.firstMatch(in: firstText, range: NSRange(location: 0, length: (firstText as NSString).length)),
               let m2 = regex.firstMatch(in: secondText, range: NSRange(location: 0, length: (secondText as NSString).length)) {
                let num1 = (firstText as NSString).substring(with: m1.range(at: 2))
                let num2 = (secondText as NSString).substring(with: m2.range(at: 2))
                if num1 != num2 {
                    firstText = (firstText as NSString).replacingCharacters(in: m1.range(at: 2), with: num2)
                    secondText = (secondText as NSString).replacingCharacters(in: m2.range(at: 2), with: num1)
                }
            }
        }

        // Un paragraphe qui passe juste après une liste (sans ligne vide) a besoin d'une ligne vide cachée.
        let newFirstIsList = a.styles[secondRange.lowerBound].indent > 0
        let newSecondIsList = a.styles[firstRange.lowerBound].indent > 0
        if newFirstIsList != newSecondIsList {
            sepText = ending + ending
        }

        let replacement = secondText + sepText + firstText
        let movingOldStart = lines.starts[movingRange.lowerBound]
        let offsetInMoving = r.location - movingOldStart
        let movingNewStart = up ? startOffset : startOffset + (secondText as NSString).length + (sepText as NSString).length
        let newCaret = max(startOffset, movingNewStart + offsetInMoving)

        return Edit([Edit.Change(NSRange(location: startOffset, length: endOffset - startOffset), replacement)],
                    caret: newCaret, selectionLength: r.length)
    }

    // MARK: Coller sans mise en forme

    /// Protège un texte pour qu'il s'affiche tel quel : chaque signe qui ferait une mise en forme reçoit `\`.
    static func escapeLiteral(_ text: String) -> String {
        escapedLiteral(text, source: text, offset: 0)
    }

    /// Le collage tient compte du texte autour, sans retoucher un seul caractère déjà présent.
    static func escapeLiteral(_ text: String, replacing selection: NSRange, in context: Analysis) -> String {
        if context.equations.contains(where: {
            selection.location >= $0.latexRange.location && selection.upperBound <= $0.latexRange.upperBound
        }) { return text }
        let source = context.string.replacingCharacters(in: selection, with: text)
        return escapedLiteral(text, source: source, offset: selection.location)
    }

    private static func escapedLiteral(_ text: String, source fullText: String, offset: Int) -> String {
        escapedLiteral(text, source: fullText, offset: offset, literals: [NSRange(location: 0, length: (text as NSString).length)])
    }

    /// `literals` : les passages de `text` qui viennent du texte de la source (les autres sont du balisage, jamais
    /// protégé : collage de texte riche, `RichPaste`).
    static func escapedLiteral(_ text: String, source fullText: String, offset: Int, literals: [NSRange]) -> String {
        let source = fullText as NSString
        // Des ensembles d'indices : un collage de texte riche a des dizaines de milliers de passages.
        var literalSet = IndexSet()
        for r in literals where r.length > 0 { literalSet.insert(integersIn: (r.location + offset)..<(r.upperBound + offset)) }
        let a = Analyzer.analyze(source)
        var exempt = IndexSet()
        for r in literalExemptRanges(fullText, in: a) where r.length > 0 { exempt.insert(integersIn: r.location..<r.upperBound) }
        var positions = Set<Int>()
        // L'analyseur fournit les signes réellement interprétés, y compris les préfixes de bloc.
        for hidden in a.rawHidden {
            for p in hidden.range.location..<hidden.range.upperBound {
                guard p < source.length, literalSet.contains(p), !exempt.contains(p),
                      let scalar = Unicode.Scalar(source.character(at: p)),
                      "*_`~\\<[]|$#>-+=.!()".unicodeScalars.contains(scalar) else { continue }
                positions.insert(p - offset)
            }
        }
        guard !positions.isEmpty else { return text }
        let ns = text as NSString
        let out = NSMutableString(capacity: ns.length + positions.count)
        var from = 0
        for p in positions.sorted() {
            out.append(ns.substring(with: NSRange(location: from, length: p - from)))
            out.append("\\")
            from = p
        }
        out.append(ns.substring(from: from))
        return out as String
    }


    /// Les adresses et le LaTeX restent toujours tels quels. Les produits numériques ne sont pas des raccourcis.
    static func literalExemptRanges(_ text: String, in a: Analysis) -> [NSRange] {
        let source = text as NSString
        let pattern = #"(?i)(?:https?://|www\.)[^\s<>]+|[\w.!#$%&'*+/=?^`{|}~-]+@[\w.-]+|\b\d+(?:\*\d+)*\*?"#
        let matches = try! NSRegularExpression(pattern: pattern)
        return matches.matches(in: text, range: NSRange(location: 0, length: source.length)).map(\.range)
            + a.equations.map(\.range)
    }

    /// Les signes susceptibles d’être interprétés dans le texte.
    static let escapedEverywhere: Set<Character> = ["*", "_", "`", "~", "\\", "<", "[", "]", "|", "$"]

    /// Les signes protégés à la frappe s'ils feraient une mise en forme : ceux d'en haut, et `=` (un `==` fermant qui
    /// surlignerait, `Highlights`). Un `=` seul ne fait jamais rien : il n'est pas protégé d'office (⌘B puis `=`).
    static let escapedWhenFormatting: Set<Character> = escapedEverywhere.union(["="])
}
