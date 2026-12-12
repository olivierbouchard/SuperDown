import AppKit
import SuperDownCore

/// Les gestes de l'éditeur au-delà de la frappe simple : raccourcis de frappe, mise en forme (⌘B…), type de
/// bloc (⌘⌥0…), Tab, dupliquer, coller sans mise en forme. Tous passent par `apply` (canal unique, ⌘Z).
extension EditorController {
    /// Une frappe en mode Notion. Rend `false` si l'éditeur doit faire une frappe ordinaire.
    func handleTyping(_ s: String, replacementRange: NSRange) -> Bool {
        var r = replacementRange.location == NSNotFound ? textView.selectedRange() : replacementRange
        if r.length > 0 {
            apply(EditRules.replace(r, with: "", in: analysis))
            r = textView.selectedRange()
        }
        // Sur une image (sélectionnée) : la frappe s'écrit dans un nouveau paragraphe dessous.
        if analysis.lines.length == storage.length, analysis.styles[analysis.lines.line(containing: r.location)].kind == .image {
            apply(EditRules.newline(at: r.location, in: analysis))
            textView.breakUndoCoalescing()
            r = textView.selectedRange()
        }
        var p = r.location
        if let sticky, sticky.normalized == p { p = sticky.actual }
        sticky = nil

        // Mise en forme demandée sans sélection (⌘B puis frappe) : le caractère est entouré, et la suite y entre.
        if !pendingStyles.isEmpty, s.count == 1 {
            let styles = pendingStyles
            pendingStyles = []
            let open = styles.compactMap { $0.marks?.open }.joined()
            let close = styles.reversed().compactMap { $0.marks?.close }.joined()
            // Un `=` collé aux `==` d'un surlignage en changerait les symboles : protégé lui aussi.
            let ch = s.first!
            let body = EditRules.escapedEverywhere.contains(ch) || (ch == "=" && styles.contains(.highlight)) ? "\\" + s : s
            let text = open + body + close
            let caret = p + (open as NSString).length + (body as NSString).length
            apply(Edit([Edit.Change(NSRange(location: p, length: 0), text)], caret: caret))
            return true
        }

        pagePickerArmed = s == "["
        if s == "/", slashMenuAllowed(at: p) {
            apply(Edit([Edit.Change(NSRange(location: p, length: 0), "/")], caret: p + 1))
            openSlashMenu(at: p)
            return true
        }

        if let edits = EditRules.typed(s, at: p, in: analysis) {
            for (i, e) in edits.enumerated() {
                if i > 0 { textView.breakUndoCoalescing() }
                apply(e)
            }
            if edits.count > 1 { textView.breakUndoCoalescing() }
            if let last = edits.last, last.caretAfterMarks {
                sticky = (analysis.hidden.normalize(last.caret), last.caret)
            }
            return true
        }
        if p != r.location {
            apply(Edit([Edit.Change(NSRange(location: p, length: 0), s)], caret: p + (s as NSString).length))
            return true
        }
        return false
    }

    // MARK: Mise en forme

    public func toggle(_ style: InlineStyle) {
        let r = textView.selectedRange()
        if r.length == 0 {
            // Déjà dans ce style : la frappe suivante en sort. Sinon elle y entrera.
            if let span = analysis.spans.first(where: { $0.style == style && $0.range.location < r.location && r.location <= $0.range.upperBound }),
               let e = analysis.elements.first(where: { $0.content == span.range }) {
                textView.setSelectedRange(NSRange(location: e.whole.upperBound, length: 0))
                sticky = (analysis.hidden.normalize(e.whole.upperBound), e.whole.upperBound)
            } else if let i = pendingStyles.firstIndex(of: style) {
                pendingStyles.remove(at: i)
            } else {
                pendingStyles.append(style)
            }
            return
        }
        if let edit = EditRules.toggleInline(style, selection: r, in: analysis) { apply(edit) }
    }

    public func setBlockType(_ type: BlockType) {
        let p = textView.selectedRange().location
        let l = analysis.lines.line(containing: p)
        guard !analysis.styles[l].isHidden, analysis.styles[l].kind != .image, analysis.styles[l].kind != .table else { return }
        apply(EditRules.setBlockType(type, line: l, caret: p, in: analysis))
    }

    public func duplicateBlock() {
        let p = textView.selectedRange().location
        apply(EditRules.duplicateBlock(line: analysis.lines.line(containing: p), caret: p, in: analysis))
    }

    public func deleteBlock() {
        let p = textView.selectedRange().location
        apply(EditRules.deleteBlock(line: analysis.lines.line(containing: p), in: analysis))
    }

    /// Tab / ⇧Tab : élément de liste, ou cellule de tableau. Rend `false` ailleurs (frappe ordinaire).
    func indent(outdent: Bool) -> Bool {
        let r = textView.selectedRange()
        let l = analysis.lines.line(containing: r.location)
        let s = analysis.styles[l]
        if s.kind == .table {
            if let e = EditRules.tableTab(at: r.location, backward: outdent, in: analysis) { apply(e) }
            return true
        }
        if s.marker != nil {
            if let e = EditRules.indent(line: l, outdent: outdent, caret: r.location, in: analysis) { apply(e) }
            return true
        }
        // Une tabulation en début de paragraphe en ferait un bloc de code : rien.
        return r.location == analysis.lines.starts[l] + s.prefix || outdent
    }

