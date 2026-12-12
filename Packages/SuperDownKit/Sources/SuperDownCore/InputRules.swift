import Foundation

/// Ce qui se passe quand on tape un caractère en mode Notion.
///
/// - Un signe qui ferait une mise en forme (`*`, `_`, `` ` ``, `~`, `<`, `[`…) est enregistré protégé (`\*`) :
///   ce qu'on tape est du texte.
/// - Les raccourcis de Notion le transforment ensuite : `- `, `[] `, `1. `, `# `, `> `, `" ` en début de bloc,
///   `**texte**`, `*texte*`, `` `texte` ``, `~texte~`, `==texte==` dans le texte, `---` et ```` ``` ```` sur une ligne vide.
///   Le raccourci est une seconde modification : ⌘Z la défait et laisse les symboles en texte.
public extension EditRules {
    /// Les modifications à appliquer l'une après l'autre (chacune dans le texte laissé par la précédente), ou
    /// `nil` pour une frappe ordinaire.
    static func typed(_ s: String, at p: Int, in a: Analysis) -> [Edit]? {
        guard s.count == 1, let ch = s.first else { return nil }
        let lines = a.lines
        let l = lines.line(containing: p)
        let style = a.styles[l]
        guard style.kind != .code, style.kind != .raw, !style.isHidden else { return nil }
        let inCode = a.spans.contains(where: { $0.style == .code && $0.range.location <= p && p <= $0.range.upperBound })
        if style.kind == .table { return tableTyped(s, ch, at: p, inCode: inCode, in: a) }
        if a.equations.contains(where: { $0.latexRange.location <= p && p <= $0.latexRange.upperBound }) {
            return [Edit([Edit.Change(NSRange(location: p, length: 0), s)], caret: p + (s as NSString).length,
                         caretAfterMarks: true)]
        }
        if inCode { return nil }
        let contentStart = lines.starts[l] + style.prefix
        guard p >= contentStart else { return nil }
        let before = a.visibleCharacters(NSRange(location: contentStart, length: p - contentStart))
        var text = String(utf16CodeUnits: before.map(\.char), count: before.count)
        let ending = lineEnding(in: a)
        let blockStart = l == 0 || a.styles[l - 1].isHidden || a.styles[l - 1].kind == .empty
        let plainBlock = style.marker == nil && (style.kind == .text || style.kind == .empty)
        let atLineEnd = p == lines.contentEnds[l]

        func literal(_ r: NSRange, _ t: String) -> Edit {
            Edit([Edit.Change(r, t)], caret: r.location + (t as NSString).length)
        }
        var typedRange = NSRange(location: contentStart, length: p - contentStart)
        var startsBlock = plainBlock
        // `-`, `1.`, `#` ou `>` seuls sur leur ligne sont déjà un bloc vide pour markdown : le raccourci part de leur texte.
        if ch == " ", style.prefix > 0, p == contentStart, lines.contentEnds[l] == contentStart, style.indent <= 1 {
            if style.quote == 1, style.indent == 0, contentStart > lines.starts[l], a.string.character(at: contentStart - 1) == 0x3E {
                let raw = a.string.substring(with: NSRange(location: lines.starts[l], length: contentStart - lines.starts[l]))
                text = raw.trimmingCharacters(in: .whitespaces)
                typedRange = NSRange(location: lines.starts[l], length: contentStart - lines.starts[l])
                startsBlock = blockStart && text == ">"
            } else {
                let from = lines.starts[l] + a.quotePrefixLength(l)
                let raw = a.string.substring(with: NSRange(location: from, length: contentStart - from))
                text = raw.trimmingCharacters(in: .whitespaces)
                typedRange = NSRange(location: from, length: contentStart - from)
                startsBlock = !text.isEmpty
            }
        }

        // Raccourcis de début de bloc, à l'espace.
        if ch == " ", startsBlock, !text.isEmpty {
            if text == ">", blockStart, style.indent == 0 {
                let escaped = "\\> "
                let a1 = literal(typedRange, escaped)
                let at = typedRange.location
                let open = "<details>" + ending + "<summary>"
                let close = "</summary>" + ending + ending + "</details>"
                let a2 = Edit([Edit.Change(NSRange(location: at, length: (escaped as NSString).length), open + close)],
                              caret: at + (open as NSString).length)
                return [a1, a2]
            }
            var prefix: String?
            switch text {
            case "-", "*", "+": prefix = "- "
            case "[]", "[ ]": prefix = "- [ ] "
            case "[x]", "[X]": prefix = "- [x] "
            case "\"", "“": prefix = style.quote == 0 ? "> " : nil
            default:
                if text.allSatisfy({ $0 == "#" }), text.count <= 6 { prefix = text + " " }
                if text.range(of: #"^\d{1,3}[.)]$"#, options: .regularExpression) != nil { prefix = text + " " }
            }
            if let prefix {
                let escaped = escapeLiteral(text + " ")
                let a1 = literal(typedRange, escaped)
                let at = typedRange.location
                var changes = [Edit.Change(NSRange(location: at, length: (escaped as NSString).length), prefix)]
                var caret = at + (prefix as NSString).length
                // Sous une liste : la ligne vide cachée part dans la même modification, donc le même ⌘Z. Pas pour
                // une espace tapée dans un élément vide déjà écrit (`- ` suivi d'une espace).
                let spaced = p > lines.starts[l] && [0x20, 0x09].contains(a.string.character(at: p - 1))
                if !spaced, let blank = blankLineSplittingList(before: l, item: prefix, in: a) {
                    changes.append(Edit.Change(blank, ""))
                    caret -= blank.length
                }
                return [a1, Edit(changes, caret: caret)]
            }
            // `2024. ` en début de ligne serait une liste numérotée : le point est protégé.
            if text.range(of: #"^\d{4,9}[.)]$"#, options: .regularExpression) != nil {
                return [literal(typedRange, escapeLiteral(text + " "))]
            }
            return nil
        }

        // `---` sur une ligne vide : un séparateur, et un nouveau bloc dessous.
        if ch == "-", text == "--", plainBlock, blockStart, atLineEnd, style.quote == 0 {
            let escaped = "\\---"
            let a1 = literal(typedRange, escaped)
            let rule = "---" + ending + ending
            let a2 = Edit([Edit.Change(NSRange(location: contentStart, length: (escaped as NSString).length), rule)],
                          caret: contentStart + (rule as NSString).length)
            return [a1, a2]
        }

        // ```` ``` ```` sur une ligne vide : un bloc de code, le curseur dedans.
        if ch == "`", text == "``", plainBlock, blockStart, atLineEnd {
            let escaped = "\\`\\`\\`"
            let a1 = literal(typedRange, escaped)
            let fence = "```" + ending + ending + "```"
            let a2 = Edit([Edit.Change(NSRange(location: contentStart, length: (escaped as NSString).length), fence)],
                          caret: contentStart + 3 + (ending as NSString).length)
            return [a1, a2]
        }

        // N'examiner que la ligne saisie ; aucune normalisation du document existant.
        let lineStart = lines.starts[l]
        let lineRange = NSRange(location: lineStart, length: lines.contentEnds[l] - lineStart)
        let candidate = (a.string.substring(with: lineRange) as NSString)
            .replacingCharacters(in: NSRange(location: p - lineStart, length: 0), with: s)
        let parsed = Analyzer.analyze(candidate as NSString)
        if literalExemptRanges(candidate, in: parsed).contains(where: { NSLocationInRange(p - lineStart, $0) }) {
            return [Edit([Edit.Change(NSRange(location: p, length: 0), s)], caret: p + (s as NSString).length,
                         caretAfterMarks: true)]
        }
        // Le premier symbole reste brut tant qu'il ne fait rien. Le fermant garde deux étapes pour ⌘Z.
        if "*_`~=".contains(ch), let convert = inlineShortcut(ch, before: before, at: p, in: a) {
            return [literal(NSRange(location: p, length: 0), "\\" + s), convert]
        }
        let offset = p - lineStart
        if parsed.rawHidden.contains(where: { NSLocationInRange(offset, $0.range) }),
           escapedWhenFormatting.contains(ch) {
            return [literal(NSRange(location: p, length: 0), "\\" + s)]
        }
        return nil
    }

    /// La ligne vide à retirer quand la ligne `l` devient un élément (`item` : son début, `- `, `2. `…) et rejoint
    /// la liste juste au-dessus (issue #23) : une seule ligne vide, cachée, la sépare d'une liste de même sorte au
    /// sens de markdown (même puce, ou numéros avec le même signe). Une case à cocher (`[] `, écrite `- [ ] `) est
    /// une puce `-` : elle rejoint les cases à cocher et les puces `-` (Q186). Hors citation.
    static func blankLineSplittingList(before l: Int, item: String, in a: Analysis) -> NSRange? {
        let lines = a.lines
        func isBlank(_ k: Int) -> Bool { lines.content(k).allSatisfy { $0 == " " || $0 == "\t" } }
        // `-`, `*`, `+`, `.` ou `)` ; rien pour un début qui n'est pas celui d'un élément.
        func sort(_ line: String) -> Character? {
            let t = line.drop { $0 == " " || $0 == "\t" }
            let afterNumber = t.drop { $0.isASCII && $0.isNumber }
            let numbered = afterNumber.startIndex != t.startIndex
            guard let sign = afterNumber.first, (numbered ? ".)" : "-*+").contains(sign) else { return nil }
            return sign
        }
        guard let new = sort(item), a.styles[l].quote == 0, l >= 2, a.styles[l - 1].isHidden, isBlank(l - 1),
              !isBlank(l - 2), a.styles[l - 2].indent > 0 else { return nil }
        // Le dernier élément de premier niveau de la liste du dessus.
        var k = l - 2
        while k >= 0, a.styles[k].indent != 1 || a.styles[k].marker == nil { k -= 1 }
        guard k >= 0, sort(lines.content(k)) == new else { return nil }
        return NSRange(location: lines.starts[l - 1], length: lines.nextStarts[l - 1] - lines.starts[l - 1])
    }

    /// Le raccourci `**texte**` (et `*`, `_`, `` ` ``, `~`, `==`) : la seconde modification, dans le texte où le
    /// symbole tapé vient d'être inséré protégé (`\*` en `p`).
    static func inlineShortcut(_ ch: Character, before: [(char: unichar, at: Int)], at p: Int, in a: Analysis) -> Edit? {
        let c = ch.utf16.first!
        func isLiteral(_ i: Int) -> Bool { before[i].char == c }
        func markStart(_ i: Int) -> Int { before[i].at - (a.escapes.contains(before[i].at - 1) ? 1 : 0) }
        func isSpace(_ u: unichar) -> Bool { u == 0x20 || u == 0x09 }
        func isWordChar(_ u: unichar) -> Bool {
            guard let scalar = Unicode.Scalar(u) else { return true }
            return CharacterSet.alphanumerics.contains(scalar)
        }
        var k = 0
        while k < before.count, isLiteral(before.count - 1 - k) { k += 1 }
        let n = k + 1
        // `==` : exactement deux signes (`Highlights`).
        let allowed: ClosedRange<Int> = ch == "*" || ch == "~" ? 1...2 : ch == "=" ? 2...2 : 1...1
        guard allowed.contains(n) else { return nil }
        let closerStart = before.count - k
        guard closerStart > 0, !isSpace(before[closerStart - 1].char), !isLiteral(closerStart - 1) else { return nil }

        // Le symbole ouvrant le plus proche : même nombre de signes, en début de mot, suivi d'un caractère visible.
        var idx = closerStart - 1
        while idx >= 0 {
            guard isLiteral(idx) else {
                idx -= 1
                continue
            }
            let j1 = idx + 1
            var j0 = idx
            while j0 > 0, isLiteral(j0 - 1) { j0 -= 1 }
            if j1 < closerStart, j1 - j0 == n, !isSpace(before[j1].char), j0 == 0 || !isWordChar(before[j0 - 1].char) {
                let open = ch == "~" ? "~~" : String(repeating: String(ch), count: n)
                let openLength = (open as NSString).length
                let openerRange = NSRange(location: markStart(j0), length: before[j1 - 1].at + 1 - markStart(j0))
                let closerLocation = k > 0 ? markStart(closerStart) : p
                let closerRange = NSRange(location: closerLocation, length: p + 2 - closerLocation)
                var changes = [Edit.Change(openerRange, open), Edit.Change(closerRange, open)]
                var removedInside = 0
                if ch == "`" {
                    // Dans du code, `\` s'afficherait : les signes protégés du contenu sont libérés.
                    for i in j1..<closerStart where a.escapes.contains(before[i].at - 1) {
                        changes.append(Edit.Change(NSRange(location: before[i].at - 1, length: 1), ""))
                        removedInside += 1
                    }
                }
                let caret = closerRange.location - (openerRange.length - openLength) - removedInside + openLength
                return Edit(changes, caret: caret, caretAfterMarks: true)
            }
            idx = j0 - 1
        }
        return nil
    }
}
