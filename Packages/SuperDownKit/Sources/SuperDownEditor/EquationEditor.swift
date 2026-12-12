import AppKit
import SwiftMath
import SuperDownCore

/// Gestionnaire de la bulle d'édition d'une équation LaTeX (source + aperçu en direct).
public final class EquationEditorTarget: NSObject, NSTextFieldDelegate, NSPopoverDelegate {
    nonisolated(unsafe) static var key = 0

    public let initialLatex: String
    public let onCommit: (String) -> Void
    public let onCancel: () -> Void

    public weak var popover: NSPopover?
    public weak var field: NSTextField?
    public weak var previewView: EquationPreviewView?
    public weak var controller: EditorController?

    public private(set) var committed = false
    public private(set) var cancelled = false

    public init(initialLatex: String,
                controller: EditorController?,
                onCommit: @escaping (String) -> Void,
                onCancel: @escaping () -> Void) {
        self.initialLatex = initialLatex
        self.controller = controller
        self.onCommit = onCommit
        self.onCancel = onCancel
    }

    public func controlTextDidChange(_ obj: Notification) {
        guard let f = field else { return }
        previewView?.latex = f.stringValue
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commit()
            popover?.performClose(nil)
            return true
        } else if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancel()
            popover?.performClose(nil)
            return true
        }
        return false
    }

    public func commit() {
        guard !committed, !cancelled else { return }
        committed = true
        let text = field?.stringValue ?? initialLatex
        onCommit(text)
    }

    public func cancel() {
        guard !committed, !cancelled else { return }
        cancelled = true
        onCancel()
    }

    public func popoverDidClose(_ notification: Notification) {
        if !cancelled && !committed {
            commit()
        }
        controller?.activeEquationPopover = nil
        controller?.activeEquationTarget = nil
    }
}

/// Aperçu en direct d'une équation LaTeX dans la petite bulle d'édition.
public final class EquationPreviewView: NSView {
    public var latex: String = "" {
        didSet {
            if latex != oldValue {
                needsDisplay = true
            }
        }
    }
    public var isBlock: Bool = false

    public override var isFlipped: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let bgPath = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
        NSColor.quaternaryLabelColor.withAlphaComponent(0.08).setFill()
        bgPath.fill()
        NSColor.separatorColor.withAlphaComponent(0.25).setStroke()
        bgPath.lineWidth = 1
        bgPath.stroke()

        let trimmed = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            let placeholder = NSAttributedString(
                string: NSLocalizedString("Preview", bundle: .module, comment: ""),
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11),
                    .foregroundColor: NSColor.tertiaryLabelColor
                ]
            )
            let pt = NSPoint(x: 10, y: max(4, (bounds.height - 14) / 2))
            placeholder.draw(at: pt)
            return
        }

        let fontSize: CGFloat = isBlock ? 18 : 15
        let mode: MTMathUILabelMode = isBlock ? .display : .text
        if let display = EquationStore.shared.display(latex: trimmed, mode: mode, fontSize: fontSize, color: .labelColor) {
            let x = isBlock ? max(10, (bounds.width - display.width) / 2) : 10
            let totalHeight = display.ascent + display.descent
            let y = max(display.ascent, (bounds.height - totalHeight) / 2 + display.ascent)
            EquationStore.shared.drawInCurrentContext(latex: trimmed, mode: mode, fontSize: fontSize, color: .labelColor,
                                                     at: CGPoint(x: x, y: y))
        } else {
            let attr: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
            let str = NSAttributedString(string: trimmed, attributes: attr)
            let rect = NSRect(x: 10, y: max(4, (bounds.height - 16) / 2), width: bounds.width - 20, height: 18)
            str.draw(in: rect)
        }
    }
}

extension EditorController {
    /// Clic ou raccourci : ouvre la bulle d'édition d'une équation existante.
    public func editEquation(_ item: EquationItem) {
        openEquationEditor(latex: item.latex, isBlock: item.isBlock, targetRange: item.range) { [weak self] newLatex in
            guard let self else { return }
            let edit = EditRules.updateEquation(item, latex: newLatex, in: self.analysis)
            self.textView.breakUndoCoalescing()
            self.apply(edit)
        } onCancel: {}
    }

