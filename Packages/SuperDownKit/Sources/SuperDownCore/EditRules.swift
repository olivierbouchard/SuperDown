import Foundation

/// Une modification du texte : des remplacements (positions dans le texte d'avant, sans chevauchement) et la
/// position du curseur après coup (dans le texte d'après). C'est le seul canal de modification de l'éditeur.
public struct Edit: Equatable, Sendable {
    public struct Change: Equatable, Sendable {
        public var range: NSRange
        public var replacement: String

        public init(_ range: NSRange, _ replacement: String) {
            self.range = range
            self.replacement = replacement
        }
    }

    public var changes: [Change]
    public var caret: Int
    /// Longueur de la sélection après coup (0 : un simple curseur).
    public var selectionLength: Int
    /// Le curseur se met après les symboles cachés qui suivent (on n'écrit plus dans la mise en forme qui vient
    /// d'être créée), au lieu de s'accrocher au caractère d'avant.
    public var caretAfterMarks: Bool

    public init(_ changes: [Change], caret: Int, selectionLength: Int = 0, caretAfterMarks: Bool = false) {
        self.changes = changes.sorted { $0.range.location < $1.range.location }
        self.caret = caret
        self.selectionLength = selectionLength
        self.caretAfterMarks = caretAfterMarks
    }

    /// Applique la modification à un texte (pour les tests et les aperçus).
    public func applied(to text: String) -> String {
        let s = NSMutableString(string: text)
        for c in changes.reversed() { s.replaceCharacters(in: c.range, with: c.replacement) }
        return s as String
    }
}

/// Les gestes d'édition en mode Notion, traduits en modifications du markdown.
public enum EditRules {
    // MARK: Effacer

    /// Ajuste un passage à effacer : effacer tout le contenu d'un gras (d'un lien…) efface aussi ses symboles ;
    /// sinon les symboles cachés sont protégés. Effacer un caractère protégé efface sa barre oblique.
    public static func adjustDeletion(_ r: NSRange, in a: Analysis) -> [NSRange] {
        guard r.length > 0 else { return [] }
        var del = IndexSet(integersIn: r.location..<r.upperBound)
        let touched = a.elements
            .filter { NSIntersectionRange($0.whole, r).length > 0 || ($0.content.length == 0 && NSLocationInRange($0.content.location, r)) }
            .sorted { $0.whole.length < $1.whole.length }
        for e in touched {
            let content = IndexSet(integersIn: e.content.location..<e.content.upperBound)
            if e.content.length > 0, del.isSuperset(of: content) {
                del.insert(integersIn: e.whole.location..<e.whole.upperBound)
            } else {
                del.remove(integersIn: e.opener.location..<e.opener.upperBound)
                del.remove(integersIn: e.closer.location..<e.closer.upperBound)
            }
        }
        protectTables(&del, r, in: a)
        for esc in a.escapes {
            if del.contains(esc + 1) { del.insert(esc) } else if del.contains(esc) { del.remove(esc) }
        }
        return del.rangeView.map { NSRange(location: $0.lowerBound, length: $0.count) }
    }

    /// Remplace la sélection `r` par `text`, en respectant les règles d'effacement.
    public static func replace(_ r: NSRange, with text: String, in a: Analysis) -> Edit {
        let ranges = r.length > 0 ? adjustDeletion(r, in: a) : []
        let at = ranges.first?.location ?? r.location
        // Dans une cellule, le texte reste sur une ligne et ses barres ne coupent pas la cellule.
        let text = a.styles[a.lines.line(containing: at)].kind == .table ? cellText(text) : text
        var changes = ranges.map { Edit.Change($0, "") }
        if !text.isEmpty {
            if changes.isEmpty || changes[0].range.location != at {
                changes.append(Edit.Change(NSRange(location: at, length: 0), text))
            } else {
                changes[0].replacement = text
            }
        }
        return Edit(changes, caret: at + (text as NSString).length)
    }

    // MARK: Retour arrière