    /// ⌘↩ : coche ou décoche la tâche du curseur, ou ouvre / ferme le bloc repliable.
    func toggleTaskAtCaret() -> Bool {
        let p = textView.selectedRange().location
        let l = analysis.lines.line(containing: p)
        guard case .task(let checked) = analysis.styles[l].marker, let box = analysis.styles[l].taskBox else { return false }
        apply(Edit([Edit.Change(box, checked ? "[ ]" : "[x]")], caret: p))
        return true
    }

    public func toggleAtCaret() -> Bool {
        if toggleTaskAtCaret() { return true }
        let p = textView.selectedRange().location
        let l = analysis.lines.line(containing: p)
        guard let idx = analysis.toggles.lastIndex(where: { $0.startLine <= l && l <= $0.endLine }),
              toggleStates.indices.contains(idx) else { return false }
        toggleStates[idx].toggle()
        restyleAll()
        textView.setSelectedRange(analysis.hidden.snap(textView.selectedRange()))
        return true
    }

    /// ⌘⌥T : replie tous les blocs repliables si au moins un est ouvert, sinon les déplie tous.
    public func toggleAllFolds() {
        guard !isRaw, !analysis.toggles.isEmpty || !calloutFolds.isEmpty else { return }
        let target = !toggleStates.contains(true) && !calloutStates.contains(false)
        toggleStates = Array(repeating: target, count: analysis.toggles.count)
        calloutStates = Array(repeating: !target, count: calloutFolds.count)
        restyleAll()
        textView.setSelectedRange(analysis.hidden.snap(textView.selectedRange()))
    }

    /// ⌘⇧↑ / ⌘⇧↓ : déplace le bloc du curseur (ou les blocs de la sélection) d'un cran.
    public func moveBlock(up: Bool) {
        guard !isRaw, let edit = EditRules.moveBlock(selection: textView.selectedRange(), up: up, in: analysis) else { return }
        apply(edit)
    }

    func pasteAsPlainText() {
        guard let s = NSPasteboard.general.string(forType: .string) else { return }
        let selection = textView.selectedRange()
        let text = EditRules.escapeLiteral(s, replacing: selection, in: analysis)
        apply(EditRules.replace(selection, with: text, in: analysis))
    }

    // MARK: Texte fantôme

    /// « Type '/' for commands » sur la ligne vide du curseur ; le nom du bloc sur un titre ou un élément vide.
    func updatePlaceholder() {
        let label = placeholderLabel
        guard !isRaw, textView.window?.firstResponder === textView || textView.window == nil,
              textView.selectedRange().length == 0, analysis.lines.length == storage.length else {
            label.isHidden = true
            return
        }
        let p = textView.selectedRange().location
        let lines = analysis.lines
        let l = lines.line(containing: p)
        let s = analysis.styles[l]
        let start = lines.starts[l]
        // Sur le titre vide d'un encadré, le titre du type est dessiné (`CalloutStyle`).
        guard !s.isHidden, s.kind != .code, s.kind != .raw, s.kind != .rule, s.kind != .table, !s.calloutFirst,
              lines.contentEnds[l] - s.suffix == start + s.prefix else {
            label.isHidden = true
            return
        }
        var text: String
        switch s.kind {
        case .heading(let n): text = localized("Heading \(n)")
        default:
            switch s.marker {
            case .task: text = localized("To-do")
            case .bullet, .number: text = localized("List")
            case .toggle: text = localized("Empty toggle")
            default: text = s.quote > 0 ? localized("Empty quote") : localized("Type '/' for commands")
            }
        }
        guard let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage else {
            label.isHidden = true
            return
        }
        let loc = cs.location(cs.documentRange.location, offsetBy: p) ?? cs.documentRange.endLocation
        lm.ensureLayout(for: NSTextRange(location: loc))
        var lineFrame = NSRect.zero
        lm.enumerateTextSegments(in: NSTextRange(location: loc), type: .standard) { _, frame, _, _ in
            lineFrame = frame
            return false
        }
        let decoration = start < storage.length ? storage.attribute(.superDownBlock, at: start, effectiveRange: nil) as? BlockDecoration : nil
        let font: NSFont = start < storage.length ? (storage.attribute(.font, at: max(start, min(start + s.prefix, storage.length - 1)), effectiveRange: nil) as? NSFont ?? theme.body) : theme.body
        let usable = font.pointSize > 1 ? font : theme.body
        label.font = usable
        label.stringValue = text
        label.sizeToFit()
        if lineFrame.height <= 0 {
            lineFrame.size.height = usable.ascender - usable.descender + usable.leading
        }
        let origin = textView.textContainerOrigin
        let padding = textView.textContainer?.lineFragmentPadding ?? 0
        // Le texte commence juste après le curseur, sans passer dessous.
        label.setFrameOrigin(NSPoint(x: origin.x + padding + (decoration?.textStart ?? 0) + 3,
                                     y: origin.y + lineFrame.minY + (lineFrame.height - label.frame.height) / 2))
        label.isHidden = false
    }

    func localized(_ key: String) -> String { NSLocalizedString(key, bundle: .module, comment: "") }
}