    /// Menu « / » : `/equation` insère un bloc `$$` vide et ouvre la fenêtre.
    public func insertBlockEquation() {
        let caret = textView.selectedRange().location
        let edit = EditRules.insertBlockEquation(at: caret, in: analysis)
        textView.breakUndoCoalescing()
        apply(edit)

        let newCaret = textView.selectedRange().location
        let l = analysis.lines.line(containing: newCaret)
        guard let eq = analysis.equation(onLine: l) else { return }
        editEquation(eq)
    }

    /// Menu « / » : `/inline-equation` insère une équation dans le texte au curseur et ouvre la fenêtre.
    public func insertInlineEquation() {
        let selection = textView.selectedRange()
        let initialText = selection.length > 0 ? (storage.string as NSString).substring(with: selection) : ""
        let targetRange = selection
        openEquationEditor(latex: initialText, isBlock: false, targetRange: targetRange) { [weak self] newLatex in
            guard let self else { return }
            let trimmed = newLatex.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                if targetRange.length > 0 {
                    self.textView.breakUndoCoalescing()
                    self.apply(Edit([Edit.Change(targetRange, "")], caret: targetRange.location))
                }
                return
            }
            let replacement = "$" + trimmed + "$"
            let caret = targetRange.location + 1 + (trimmed as NSString).length
            self.textView.breakUndoCoalescing()
            self.apply(Edit([Edit.Change(targetRange, replacement)], caret: caret))
        } onCancel: {}
    }

    /// Ouvre la bulle d'édition d'équation au-dessus de `targetRange`.
    public func openEquationEditor(latex: String, isBlock: Bool, targetRange: NSRange,
                                   onCommit: @escaping (String) -> Void,
                                   onCancel: @escaping () -> Void) {
        activeEquationPopover?.performClose(nil)

        let field = NSTextField(string: latex)
        field.placeholderString = localized("Type a LaTeX equation…")
        field.frame = NSRect(x: 10, y: 10, width: 300, height: 24)

        let preview = EquationPreviewView(frame: NSRect(x: 10, y: 40, width: 300, height: 42))
        preview.isBlock = isBlock
        preview.latex = latex

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 92))
        container.addSubview(field)
        container.addSubview(preview)
        // Le curseur va dans le champ une fois la bulle à l'écran, comme dans les bulles des liens (essai n° 2).
        let content = FieldBubbleController(container, first: field)

        let popover = NSPopover()
        popover.contentViewController = content
        popover.behavior = .transient
        popover.animates = false

        let target = EquationEditorTarget(initialLatex: latex, controller: self, onCommit: onCommit, onCancel: onCancel)
        target.popover = popover
        target.field = field
        target.previewView = preview
        field.delegate = target
        popover.delegate = target

        activeEquationPopover = popover
        activeEquationTarget = target
        objc_setAssociatedObject(popover, &EquationEditorTarget.key, target, .OBJC_ASSOCIATION_RETAIN)

        var rect = textView.firstRect(forCharacterRange: targetRange, actualRange: nil)
        if textView.window == nil {
            let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                               styleMask: [.borderless], backing: .buffered, defer: false)
            win.contentView = scrollView
        }
        if let window = textView.window {
            rect = textView.convert(window.convertFromScreen(rect), from: nil)
            present(popover, at: rect, focusing: field)
        }
    }

    /// L'équation sous le point cliqué (dans le texte ou en bloc).
    public func equation(at point: CGPoint) -> EquationItem? {
        guard !isRaw, analysis.lines.length == storage.length else { return nil }
        let a = analysis
        guard !a.equations.isEmpty else { return nil }

        let i = textView.characterIndexForInsertion(at: point)
        guard i >= 0, i <= storage.length else { return nil }

        let l = a.lines.line(containing: min(max(0, i), max(0, a.lines.length - 1)))

        // 1. Équation en bloc : toute la ligne de l'équation
        if let blockEq = a.equation(onLine: l) {
            return blockEq
        }

        // 2. Équation dans le texte
        if i < storage.length, storage.attribute(.superDownEquation, at: i, effectiveRange: nil) != nil {
            return a.equations.first { !$0.isBlock && $0.range.contains(i) }
        }
        if i > 0, storage.attribute(.superDownEquation, at: i - 1, effectiveRange: nil) != nil {
            return a.equations.first { !$0.isBlock && $0.range.contains(i - 1) }
        }

        return nil
    }
}