    /// Retour arrière au curseur `p` (sans sélection).
    public static func backspace(at p: Int, in a: Analysis) -> Edit? {
        backspaceRules(at: p, in: a).map { keepingWikiLinkTarget($0, in: a) }
    }

    static func backspaceRules(at p: Int, in a: Analysis) -> Edit? {
        guard p > 0 else { return nil }
        let lines = a.lines
        let l = lines.line(containing: p)
        let style = a.styles[l]
        let lineStart = lines.starts[l]

        // Sur une image ou une équation (bloc) : elle quitte la page, le fichier de l'image reste sur le disque.
        if style.kind == .image || style.kind == .equation { return removeImageBlock(line: l, forward: false, in: a) }
        if style.kind == .table, let e = tableDeletion(at: p, forward: false, in: a) { return e }

        // Au début du contenu d'un titre, d'un élément de liste ou d'une citation : il redevient un paragraphe.
        if style.prefix > 0, p == lineStart + style.prefix, isBlockStart(style) {
            return toParagraph(line: l, in: a)
        }

        // Au début d'un bloc, après une ligne vide cachée : il rejoint le bloc d'avant.
        if let run = a.hidden.run(at: p), run.start < p, run.representative == p,
           containsNewline(a.string, NSRange(location: run.start, length: p - run.start)),
           let previous = a.hidden.visibleCharacter(before: p) {
            let pl = lines.line(containing: previous.location)
            switch a.styles[pl].kind {
            case .code, .image, .equation:
                // On ne fusionne pas avec un bloc de code, une image ni une équation : le curseur y va.
                return Edit([], caret: lines.contentEnds[pl])
            case .rule:
                // Le séparateur d'avant disparaît.
                let start = lines.starts[pl]
                return Edit([Edit.Change(NSRange(location: start, length: p - start), "")], caret: start)
            default:
                let end = lines.contentEnds[pl] - a.styles[pl].suffix
                if a.styles[pl].suffix > 0 {
                    let suffix = a.string.substring(with: NSRange(location: end, length: a.styles[pl].suffix))
                    return Edit([
                        Edit.Change(NSRange(location: end, length: p - end), ""),
                        Edit.Change(NSRange(location: lines.contentEnds[l], length: 0), suffix),
                    ], caret: end)
                }
                return Edit([Edit.Change(NSRange(location: end, length: p - end), "")], caret: end)
            }
        }

        guard let previous = a.hidden.visibleCharacter(before: p) else { return nil }
        let ranges = adjustDeletion(previous, in: a)
        guard !ranges.isEmpty else { return Edit([], caret: previous.location) }
        return Edit(ranges.map { Edit.Change($0, "") }, caret: previous.location - removed(ranges, before: previous.location))
    }

    /// Suppr au curseur `p` (sans sélection).
    public static func deleteForward(at p: Int, in a: Analysis) -> Edit? {
        deleteForwardRules(at: p, in: a).map { keepingWikiLinkTarget($0, in: a) }
    }

    static func deleteForwardRules(at p: Int, in a: Analysis) -> Edit? {
        let lines = a.lines
        let l = lines.line(containing: p)
        if a.styles[l].kind == .image || a.styles[l].kind == .equation { return removeImageBlock(line: l, forward: true, in: a) }
        if a.styles[l].kind == .table, let e = tableDeletion(at: p, forward: true, in: a) { return e }
        guard let next = a.hidden.visibleCharacter(atOrAfter: p) else { return nil }
        // À la fin d'un bloc suivi d'une image ou d'une équation : elle est sélectionnée, rien n'est recollé.
        if next.location >= lines.contentEnds[l] - a.styles[l].suffix {
            var k = l + 1
            while k < lines.count, a.styles[k].isHidden { k += 1 }
            if k < lines.count, a.styles[k].kind == .image || a.styles[k].kind == .equation { return Edit([], caret: lines.contentEnds[k]) }
        }
        let ranges = adjustDeletion(next, in: a)
        return Edit(ranges.map { Edit.Change($0, "") }, caret: p - removed(ranges, before: p))
    }

