import AppKit
import SuperDownCore

/// La zone de texte : un `NSTextView` TextKit 2 dont le curseur saute les symboles cachés, et dont Retour
/// arrière, Suppr et Entrée suivent les règles de Notion (`EditRules`).
public final class MarkdownTextView: NSTextView {
    /// Une tentative de frappe dans une page non modifiable.
    public var onReadOnlyInput: (() -> Void)?
    weak var controller: EditorController?
    /// Pendant un déplacement répété, la normalisation du curseur attend la fin.
    private var suspendSnapping = false

    private var isMarkdownFormatted: Bool {
        guard let c = controller else { return false }
        return c.documentKind.isMarkdown && !c.isRaw
    }

    private var hiddenMap: HiddenMap? {
        guard let c = controller, isMarkdownFormatted, c.analysis.lines.length == (string as NSString).length else { return nil }
        return c.analysis.hidden
    }

    // MARK: Sélection

    public override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        // Toute autre sélection (clic, frappe, recherche) oublie le bout fixe et la colonne retenus par les flèches.
        if !suspendSnapping, !keepingArrowMemory { arrowMemory = nil }
        // Gros document en cours de mise en forme : l'endroit choisi (recherche, saut) d'abord.
        if let c = controller, c.isStylingPending, let r = ranges.first?.rangeValue {
            c.styleText(around: r.location)
        }
        if !suspendSnapping, let c = controller, isMarkdownFormatted, let r = ranges.first?.rangeValue, r.length > 0 {
            c.openToggles(containing: r)
        }
        guard !suspendSnapping, let map = hiddenMap else {
            super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
            return
        }
        let snapped = ranges.map { NSValue(range: map.snap(controller?.imageSelection($0.rangeValue) ?? $0.rangeValue)) }
        super.setSelectedRanges(snapped, affinity: affinity, stillSelecting: stillSelecting)
    }

    /// Répète un déplacement du système tant qu'il ne fait que traverser des caractères cachés.
    private func repeating(_ step: () -> Void) {
        guard let map = hiddenMap else {
            step()
            return
        }
        func key(_ r: NSRange) -> (Int, Int) { (map.visibleIndex(r.location), map.visibleIndex(r.upperBound)) }
        let start = key(selectedRange())
        suspendSnapping = true
        var last = selectedRange()
        for _ in 0..<64 {
            step()
            let now = selectedRange()
            if now == last || key(now) != start { break }
            last = now
        }
        suspendSnapping = false
        setSelectedRange(selectedRange())
    }

    /// Ce que les flèches ont laissé : la sélection posée, son bout fixe (aucun pour un curseur seul) et, après ↑ ou
    /// ↓, la position horizontale visée (dans la zone de texte). Tant que la sélection n'a pas changé autrement :
    /// les flèches avec ⇧ gardent le même bout fixe (AppKit l'oublie dès qu'on pose la sélection soi-même, ce
    /// qu'impose le saut du texte caché ; Q188), et ↑ / ↓ visent la même colonne, comme dans TextEdit et Notion.
    private var arrowMemory: (selection: NSRange, anchor: Int?, x: CGFloat?)?
    private var keepingArrowMemory = false

    /// Où mène un pas de la navigation de TextKit pour un curseur seul posé en `p`, sans toucher à la sélection de la
    /// vue (la poser en chemin prévenait l'éditeur à chaque pas : barre de mise en forme fermée puis rouverte).
    private func step(from p: Int, affinity: NSTextSelection.Affinity, _ direction: NSTextSelectionNavigation.Direction,
                      _ unit: NSTextSelectionNavigation.Destination) -> (Int, NSTextSelection.Affinity)? {
        guard let lm = textLayoutManager, let cs = lm.textContentManager,
              let loc = cs.location(cs.documentRange.location, offsetBy: p) else { return nil }
        let caret = NSTextSelection(loc, affinity: affinity)
        guard let d = lm.textSelectionNavigation.destinationSelection(for: caret, direction: direction, destination: unit,
                                                                      extending: false, confined: false),
              let r = d.textRanges.first else { return nil }
        return (cs.offset(from: cs.documentRange.location, to: r.location), d.affinity)
    }

    private var caretAffinity: NSTextSelection.Affinity { selectionAffinity == .upstream ? .upstream : .downstream }

    /// Le curseur seul parti de `p` après un pas de côté (caractère, mot, bout de ligne), répété tant qu'il ne
    /// traverse que du texte caché.
    private func horizontalTarget(from p: Int, _ direction: NSTextSelectionNavigation.Direction,
                                  _ unit: NSTextSelectionNavigation.Destination) -> Int {
        guard let map = hiddenMap else { return p }
        let k = map.visibleIndex(p)
        var q = p
        var affinity = caretAffinity
        for _ in 0..<64 {
            guard let (n, a) = step(from: q, affinity: affinity, direction, unit), n != q else { break }
            q = n
            affinity = a
            if map.visibleIndex(q) != k { break }
        }
        return q
    }

    /// Le curseur seul parti de `p` après ↑ ou ↓. TextKit voit une ligne (haute de 0,01 pt) dans chaque ligne cachée
    /// (ligne vide entre deux blocs, clôture d'un bloc de code, contenu replié, en-tête YAML) et s'y arrête ; ramené
    /// ensuite hors du caché, le curseur revenait à son point de départ en montant et perdait sa colonne en descendant
    /// (issue #25). Le pas est donc répété tant que le curseur tombe sur une ligne cachée, puis le curseur est posé à
    /// l'abscisse `goal` sur la ligne visible atteinte (sauf s'il n'a pas changé de ligne : le pas l'a mené au début ou
    /// à la fin du texte).
    private func verticalTarget(from p: Int, up: Bool, goal: CGFloat?) -> Int {
        guard let a = controller?.analysis, a.lines.length > 0 else { return p }
        func onHiddenLine(_ q: Int) -> Bool {
            let l = a.lines.line(containing: min(q, a.lines.length - 1))
            return a.styles.indices.contains(l) && a.styles[l].kind == .hidden
                && !(q == a.lines.length && a.lines.hasTerminator(l))
        }
        var q = p
        var affinity = caretAffinity
        for _ in 0..<1024 {
            guard let (n, af) = step(from: q, affinity: affinity, up ? .up : .down, .character), n != q else { break }
            q = n
            affinity = af
            if !onHiddenLine(q) { break }
        }
        guard let goal, let landed = caretRect(at: q), let before = caretRect(at: p),
              abs(landed.midY - before.midY) > 0.5 else { return q }
        return characterIndexForInsertion(at: NSPoint(x: goal, y: landed.midY))
    }

    /// Une flèche avec ⇧ en page mise en forme : le bout qui bouge va où irait le curseur seul (`target`, qui reçoit
    /// l'abscisse visée), le bout fixe reste. Une sélection venue d'ailleurs (souris, recherche) : seul AppKit sait
    /// lequel de ses bouts est fixe ; son propre pas (`system`) ne sert qu'à l'apprendre.
    private func extendSelection(vertical: Bool, system: () -> Void, target: (_ from: Int, _ goal: CGFloat?) -> Int) {
        guard hiddenMap != nil else {
            system()
            return
        }
        let start = selectedRange()
        let memory = arrowMemory.flatMap { $0.selection == start ? $0 : nil }
        let anchor: Int
        if start.length == 0 {
            anchor = start.location
        } else if let fixed = memory?.anchor {
            anchor = fixed
        } else {
            suspendSnapping = true
            system()
            suspendSnapping = false
            let now = selectedRange()
            anchor = now.upperBound == start.upperBound && now.location != start.location ? start.upperBound : start.location
        }
        let from = start.length > 0 && anchor == start.location ? start.upperBound : start.location
        let goal = vertical ? (memory?.x ?? caretRect(at: from)?.minX) : nil
        select(anchor: anchor, to: target(from, goal), x: goal)
    }

    /// ↑ ou ↓ sans ⇧ en page mise en forme (sur une sélection, le curseur part de son début ou de sa fin, comme dans
    /// TextEdit).
    private func moveVertically(up: Bool) {
        guard hiddenMap != nil else {
            up ? super.moveUp(nil) : super.moveDown(nil)
            return
        }
        let start = selectedRange()
        let memory = arrowMemory.flatMap { $0.selection == start ? $0 : nil }
        let from = start.length == 0 ? start.location : (up ? start.location : start.upperBound)
        let goal = memory?.x ?? caretRect(at: from)?.minX
        select(anchor: nil, to: verticalTarget(from: from, up: up, goal: goal), x: goal)
    }

    /// Pose la sélection de `anchor` à `q` (le curseur seul en `q` sans bout fixe), et retient ce qu'il faut pour la
    /// flèche suivante.
    private func select(anchor: Int?, to q: Int, x: CGFloat?) {
        let r = anchor.map { NSRange(location: min($0, q), length: abs(q - $0)) } ?? NSRange(location: q, length: 0)
        keepingArrowMemory = true
        setSelectedRange(r)
        keepingArrowMemory = false
        let now = selectedRange()
        let fixed = anchor.flatMap { now.length == 0 ? nil : ($0 <= q ? now.location : now.upperBound) }
        arrowMemory = (now, fixed, x)
    }

    /// Le cadre du curseur posé en `p` (dans la zone de texte), une fois la ligne mise en page.
    private func caretRect(at p: Int) -> NSRect? {
        guard let lm = textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage,
              let loc = cs.location(cs.documentRange.location, offsetBy: p) else { return nil }
        let range = NSTextRange(location: loc)
        lm.ensureLayout(for: range)
        var rect: NSRect?
        lm.enumerateTextSegments(in: range, type: .selection, options: []) { _, frame, _, _ in
            rect = frame
            return false
        }
        let origin = textContainerOrigin
        return rect?.offsetBy(dx: origin.x, dy: origin.y)
    }

    public override func moveUp(_ sender: Any?) { moveVertically(up: true) }
    public override func moveDown(_ sender: Any?) { moveVertically(up: false) }
    public override func moveUpAndModifySelection(_ sender: Any?) {
        extendSelection(vertical: true, system: { super.moveUpAndModifySelection(sender) }) { verticalTarget(from: $0, up: true, goal: $1) }
    }
    public override func moveDownAndModifySelection(_ sender: Any?) {
        extendSelection(vertical: true, system: { super.moveDownAndModifySelection(sender) }) { verticalTarget(from: $0, up: false, goal: $1) }
    }

    public override func moveRight(_ sender: Any?) { repeating { super.moveRight(sender) } }
    public override func moveLeft(_ sender: Any?) { repeating { super.moveLeft(sender) } }
    public override func moveForward(_ sender: Any?) { repeating { super.moveForward(sender) } }
    public override func moveBackward(_ sender: Any?) { repeating { super.moveBackward(sender) } }
    public override func moveWordRight(_ sender: Any?) { repeating { super.moveWordRight(sender) } }
    public override func moveWordLeft(_ sender: Any?) { repeating { super.moveWordLeft(sender) } }
    public override func moveWordForward(_ sender: Any?) { repeating { super.moveWordForward(sender) } }
    public override func moveWordBackward(_ sender: Any?) { repeating { super.moveWordBackward(sender) } }

    // ⇧←, ⇧→, ⇧⌥←, ⇧⌥→, ⇧⌘←, ⇧⌘→ (et leurs variantes logiques) : même bout fixe d'un appui à l'autre (Q188).
    public override func moveRightAndModifySelection(_ sender: Any?) {
        extendSelection(vertical: false, system: { super.moveRightAndModifySelection(sender) }) { from, _ in horizontalTarget(from: from, .right, .character) }
    }
    public override func moveLeftAndModifySelection(_ sender: Any?) {
        extendSelection(vertical: false, system: { super.moveLeftAndModifySelection(sender) }) { from, _ in horizontalTarget(from: from, .left, .character) }
    }
    public override func moveForwardAndModifySelection(_ sender: Any?) {
        extendSelection(vertical: false, system: { super.moveForwardAndModifySelection(sender) }) { from, _ in horizontalTarget(from: from, .forward, .character) }
    }
    public override func moveBackwardAndModifySelection(_ sender: Any?) {
        extendSelection(vertical: false, system: { super.moveBackwardAndModifySelection(sender) }) { from, _ in horizontalTarget(from: from, .backward, .character) }
    }
    public override func moveWordRightAndModifySelection(_ sender: Any?) {
        extendSelection(vertical: false, system: { super.moveWordRightAndModifySelection(sender) }) { from, _ in horizontalTarget(from: from, .right, .word) }
    }
    public override func moveWordLeftAndModifySelection(_ sender: Any?) {
        extendSelection(vertical: false, system: { super.moveWordLeftAndModifySelection(sender) }) { from, _ in horizontalTarget(from: from, .left, .word) }
    }
    public override func moveWordForwardAndModifySelection(_ sender: Any?) {
        extendSelection(vertical: false, system: { super.moveWordForwardAndModifySelection(sender) }) { from, _ in horizontalTarget(from: from, .forward, .word) }
    }
    public override func moveWordBackwardAndModifySelection(_ sender: Any?) {
        extendSelection(vertical: false, system: { super.moveWordBackwardAndModifySelection(sender) }) { from, _ in horizontalTarget(from: from, .backward, .word) }
    }
    public override func moveToLeftEndOfLineAndModifySelection(_ sender: Any?) {
        extendSelection(vertical: false, system: { super.moveToLeftEndOfLineAndModifySelection(sender) }) { from, _ in horizontalTarget(from: from, .left, .line) }
    }
    public override func moveToRightEndOfLineAndModifySelection(_ sender: Any?) {
        extendSelection(vertical: false, system: { super.moveToRightEndOfLineAndModifySelection(sender) }) { from, _ in horizontalTarget(from: from, .right, .line) }
    }
    public override func moveToBeginningOfLineAndModifySelection(_ sender: Any?) {
        extendSelection(vertical: false, system: { super.moveToBeginningOfLineAndModifySelection(sender) }) { from, _ in horizontalTarget(from: from, .backward, .line) }
    }
    public override func moveToEndOfLineAndModifySelection(_ sender: Any?) {
        extendSelection(vertical: false, system: { super.moveToEndOfLineAndModifySelection(sender) }) { from, _ in horizontalTarget(from: from, .forward, .line) }
    }

    // MARK: Effacer, Entrée

    public override func deleteBackward(_ sender: Any?) {
        guard let c = controller, isMarkdownFormatted, selectedRange().length == 0, !hasMarkedText() else {
            super.deleteBackward(sender)
            return
        }
        if let edit = EditRules.backspace(at: selectedRange().location, in: c.analysis) { c.apply(edit) }
    }

    public override func deleteForward(_ sender: Any?) {
        guard let c = controller, isMarkdownFormatted, selectedRange().length == 0, !hasMarkedText() else {
            super.deleteForward(sender)
            return
        }
        if let edit = EditRules.deleteForward(at: selectedRange().location, in: c.analysis) { c.apply(edit) }
    }

    public override func insertNewline(_ sender: Any?) {
        if let c = controller, c.documentKind.isCode, !hasMarkedText() {
            let r = selectedRange()
            let s = string
            let sep = Indentation.lineEnding(in: s)
            let indent = Indentation.leading(ofLineAt: r.location, in: s)
            super.insertText(sep + indent, replacementRange: r)
            return
        }
        guard let c = controller, isMarkdownFormatted, !hasMarkedText() else {
            super.insertNewline(sender)
            return
        }
        let soft = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
        var r = selectedRange()
        if r.length > 0 {
            c.apply(EditRules.replace(r, with: "", in: c.analysis))
            r = selectedRange()
        }
        c.apply(EditRules.newline(at: r.location, in: c.analysis, soft: soft))
    }

    public override func insertLineBreak(_ sender: Any?) {
        guard let c = controller, isMarkdownFormatted else {
            super.insertLineBreak(sender)
            return
        }
        c.apply(EditRules.newline(at: selectedRange().location, in: c.analysis, soft: true))
    }

    // MARK: Frappe et commandes

    public override func insertText(_ string: Any, replacementRange: NSRange) {
        guard isEditable else { onReadOnlyInput?(); return }
        let text = (string as? String) ?? (string as? NSAttributedString)?.string
        if hasMarkedText(), let text, finishWikiComposition(text, replacementRange: replacementRange) { return }
        if let c = controller, isMarkdownFormatted, !hasMarkedText(), let text, c.handleTyping(text, replacementRange: replacementRange) { return }
        super.insertText(string, replacementRange: replacementRange)
    }

    // MARK: Frappe composée (touche morte : ⌥E puis e → é) dans un lien `[[nom]]`

    /// Une frappe composée qui commence dans le texte d'un `[[nom]]` sans libellé : le lien est retenu, pour que sa
    /// cible ne change pas quand le texte marqué sera écrit. Juste après sa dernière lettre, elle s'écrit après le
    /// lien (choix Q12).
    public override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        var replacement = replacementRange
        if !hasMarkedText(), let c = controller, isMarkdownFormatted, c.analysis.lines.length == (self.string as NSString).length {
            let r = replacementRange.location == NSNotFound ? self.selectedRange() : replacementRange
            c.wikiComposition = nil
            if let link = EditRules.wikiLink(at: r.location, in: c.analysis), !link.hasLabel,
               r.location >= link.content.location, r.upperBound <= link.content.upperBound {
                if r.length == 0, r.location == link.content.upperBound {
                    replacement = NSRange(location: link.whole.upperBound, length: 0)
                } else {
                    c.wikiComposition = (link, r)
                }
            }
        }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacement)
    }

    /// La frappe composée s'arrête sans touche (clic ailleurs) : le texte marqué est gardé, la cible aussi.
    public override func unmarkText() {
        if hasMarkedText(), controller?.wikiComposition != nil,
           let marked = attributedString().attributedSubstring(from: markedRange()).string as String?,
           finishWikiComposition(marked, replacementRange: NSRange(location: NSNotFound, length: 0)) { return }
        super.unmarkText()
    }

    /// Fin d'une frappe composée retenue : le lien entier (texte marqué compris) devient `[[nom|texte]]` en une
    /// seule écriture, qui remplace le texte marqué. `false` : rien de retenu, la frappe suit son cours.
    private func finishWikiComposition(_ text: String, replacementRange: NSRange) -> Bool {
        guard let c = controller, let (link, r) = c.wikiComposition else { return false }
        c.wikiComposition = nil
        let marked = markedRange()
        guard replacementRange.location == NSNotFound || replacementRange == marked, marked.location == r.location,
              let done = EditRules.committingComposition(in: link, at: r, text: text) else { return false }
        let current = NSRange(location: link.whole.location, length: link.whole.length - r.length + marked.length)
        super.insertText(done.link, replacementRange: current)
        setSelectedRange(NSRange(location: done.caret, length: 0))
        return true
    }

    public override func insertTab(_ sender: Any?) {
        if let c = controller {
            if c.documentKind.isCode {
                let indent = Indentation.detect(in: string)
                super.insertText(indent.string, replacementRange: selectedRange())
                return
            }
            if isMarkdownFormatted, c.indent(outdent: false) { return }
        }
        super.insertTab(sender)
    }

    public override func insertBacktab(_ sender: Any?) {
        if let c = controller, isMarkdownFormatted, c.indent(outdent: true) { return }
        super.insertBacktab(sender)
    }

    public override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if !isEditable {
            let modifyingKey = [36, 48, 51, 76, 117].contains(Int(event.keyCode)) ||
                (event.characters?.unicodeScalars.contains(where: { !CharacterSet.controlCharacters.contains($0) && !($0.value >= 0xF700 && $0.value <= 0xF8FF) }) ?? false)
            if modifyingKey && !flags.contains(.command) && !flags.contains(.control) { onReadOnlyInput?() }
            else { super.keyDown(with: event) }
            return
        }
        if let c = controller, isMarkdownFormatted, flags == .command, event.keyCode == 36 || event.keyCode == 76, c.toggleAtCaret() { return }
        if let c = controller, isMarkdownFormatted, flags == [.command, .shift], event.keyCode == 126 {
            c.moveBlock(up: true)
            return
        }
        if let c = controller, isMarkdownFormatted, flags == [.command, .shift], event.keyCode == 125 {
            c.moveBlock(up: false)
            return
        }
        if let c = controller, isMarkdownFormatted, flags == [.command, .option], event.charactersIgnoringModifiers?.lowercased() == "t" {
            c.toggleAllFolds()
            return
        }
        if let c = controller, isMarkdownFormatted, flags == .shift, event.keyCode == 36 || event.keyCode == 76 {
            c.apply(EditRules.newline(at: selectedRange().location, in: c.analysis, soft: true))
            return
        }
        super.keyDown(with: event)
    }

    // MARK: Copie

    /// Copier, couper, glisser et les Services : en page mise en forme, le texte part sans les lignes vides cachées
    /// en trop (`CopiedText`, issue #23). En mode brut et dans les autres fichiers, la sélection exacte.
    public override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if let c = controller, isMarkdownFormatted, selectedRanges.count == 1,
           type == .string || type.rawValue == "NSStringPboardType" {
            let selection = selectedRange()
            let text = CopiedText.markdown(selection, in: c.analysis)
            if text != (string as NSString).substring(with: selection) { return pboard.setString(text, forType: type) }
        }
        return super.writeSelection(to: pboard, type: type)
    }

    // MARK: Collage (images, tableau, texte riche) et glisser

    public override func paste(_ sender: Any?) {
        if let c = controller, c.insertImages(from: .general) { return }
        // Une adresse collée sur une sélection en fait un lien (Q152) : avant le tableau et le collage riche.
        if let c = controller, c.pasteLink(from: .general) { return }
        if let c = controller, let s = NSPasteboard.general.string(forType: .string), c.pasteInTable(s) { return }
        if let c = controller, c.pasteRich(from: .general) { return }
        super.paste(sender)
    }

    /// Une zone de texte brut désactive Edit › Paste quand le presse-papiers n'a pas de texte : une image seule
    /// (capture d'écran) doit pourtant pouvoir se coller.
    func canPasteImages(from pb: NSPasteboard) -> Bool {
        guard let c = controller, isMarkdownFormatted, c.documentURL != nil || c.saveBeforeAddingImages != nil, isEditable else { return false }
        return !EditorController.imageSources(in: pb).isEmpty
    }

    public override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        var types = super.acceptableDragTypes
        for t in [NSPasteboard.PasteboardType.fileURL] + EditorController.imageDataTypes.map(\.0) where !types.contains(t) {
            types.append(t)
        }
        return types
    }

    private func dropsImages(_ sender: NSDraggingInfo) -> Bool {
        return canPasteImages(from: sender.draggingPasteboard)
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let op = super.draggingEntered(sender)
        return dropsImages(sender) ? .copy : op
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let op = super.draggingUpdated(sender)
        return dropsImages(sender) ? .copy : op
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard dropsImages(sender), let c = controller else { return super.performDragOperation(sender) }
        let point = convert(sender.draggingLocation, from: nil)
        setSelectedRange(NSRange(location: characterIndexForInsertion(at: point), length: 0))
        return c.insertImages(from: sender.draggingPasteboard)
    }

    public override func pasteAsPlainText(_ sender: Any?) {
        guard let c = controller, isMarkdownFormatted else { return super.pasteAsPlainText(sender) }
        c.pasteAsPlainText()
    }

    @objc public func toggleBoldMarkdown(_ sender: Any?) { controller?.toggle(.strong) }
    @objc public func toggleItalicMarkdown(_ sender: Any?) { controller?.toggle(.emphasis) }
    @objc public func toggleUnderlineMarkdown(_ sender: Any?) { controller?.toggle(.underline) }
    @objc public func toggleStrikethroughMarkdown(_ sender: Any?) { controller?.toggle(.strike) }
    /// Format › Highlight (⇧⌘H) : `==texte==` (Q152 5/11).
    @objc public func toggleHighlightMarkdown(_ sender: Any?) { controller?.toggle(.highlight) }
    @objc public func toggleCodeMarkdown(_ sender: Any?) { controller?.toggle(.code) }
    @objc public func editLinkMarkdown(_ sender: Any?) { controller?.editLink() }
    @objc public func duplicateBlock(_ sender: Any?) { controller?.duplicateBlock() }
    @objc public func moveBlockUp(_ sender: Any?) { controller?.moveBlock(up: true) }
    @objc public func moveBlockDown(_ sender: Any?) { controller?.moveBlock(up: false) }
    @objc public func toggleAllFolds(_ sender: Any?) { controller?.toggleAllFolds() }

    /// ⌘⌥0 à ⌘⌥8 : l'étiquette du menu donne le type (ordre de `BlockType.menuOrder`).
    @objc public func setBlockTypeMarkdown(_ sender: Any?) {
        guard let tag = (sender as? NSMenuItem)?.tag, BlockType.menuOrder.indices.contains(tag) else { return }
        controller?.setBlockType(BlockType.menuOrder[tag])
    }

    public override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let markdownActions: [Selector] = [#selector(toggleBoldMarkdown(_:)), #selector(toggleItalicMarkdown(_:)),
            #selector(toggleUnderlineMarkdown(_:)), #selector(toggleStrikethroughMarkdown(_:)), #selector(toggleHighlightMarkdown(_:)),
            #selector(toggleCodeMarkdown(_:)),
            #selector(editLinkMarkdown(_:)), #selector(duplicateBlock(_:)), #selector(setBlockTypeMarkdown(_:)),
            #selector(moveBlockUp(_:)), #selector(moveBlockDown(_:)), #selector(toggleAllFolds(_:))]
        if let action = item.action, markdownActions.contains(action) { return isMarkdownFormatted }
        if item.action == #selector(paste(_:)), canPasteImages(from: .general) { return true }
        return super.validateMenuItem(item)
    }

    public override func becomeFirstResponder() -> Bool {
        defer { controller?.updatePlaceholder() }
        return super.becomeFirstResponder()
    }

    public override func resignFirstResponder() -> Bool {
        controller?.placeholderLabel.isHidden = true
        controller?.dismissSlashMenu()
        // Un clic dans une autre vue : la barre de mise en forme part (Q152, 4/11).
        controller?.formattingBar?.dismiss()
        return super.resignFirstResponder()
    }

    // MARK: Curseur

    /// AppKit ajoute son curseur à la zone de texte puis le replace lui-même (sélection, mise en page, frappe) : chacun
    /// de ses déplacements est suivi, pour le ramener à la hauteur du texte là où la ligne a de la marge
    /// (`textHeightInsertionRect`).
    public override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        guard subview is NSTextInsertionIndicator else { return }
        subview.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(insertionIndicatorMoved(_:)),
                                               name: NSView.frameDidChangeNotification, object: subview)
    }

    public override func willRemoveSubview(_ subview: NSView) {
        if subview is NSTextInsertionIndicator {
            NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: subview)
        }
        super.willRemoveSubview(subview)
    }

    @objc private func insertionIndicatorMoved(_ notification: Notification) {
        guard let indicator = notification.object as? NSView,
              let frame = controller?.textHeightInsertionRect(for: indicator.frame) else { return }
        indicator.frame = frame
    }

    // MARK: Souris

    private var hoverArea: NSTrackingArea?

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        controller?.updateTableHover(at: convert(event.locationInWindow, from: nil))
        controller?.updateBlockHover(at: convert(event.locationInWindow, from: nil))
        controller?.updateCodeBlockHover(at: convert(event.locationInWindow, from: nil))
        controller?.updateImageHover(at: convert(event.locationInWindow, from: nil))
        // La zone de suivi du texte remet l'I à chaque mouvement : les curseurs des poignées (sous-vues, dont les
        // zones de curseur ne gagnent pas) se posent après lui.
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    public override func cursorUpdate(with event: NSEvent) {
        if updateCursor(at: convert(event.locationInWindow, from: nil)) == nil {
            super.cursorUpdate(with: event)
        }
    }

    /// Un curseur de poignée est posé : en la quittant pour le texte, aucune zone de curseur n'est franchie (poignées et
    /// texte sont dans la même vue), le I doit donc être rendu à la main.
    private var handleCursorShown = false

    /// Pose le curseur du point : celui d'une poignée, ou le I en la quittant. Rend celui posé (`nil` : rien posé).
    @discardableResult
    func updateCursor(at point: CGPoint) -> NSCursor? {
        if let cursor = cursor(at: point) {
            handleCursorShown = true
            cursor.set()
            return cursor
        }
        if handleCursorShown {
            handleCursorShown = false
            NSCursor.iBeam.set()
            return .iBeam
        }
        return nil
    }

    /// Le curseur voulu à ce point (zone de texte) : la main ouverte sur la poignée ⋮⋮, le doigt sur le « + » ; `nil`
    /// ailleurs, le texte garde son I. Rien tant qu'elles sont cachées ni pendant un glisser (la main fermée est posée
    /// alors). Ne lit que la position : se teste sans évènement.
    func cursor(at point: CGPoint) -> NSCursor? {
        guard let c = controller, c.blockDrag == nil else { return nil }
        if !c.blockHandle.isHidden, c.blockHandle.frame.contains(point) { return .openHand }
        if !c.blockAddButton.isHidden, c.blockAddButton.frame.contains(point) { return .pointingHand }
        if c.imageResize != nil || c.imageHandles.contains(where: { !$0.isHidden && $0.frame.contains(point) }) { return .resizeLeftRight }
        return nil
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        controller?.hideTableButtons()
        controller?.hideBlockHandles()
        controller?.hideCodeBlockHover()
        controller?.hideImageHover()
    }

    /// Clic droit dans une cellule : les commandes du tableau d'abord, puis le menu habituel. Sur une image en bloc :
    /// « Edit Alt Text… » d'abord.
    public override func menu(for event: NSEvent) -> NSMenu? {
        let base = super.menu(for: event)
        let point = convert(event.locationInWindow, from: nil)
        if let images = controller?.imageMenuItems(at: point), !images.isEmpty {
            let menu = base ?? NSMenu()
            if !menu.items.isEmpty { menu.insertItem(.separator(), at: 0) }
            for item in images.reversed() { menu.insertItem(item, at: 0) }
            return menu
        }
        let i = characterIndexForInsertion(at: point)
        guard let table = controller?.tableMenu(at: i) else { return base }
        if let base, !base.items.isEmpty {
            table.addItem(.separator())
            for item in base.items {
                base.removeItem(item)
                table.addItem(item)
            }
        }
        return table
    }

    /// Un glisser horizontal sur un tableau trop large le fait défiler (issue #9) ; sinon la page défile.
    public override func scrollWheel(with event: NSEvent) {
        if let c = controller, isMarkdownFormatted, c.scrollTable(with: event, at: convert(event.locationInWindow, from: nil)) { return }
        super.scrollWheel(with: event)
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let c = controller, isMarkdownFormatted, c.trackTableScrollbar(event, at: point) { return }
        if let c = controller, isMarkdownFormatted, c.toggleTask(at: point) { return }
        if event.modifierFlags.contains(.command), let c = controller, isMarkdownFormatted, let image = image(at: point) {
            c.open(image)
            return
        }
        // Double-clic sur une image en bloc : à 100 % dans sa fenêtre (Q178). Le premier clic l'a déjà sélectionnée.
        if !event.modifierFlags.contains(.command), let c = controller, isMarkdownFormatted,
           c.openImageOnDoubleClick(event, at: point) { return }
        if event.modifierFlags.contains(.command), let c = controller, isMarkdownFormatted, c.followFootnote(at: point) { return }
        if event.modifierFlags.contains(.command), let c = controller, isMarkdownFormatted, let name = wikiLink(at: point) {
            c.openWikiLink(name)
            return
        }
        if event.modifierFlags.contains(.command), let c = controller, let link = link(at: point) {
            c.openLink(link)
            return
        }
        if let c = controller, c.placeCaretBelowTrailingImage(at: point) { return }
        if let c = controller, c.slash != nil {
            let i = characterIndexForInsertion(at: point)
            if c.revertAddedBlock(to: i) { return }
        }
        if let c = controller, isMarkdownFormatted, let eq = c.equation(at: point) {
            c.editEquation(eq)
            return
        }
        if let c = controller, event.clickCount == 1, let i = c.tableCharacterIndex(at: point) {
            trackSelection(from: i, extending: event.modifierFlags.contains(.shift))
            return
        }
        super.mouseDown(with: event)
    }

    /// TextKit ne trouve pas la place du curseur au-delà de la largeur de la colonne : dans un tableau qui déborde
    /// (issue #9), elle est cherchée par l'éditeur.
    public override func characterIndexForInsertion(at point: NSPoint) -> Int {
        controller?.tableCharacterIndex(at: point) ?? super.characterIndexForInsertion(at: point)
    }

    /// Un clic (puis un glisser) dans un tableau qui déborde : le curseur, puis la sélection, suivent le pointeur.
    private func trackSelection(from i: Int, extending: Bool) {
        let current = selectedRange()
        let anchor = extending ? (i < current.location ? current.upperBound : current.location) : i
        func select(_ j: Int) {
            setSelectedRange(NSRange(location: min(anchor, j), length: abs(j - anchor)))
        }
        select(i)
        guard let window else { return }
        while let e = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), e.type == .leftMouseDragged {
            let p = convert(e.locationInWindow, from: nil)
            select(characterIndexForInsertion(at: p))
            autoscroll(with: e)
        }
    }

    /// L'image dans une phrase (étiquette) sous le pointeur.
    func image(at point: CGPoint) -> ImageLocation? {
        let i = characterIndexForInsertion(at: point)
        guard let storage = textStorage, i < storage.length,
              storage.attribute(.superDownImage, at: i, effectiveRange: nil) != nil else { return nil }
        return controller?.imageLocation(atCharacter: i)
    }

    /// Le nom du lien `[[nom]]` sous le pointeur (ouvert même s'il est grisé : la page a pu être créée depuis).
    func wikiLink(at point: CGPoint) -> String? {
        let i = characterIndexForInsertion(at: point)
        guard let storage = textStorage else { return nil }
        // La place du curseur la plus proche : avant ou après le caractère cliqué.
        for j in [i, i - 1] where j >= 0 && j < storage.length {
            if let name = storage.attribute(.superDownWikiLink, at: j, effectiveRange: nil) as? String { return name }
        }
        return nil
    }

    /// L'adresse du lien `[texte](adresse)` sous le pointeur, telle qu'écrite (`LinkPolicy` la lit).
    func link(at point: CGPoint) -> String? {
        let i = characterIndexForInsertion(at: point)
        guard let storage = textStorage, i < storage.length else { return nil }
        return storage.attribute(.superDownLink, at: i, effectiveRange: nil) as? String
    }

    // MARK: Colonne de texte centrée, comme Notion

    /// Marge au-dessus (et au-dessous) du texte : place du titre de la page dans une fenêtre de Space.
    public var verticalInset: CGFloat = 40 {
        didSet { setFrameSize(frame.size) }
    }
    /// Appelé quand la colonne de texte change de place (pour aligner le titre de la page).
    public var onLayout: (() -> Void)?
    /// Place réservée sous le texte, en plus de `verticalInset` (liens entrants d'une page de Space, Q143). NSTextView
    /// n'a qu'une marge pour le haut et le bas : elle vaut `verticalInset + bottomAccessoryHeight / 2`, et le texte
    /// commence toujours à `verticalInset` (`textContainerOrigin`) ; le bas gagne donc `bottomAccessoryHeight`.
    public var bottomAccessoryHeight: CGFloat = 0 {
        didSet { if bottomAccessoryHeight != oldValue { setFrameSize(frame.size) } }
    }
    /// Appelé après chaque mise en page du texte visible (la fin du texte a pu bouger sans que le cadre change).
    public var onTextLayout: (() -> Void)?

    /// La place que prend la barre de défilement classique (barres toujours visibles) quand elle est affichée, sinon 0.
    /// La colonne se calcule sur la largeur avec cette place : elle ne dépend plus de l'apparition de la barre, qui
    /// faisait rétrécir la colonne, donc les images et le contenu, donc disparaître la barre, en boucle.
    private var legacyScrollerWidth: CGFloat {
        guard let scroll = enclosingScrollView, scroll.scrollerStyle == .legacy, scroll.hasVerticalScroller,
              let scroller = scroll.verticalScroller, !scroller.isHidden else { return 0 }
        return scroller.frame.width
    }

    /// Le coin du conteneur de texte : la marge intérieure, toujours. NSTextView le décale de ce qui dépasse à gauche
    /// du conteneur ; les lignes d'un tableau défilé ont un cadre décalé vers la gauche (issue #9), et toute la page
    /// partait à droite d'autant (mesuré).
    public override var textContainerOrigin: NSPoint {
        NSPoint(x: textContainerInset.width, y: textContainerInset.height - bottomAccessoryHeight / 2)
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let maxWidth = controller?.theme.maxTextWidth ?? 720
        let bar = legacyScrollerWidth
        // Colonne de 720 pt au plus, 48 pt de marge au moins de chaque côté, calculées sur la largeur avec la barre.
        // Avec la barre, la marge n'est pas arrondie : la colonne garde exactement la même largeur que sans elle.
        let space = (newSize.width - min(maxWidth, newSize.width + bar - 96)) / 2
        let horizontal = bar > 0 ? space : space.rounded()
        let vertical = verticalInset + bottomAccessoryHeight / 2
        if textContainerInset.width != horizontal || textContainerInset.height != vertical {
            textContainerInset = NSSize(width: horizontal, height: vertical)
        }
        controller?.layoutWidthChanged()
        controller?.updatePlaceholder()
        onLayout?()
    }

    public override func scrollRangeToVisible(_ range: NSRange) {
        if let c = controller, c.isStylingPending { c.styleText(around: range.location) }
        super.scrollRangeToVisible(range)
    }

    /// Gros document en cours de mise en forme : TextKit demande ici les limites de la partie visible au début de
    /// chaque mise en page ; ce qui va s'afficher est mis en forme avant (`LazyStyling`).
    public override func viewportBounds(for controller: NSTextViewportLayoutController) -> CGRect {
        let bounds = super.viewportBounds(for: controller)
        self.controller?.styleViewport(bounds: bounds)
        return bounds
    }

    public override func textViewportLayoutControllerDidLayout(_ controller: NSTextViewportLayoutController) {
        super.textViewportLayoutControllerDidLayout(controller)
        self.controller?.styleViewportAfterLayout(controller)
        onTextLayout?()
    }

    /// Autre écran, autre échelle (Retina ↔ 1x) : les images sont décodées pour la nouvelle (Q180).
    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        controller?.backingScaleChanged()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { controller?.backingScaleChanged() }
    }

    public override func layout() {
        super.layout()
        controller?.updateImageViews()
        if controller?.hoveredImageLine != nil { controller?.updateImageHandles() }
        controller?.updatePlaceholder()
    }

    public override func accessibilityChildren() -> [Any]? {
        let base = super.accessibilityChildren() ?? []
        return base + subviews.filter { !$0.isHidden }
    }

    // MARK: Numéros de ligne (fichiers de code)

    public override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        drawLineNumbers(in: rect)
    }

    private func drawLineNumbers(in rect: NSRect) {
        guard let c = controller, c.documentKind.isCode else { return }
        let origin = textContainerOrigin
        guard rect.minX < origin.x else { return }

        let lineNumbers = c.visibleLineNumbers(in: rect)
        guard !lineNumbers.isEmpty else { return }

        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.tertiaryLabelColor
        ]
        let rightEdge = origin.x - 14

        for item in lineNumbers {
            let str = "\(item.line)" as NSString
            let size = str.size(withAttributes: attrs)
            let x = max(4, rightEdge - size.width)
            let y = item.y + 1
            str.draw(at: NSPoint(x: x, y: y), withAttributes: attrs)
        }
    }
}