    /// Nombre de caractères effacés avant la position `p`.
    static func removed(_ ranges: [NSRange], before p: Int) -> Int {
        ranges.reduce(0) { $0 + max(0, min($1.upperBound, p) - $1.location) }
    }

    static func isBlockStart(_ s: LineStyle) -> Bool {
        if s.marker != nil { return true }
        if case .heading = s.kind { return true }
        return s.quote > 0 && s.indent == 0
    }

    /// Transforme la ligne en paragraphe : son début caché disparaît. Si la ligne d'avant appartient au même
    /// bloc (liste, citation), une ligne vide est ajoutée, sinon markdown recollerait le paragraphe au bloc.
    public static func toParagraph(line l: Int, in a: Analysis) -> Edit {
        let lines = a.lines
        let ending = lineEnding(in: a)
        if let t = a.toggles.first(where: { $0.summaryLine == l }) {
            let start = lines.starts[t.startLine]
            let openEnd = lines.starts[l] + a.styles[l].prefix
            let closeStart = lines.contentEnds[l] - a.styles[l].suffix
            let needsBlank = t.startLine > 0 && !a.styles[t.startLine - 1].isHidden && a.styles[t.startLine - 1].kind != .empty
                && (a.styles[t.startLine].indent > 0 || a.styles[t.startLine].quote > 0)
            let replacement = needsBlank ? ending : ""
            let bodyLines = (l + 1)..<t.endLine
            if let lastBody = bodyLines.last(where: { !a.styles[$0].isHidden && a.styles[$0].kind != .empty }) {
                return Edit([
                    Edit.Change(NSRange(location: start, length: openEnd - start), replacement),
                    Edit.Change(NSRange(location: closeStart, length: lines.contentEnds[l] - closeStart), ""),
                    Edit.Change(NSRange(location: lines.contentEnds[lastBody], length: lines.contentEnds[t.endLine] - lines.contentEnds[lastBody]), ""),
                ], caret: start + (replacement as NSString).length)
            } else {
                return Edit([
                    Edit.Change(NSRange(location: start, length: openEnd - start), replacement),
                    Edit.Change(NSRange(location: closeStart, length: lines.contentEnds[t.endLine] - closeStart), ""),
                ], caret: start + (replacement as NSString).length)
            }
        }
        let start = lines.starts[l]
        let prefix = NSRange(location: start, length: a.styles[l].prefix)
        let needsBlank = l > 0 && !a.styles[l - 1].isHidden && a.styles[l - 1].kind != .empty
            && (a.styles[l].indent > 0 || a.styles[l].quote > 0)
        let replacement = needsBlank ? ending : ""
        return Edit([Edit.Change(prefix, replacement)], caret: start + (replacement as NSString).length)
    }

    // MARK: Entrée

    /// Entrée au curseur `p`. `soft` : ⇧Entrée, retour à la ligne dans le même bloc.
    public static func newline(at p: Int, in a: Analysis, soft: Bool = false) -> Edit {
        let lines = a.lines
        let ending = lineEnding(in: a)
        let l = lines.line(containing: p)
        let style = a.styles[l]
        let lineStart = lines.starts[l]
        let contentStart = lineStart + style.prefix
        let visibleEnd = lines.contentEnds[l] - style.suffix

        if style.kind == .table { return tableNewline(at: p, soft: soft, in: a) }
        if style.kind == .code || style.kind == .raw {
            return insert(ending, at: p)
        }
        // Sur une image ou une équation en bloc : un nouveau paragraphe dessous.
        if style.kind == .image || style.kind == .equation {
            let last = a.blockLines(containing: l).upperBound
            return insert(ending + ending, at: lines.contentEnds[last])
        }

        // Au bord d'un passage mis en forme (ou devant des symboles cachés de fin/début de ligne), la coupure
        // se place hors des symboles d'ouverture ou de fermeture, sans les séparer de leur texte.
        var p = p
        for e in a.elements.sorted(by: { $0.closer.location < $1.closer.location }) {
            if p >= e.closer.location, p < e.closer.upperBound {
                p = e.closer.upperBound
            }
        }
        for e in a.elements.sorted(by: { $0.opener.location > $1.opener.location }) {
            if p > e.opener.location, p <= e.opener.upperBound {
                p = e.opener.location
            }
        }
        if a.escapes.contains(p - 1) { p -= 1 }
        if p < visibleEnd, (p..<visibleEnd).allSatisfy({ a.hidden.isHidden($0) }) {
            p = visibleEnd
        } else if p > contentStart, (contentStart..<min(p, visibleEnd)).allSatisfy({ a.hidden.isHidden($0) }) {
            p = contentStart
        }

        if soft {
            let (closers, openers) = splitMarks(at: p, in: a)
            return insert(closers + ending + openers, at: p)
        }

        // Sur le titre d'un bloc repliable : au tout début d'un titre non vide, insère un bloc au-dessus ;
        // sinon, ouvre une ligne dans le corps du repliable.
        if let t = a.toggles.first(where: { $0.summaryLine == l }) {
            if p == contentStart, visibleEnd > contentStart {
                let blank = ending + ending
                let top = lines.starts[t.startLine]
                return Edit([Edit.Change(NSRange(location: top, length: 0), blank)],
                            caret: p + (blank as NSString).length)
            }
            let (closers, openers) = splitMarks(at: p, in: a)
            let tail = openers + a.string.substring(with: NSRange(location: p, length: max(0, visibleEnd - p)))
            let afterSummary = lines.contentEnds[l]
            let insertText = ending + ending + tail
            var changes: [Edit.Change] = []
            if p < visibleEnd || !closers.isEmpty {
                changes.append(Edit.Change(NSRange(location: p, length: visibleEnd - p), closers))
            }
            changes.append(Edit.Change(NSRange(location: afterSummary, length: 0), insertText))
            let delta = (closers as NSString).length - (visibleEnd - p)
            let caret = afterSummary + delta + (ending + ending + openers as NSString).length
            return Edit(changes, caret: caret)
        }

        // Sur une ligne vide à la fin d'un bloc repliable : sort du bloc repliable.
        if style.kind == .empty, l >= 2,
           let t = a.toggles.last(where: { $0.summaryLine < l && l < $0.endLine }),
           ((l + 1)..<t.endLine).allSatisfy({ a.styles[$0].isHidden }) {
            let removeStart = lines.contentEnds[l - 2]
            let removeLen = lines.contentEnds[l] - removeStart
            let afterDetails = lines.contentEnds[t.endLine]
            let blank = ending + ending
            return Edit([
                Edit.Change(NSRange(location: removeStart, length: removeLen), ""),
                Edit.Change(NSRange(location: afterDetails, length: 0), blank),
            ], caret: afterDetails - removeLen + (blank as NSString).length)
        }

        // Liste : un nouvel élément ; sur un élément vide, on sort de la liste.
        if style.indent > 0, let markerLine = markerLine(for: l, in: a) {
            if style.marker != nil, visibleEnd == contentStart {
                return toParagraph(line: l, in: a)
            }
            let prefix = nextItemPrefix(line: markerLine, in: a)
            let (closers, openers) = splitMarks(at: p, in: a)
            return Edit([Edit.Change(NSRange(location: p, length: 0), closers + ending + prefix + openers)],
                        caret: p + (closers + ending + prefix + openers as NSString).length)
        }

        // Encadré (`> [!NOTE]`) : la ligne suivante reste dans l'encadré (`Callouts.swift`).
        if let e = calloutNewline(at: p, line: l, in: a) { return e }

        // Au début d'un bloc non vide : un bloc vide s'insère au-dessus, le curseur reste sur le texte.
        if p == contentStart, visibleEnd > contentStart {
            let blank = ending + ending
            return Edit([Edit.Change(NSRange(location: lineStart, length: 0), blank)],
                        caret: p + (blank as NSString).length)
        }

        // Ailleurs : un nouveau bloc, séparé par une ligne vide cachée. Les mises en forme coupées se referment
        // avant et se rouvrent après.
        let (closers, openers) = splitMarks(at: p, in: a)
        let text = closers + ending + ending + openers
        return Edit([Edit.Change(NSRange(location: p, length: 0), text)], caret: p + (text as NSString).length)
    }

    /// Retire une image ou une équation (bloc) de la page : ses lignes et la ligne vide qui la sépare du bloc voisin.
    /// Le fichier de l'image n'est jamais effacé (règle de la recherche, à cause d'iCloud). Le curseur va à la fin du
    /// bloc d'avant (Retour arrière) ou au début du bloc d'après (Suppr).
    static func removeImageBlock(line l: Int, forward: Bool, in a: Analysis) -> Edit {
        let lines = a.lines
        let block = a.equation(onLine: l)?.blockLines ?? (l...l)
        var prev = block.lowerBound - 1
        while prev >= 0, a.styles[prev].isHidden { prev -= 1 }
        var next = block.upperBound + 1
        while next < lines.count, a.styles[next].isHidden { next += 1 }
        if prev >= 0 {
            let removed = NSRange(location: lines.contentEnds[prev], length: lines.contentEnds[block.upperBound] - lines.contentEnds[prev])
            let caret = forward && next < lines.count
                ? lines.starts[next] + a.styles[next].prefix - removed.length
                : lines.contentEnds[prev] - a.styles[prev].suffix
            return Edit([Edit.Change(removed, "")], caret: caret)
        }
        let end = next < lines.count ? lines.starts[next] : lines.length
        let caret = next < lines.count ? lines.starts[block.lowerBound] + a.styles[next].prefix : lines.starts[block.lowerBound]
        return Edit([Edit.Change(NSRange(location: lines.starts[block.lowerBound], length: end - lines.starts[block.lowerBound]), "")], caret: caret)
    }

    /// Ajoute des images (liens `![](…)` déjà écrits) comme blocs : elles prennent une ligne vide, sinon elles se
    /// rangent après le bloc du curseur, sans le couper. La dernière est sélectionnée.
    public static func insertImages(_ links: [String], at p: Int, in a: Analysis) -> Edit {
        let lines = a.lines
        let ending = lineEnding(in: a)
        let joined = links.joined(separator: ending + ending)
        let l = lines.line(containing: p)
        let s = a.styles[l]
        let blank = lines.content(l).allSatisfy { $0 == " " || $0 == "\t" }
        if s.kind == .empty || (blank && lines.count == 1) {
            let r = NSRange(location: lines.starts[l], length: lines.contentEnds[l] - lines.starts[l])
            return Edit([Edit.Change(r, joined)], caret: r.location + (joined as NSString).length)
        }
        let last = s.isHidden ? l : a.blockLines(containing: l).upperBound
        let at = lines.contentEnds[last]
        var text = ending + ending + joined
        let caret = at + (text as NSString).length
        if last + 1 < lines.count, !lines.content(last + 1).allSatisfy({ $0 == " " || $0 == "\t" }) { text += ending }
        return Edit([Edit.Change(NSRange(location: at, length: 0), text)], caret: caret)
    }

    static func insert(_ s: String, at p: Int) -> Edit {
        Edit([Edit.Change(NSRange(location: p, length: 0), s)], caret: p + (s as NSString).length)
    }

    /// `/equation` : insère un bloc `$$` vide sur une ligne vide ou après le bloc en cours.
    public static func insertBlockEquation(at p: Int, in a: Analysis) -> Edit {
        let lines = a.lines
        let ending = lineEnding(in: a)
        let block = "$$" + ending + "$$"
        let l = lines.line(containing: p)
        let s = a.styles[l]
        let blank = lines.content(l).allSatisfy { $0 == " " || $0 == "\t" }
        if s.kind == .empty || (blank && lines.count == 1) {
            let r = NSRange(location: lines.starts[l], length: lines.contentEnds[l] - lines.starts[l])
            return Edit([Edit.Change(r, block)], caret: r.location)
        }
        let last = s.isHidden ? l : a.blockLines(containing: l).upperBound
        let at = lines.contentEnds[last]
        var text = ending + ending + block
        let caret = at + (ending as NSString).length * 2
        if last + 1 < lines.count, !lines.content(last + 1).allSatisfy({ $0 == " " || $0 == "\t" }) { text += ending }
        return Edit([Edit.Change(NSRange(location: at, length: 0), text)], caret: caret)
    }

    /// Modifie ou supprime une équation (source vidée : l'équation disparaît).
    public static func updateEquation(_ item: EquationItem, latex: String, in a: Analysis) -> Edit {
        let trimmed = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if let blockLines = item.blockLines {
                return deleteBlock(line: blockLines.lowerBound, in: a)
            } else {
                return Edit([Edit.Change(item.range, "")], caret: item.range.location)
            }
        }
        if item.isBlock {
            let ending = lineEnding(in: a)
            let replacement = "$$" + ending + trimmed + ending + "$$"
            let caret = item.range.location + 2 + (ending as NSString).length + (trimmed as NSString).length
            return Edit([Edit.Change(item.range, replacement)], caret: caret)
        } else {
            let replacement = "$" + trimmed + "$"
            let caret = item.range.location + 1 + (trimmed as NSString).length
            return Edit([Edit.Change(item.range, replacement)], caret: caret)
        }
    }

    /// La ligne qui porte la puce de l'élément de liste où se trouve la ligne `l`.
    static func markerLine(for l: Int, in a: Analysis) -> Int? {
        var k = l
        while k >= 0 {
            let s = a.styles[k]
            if s.marker != nil, s.indent <= a.styles[l].indent { return k }
            if s.indent == 0 { return nil }
            k -= 1
        }
        return nil
    }

    /// Le début caché d'un nouvel élément après celui de la ligne `l` : même indentation, même puce, numéro
    /// suivant, case vide pour une tâche.
    static func nextItemPrefix(line l: Int, in a: Analysis) -> String {
        let s = a.styles[l]
        let prefix = (a.lines.content(l) as NSString).substring(to: min(s.prefix, (a.lines.content(l) as NSString).length))
        guard let regex = try? NSRegularExpression(pattern: #"^((?:\s*>\s?)*\s*)([-*+]|(\d+)([.)]))(\s+)(\[[ xX]\]\s+)?(?:#+\s*)?$"#),
              let m = regex.firstMatch(in: prefix, range: NSRange(location: 0, length: (prefix as NSString).length)) else {
            return prefix
        }
        let ns = prefix as NSString
        func group(_ i: Int) -> String { m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i)) }
        var marker = group(2)
        if let n = Int(group(3)) { marker = "\(n + 1)" + group(4) }
        let task = group(6).isEmpty ? "" : "[ ] "
        return group(1) + marker + group(5) + task
    }

    /// Couper un gras (un lien…) en deux : les symboles à refermer avant la coupure et à rouvrir après.
    static func splitMarks(at p: Int, in a: Analysis) -> (closers: String, openers: String) {
        let around = a.elements
            .filter { $0.content.location < p && p < $0.content.upperBound }
            .sorted { $0.whole.location < $1.whole.location }
        guard !around.isEmpty else { return ("", "") }
        let s = a.string
        let closers = around.reversed().map { s.substring(with: $0.closer) }.joined()
        let openers = around.map { s.substring(with: $0.opener) }.joined()
        return (closers, openers)
    }

    /// La fin de ligne du document (`\r\n` si c'est celle du texte), pour ne pas mélanger les deux.
    public static func lineEnding(in a: Analysis) -> String {
        let lines = a.lines
        for l in 0..<lines.count where lines.hasTerminator(l) {
            return lines.nextStarts[l] - lines.contentEnds[l] == 2 ? "\r\n" : "\n"
        }
        return "\n"
    }

    static func containsNewline(_ s: NSString, _ r: NSRange) -> Bool {
        s.rangeOfCharacter(from: .newlines, options: [], range: r).location != NSNotFound
    }
}
