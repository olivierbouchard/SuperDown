import AppKit
import SuperDownCore

/// La poignée ⋮⋮ dans la marge (décision 0.3.0, point 11) : glisser déplace le bloc, un clic ouvre son menu (Turn
/// into, Duplicate, Delete).
final class BlockHandleView: NSView {
    weak var controller: EditorController?
    /// Le point du clic (dans la zone de texte), et si le pointeur s'en est assez éloigné pour un glisser.
    private var downPoint: CGPoint?
    private var dragging = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        // Six points, comme Notion : deux colonnes de trois.
        NSColor.tertiaryLabelColor.setFill()
        let r: CGFloat = 1.5
        for column in 0..<2 {
            for row in 0..<3 {
                let c = CGPoint(x: bounds.midX + (column == 0 ? -3 : 3), y: bounds.midY + CGFloat(row - 1) * 5)
                NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)).fill()
            }
        }
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    private func point(_ event: NSEvent) -> CGPoint? {
        controller.map { $0.textView.convert(event.locationInWindow, from: nil) }
    }

    override func mouseDown(with event: NSEvent) {
        downPoint = point(event)
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let c = controller, let start = downPoint, let p = point(event) else { return }
        if !dragging {
            guard hypot(p.x - start.x, p.y - start.y) >= 4 else { return }
            dragging = true
            c.beginBlockDrag(at: start)
        }
        c.updateBlockDrag(at: p)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            downPoint = nil
            dragging = false
        }
        guard let c = controller, downPoint != nil, let p = point(event) else { return }
        if dragging { c.endBlockDrag(at: p) } else { c.openBlockMenu(at: p) }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let c = controller else { return false }
        c.openBlockMenu(at: CGPoint(x: frame.midX, y: frame.maxY))
        return true
    }
}

/// Le « + » dans la marge : un nouveau bloc dessous (au-dessus avec ⌥), menu « / » ouvert.
final class BlockAddButton: NSView {
    weak var controller: EditorController?
    private var pressed = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.tertiaryLabelColor.setStroke()
        let path = NSBezierPath()
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        path.move(to: CGPoint(x: c.x - 5, y: c.y))
        path.line(to: CGPoint(x: c.x + 5, y: c.y))
        path.move(to: CGPoint(x: c.x, y: c.y - 5))
        path.line(to: CGPoint(x: c.x, y: c.y + 5))
        path.lineWidth = 1.5
        path.lineCapStyle = .round
        path.stroke()
    }

    override func mouseDown(with event: NSEvent) { pressed = true }

    override func mouseUp(with event: NSEvent) {
        guard pressed else { return }
        pressed = false
        guard bounds.insetBy(dx: -4, dy: -4).contains(convert(event.locationInWindow, from: nil)) else { return }
        controller?.addBlock(above: event.modifierFlags.contains(.option))
    }

    override func accessibilityPerformPress() -> Bool {
        guard let c = controller else { return false }
        c.addBlock(above: false)
        return true
    }
}

/// Le trait bleu qui montre où le bloc glissé tombera.
final class DropIndicatorView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        wantsLayer = true
        layer?.cornerRadius = 1
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.7).cgColor
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// L'image fantôme du bloc glissé : prise une fois au début du glisser, à la taille d'écran, semi-transparente,
/// elle suit le pointeur. Un bloc très haut n'y montre que son haut, fondu en bas.
final class DragGhostView: NSView {
    /// L'image du bloc (`nil` hors d'un glisser : libérée au dépôt ou à l'annulation).
    private(set) var image: CGImage?
    /// Le bas de l'image est fondu (bloc plus haut que `EditorController.ghostMaxHeight`).
    private(set) var fades = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override var isFlipped: Bool { true }

    /// Montre cette image ; `fades` : fondu en bas.
    func show(_ image: CGImage, fades: Bool) {
        self.image = image
        self.fades = fades
        layer?.contents = image
        layer?.contentsGravity = .resize
        if fades {
            let mask = CAGradientLayer()
            mask.frame = bounds
            let fade = min(1, 48 / max(1, bounds.height))
            mask.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
            mask.locations = [0, NSNumber(value: Double(1 - fade)), 1]
            // Calque d'une vue retournée : y vers le bas, le fondu est en bas.
            mask.startPoint = CGPoint(x: 0.5, y: 0)
            mask.endPoint = CGPoint(x: 0.5, y: 1)
            layer?.mask = mask
        } else {
            layer?.mask = nil
        }
        isHidden = false
    }

    /// Libère l'image et se cache.
    func clear() {
        image = nil
        fades = false
        layer?.contents = nil
        layer?.mask = nil
        isHidden = true
    }
}

/// Le voile posé sur le bloc d'origine pendant le glisser : il reste à sa place, atténué, jusqu'au dépôt.
final class DragDimView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    /// Un voile de la couleur de la page : le bloc dessous garde `dimmedOpacity` de son contraste.
    override func updateLayer() {
        layer?.backgroundColor = EditorTheme.pageBackground.withAlphaComponent(1 - EditorController.dimmedOpacity).cgColor
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Un glisser de la poignée en cours : le bloc, les endroits possibles, le dernier point du pointeur.
struct BlockDragState {
    var block: HandleBlock
    var gaps: [DropGap]
    var point: CGPoint
    /// La longueur du texte au début du glisser (si elle change, l'analyse ne vaut plus pour ces endroits).
    var length: Int
    var timer: Timer?
    /// Où le pointeur a pris le bloc, par rapport au coin haut gauche de l'image fantôme.
    var grab = CGSize.zero
}

extension EditorController {
    var blockHandlesAllowed: Bool { documentKind.isMarkdown && !isRaw && analysis.lines.length == storage.length }

    /// Le cadre de la première ligne de texte de la ligne `l` (dans la zone de texte) : du début du texte au bord
    /// droit de la colonne. `nil` si elle n'est pas mise en page.
    func lineRect(_ l: Int) -> NSRect? {
        guard let (fragment, start) = lineFragment(l) else { return nil }
        let line = fragment.textLineFragments.first?.typographicBounds
            ?? CGRect(origin: .zero, size: fragment.layoutFragmentFrame.size)
        let origin = textView.textContainerOrigin
        let padding = textView.textContainer?.lineFragmentPadding ?? 0
        let d = storage.attribute(.superDownBlock, at: start, effectiveRange: nil) as? BlockDecoration
        let x = origin.x + padding + (d?.textStart ?? 0)
        let right = origin.x + padding + columnWidth
        return NSRect(x: x, y: origin.y + fragment.layoutFragmentFrame.minY + line.minY, width: max(0, right - x), height: line.height)
    }

    /// Le bas de la dernière ligne de texte de la ligne `l` (un paragraphe peut passer à la ligne).
    private func lineBottom(_ l: Int) -> CGFloat? {
        guard let (fragment, _) = lineFragment(l) else { return nil }
        let bottom = fragment.textLineFragments.last?.typographicBounds.maxY ?? fragment.layoutFragmentFrame.height
        return textView.textContainerOrigin.y + fragment.layoutFragmentFrame.minY + bottom
    }

    private func lineFragment(_ l: Int) -> (NSTextLayoutFragment, Int)? {
        guard blockHandlesAllowed, l >= 0, l < analysis.lines.count, !analysis.styles[l].isHidden,
              let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage else { return nil }
        let start = analysis.lines.starts[l]
        guard start < storage.length, let location = cs.location(cs.documentRange.location, offsetBy: start),
              let fragment = lm.textLayoutFragment(for: location) else { return nil }
        return (fragment, start)
    }

    /// La ligne dont le fragment couvre cette hauteur (dans la zone de texte).
    private func line(atY y: CGFloat) -> Int? {
        guard let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage else { return nil }
        let local = y - textView.textContainerOrigin.y
        guard let fragment = lm.textLayoutFragment(for: CGPoint(x: 1, y: local)),
              fragment.layoutFragmentFrame.minY <= local, local <= fragment.layoutFragmentFrame.maxY else { return nil }
        let offset = cs.offset(from: cs.documentRange.location, to: fragment.rangeInElement.location)
        guard offset <= analysis.lines.length else { return nil }
        return analysis.lines.line(containing: offset)
    }

    /// Le bord gauche de ce qui se dessine pour la ligne : puce, case ou triangle, barre de citation, fond de code.
    private func blockLeft(_ l: Int) -> CGFloat {
        let origin = textView.textContainerOrigin.x + (textView.textContainer?.lineFragmentPadding ?? 0)
        guard let d = storage.attribute(.superDownBlock, at: analysis.lines.starts[l], effectiveRange: nil) as? BlockDecoration
        else { return origin }
        if d.style.marker != nil { return origin + d.textStart - 26 }
        if d.style.quote > 0 { return origin + d.quoteStart }
        return origin + min(d.textStart, d.blockStart)
    }

    /// Le pointeur bouge sur la zone de texte : la poignée et le « + » du bloc survolé apparaissent à gauche.
    func updateBlockHover(at point: CGPoint) {
        guard blockDrag == nil else { return }
        guard blockHandlesAllowed, let l = line(atY: point.y), let block = EditRules.handleBlock(at: l, in: analysis),
              let r = lineRect(block.firstVisibleLine) else {
            hideBlockHandles()
            return
        }
        hoveredBlock = block
        let size = NSSize(width: 18, height: 22)
        // Sur une image (ligne haute), en face de son haut.
        let midY = r.height > 40 ? r.minY + 14 : r.midY
        let left = blockLeft(block.firstVisibleLine)
        blockHandle.frame = NSRect(x: left - 4 - size.width, y: midY - size.height / 2, width: size.width, height: size.height)
        blockAddButton.frame = NSRect(x: blockHandle.frame.minX - 2 - size.width, y: blockHandle.frame.minY,
                                      width: size.width, height: size.height)
        blockHandle.isHidden = false
        blockAddButton.isHidden = false
    }

    func hideBlockHandles() {
        blockAddButton.isHidden = true
        // Pendant un glisser, la poignée reste là (transparente) : une vue cachée ne reçoit plus le relâchement du
        // bouton (vu au banc), et le bloc ne serait jamais déposé.
        guard blockDrag == nil else { return }
        hoveredBlock = nil
        blockHandle.isHidden = true
        blockHandle.alphaValue = 1
    }

    // MARK: Le « + »

    /// Le « + » : nouvelle ligne dessous (au-dessus avec ⌥) qui contient « / », menu « / » ouvert.
    func addBlock(above: Bool) {
        guard blockHandlesAllowed, let block = hoveredBlock, block.lines.upperBound < analysis.lines.count else { return }
        let selection = textView.selectedRange()
        closeSlashMenu()
        textView.breakUndoCoalescing()
        let edit = EditRules.addBlock(beside: block, above: above, text: "/", in: analysis)
        apply(edit)
        hideBlockHandles()
        guard let change = edit.changes.first, edit.changes.count == 1 else { return }
        openSlashMenu(at: edit.caret - 1)
        addedBlock = (NSRange(location: change.range.location, length: (change.replacement as NSString).length),
                      change.replacement, selection)
    }

    /// Échap ou clic ailleurs sans rien taper : la ligne ajoutée disparaît, le texte redevient celui d'avant.
    @discardableResult
    func revertAddedBlock(to clickedCaret: Int? = nil) -> Bool {
        guard let added = addedBlock, let menu = slash,
              added.range.upperBound <= storage.length else { return false }
        let s = storage.string as NSString
        guard s.substring(with: added.range) == added.text,
              menu.location < s.length, s.character(at: menu.location) == 0x2F else { return false }
        let emptyAfterSlash = (menu.location + 1 >= s.length)
            || s.character(at: menu.location + 1) == 0x0A
            || s.character(at: menu.location + 1) == 0x0D
        guard emptyAfterSlash else { return false }
        let caret: Int
        if let clicked = clickedCaret {
            if clicked <= added.range.location {
                caret = clicked
            } else if clicked >= added.range.upperBound {
                caret = clicked - added.range.length
            } else {
                caret = added.range.location
            }
        } else {
            caret = min(added.selection.location, storage.length - added.range.length)
        }
        closeSlashMenu()
        apply(Edit([Edit.Change(added.range, "")], caret: max(0, min(caret, storage.length - added.range.length))))
        return true
    }

    // MARK: Le menu de la poignée

    /// Le menu du clic sur ⋮⋮, pour le bloc survolé.
    func blockMenu() -> NSMenu? {
        guard blockHandlesAllowed, let block = hoveredBlock, block.lines.upperBound < analysis.lines.count else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let turn = NSMenuItem(title: localized("Turn into"), action: nil, keyEquivalent: "")
        let types = NSMenu()
        types.autoenablesItems = false
        for item in SlashMenu.blocks where !item.searchOnly {
            guard case .block(let type) = item.action, type != .divider else { continue }
            types.addItem(MenuAction.item(localized(item.title)) { [weak self] in self?.turnBlock(block, into: type) })
        }
        turn.submenu = types
        let kind = analysis.styles[block.firstVisibleLine].kind
        turn.isEnabled = kind != .table && kind != .image && kind != .code && kind != .rule
        menu.addItem(turn)
        menu.addItem(.separator())
        menu.addItem(MenuAction.item(localized("Duplicate")) { [weak self] in self?.duplicate(block) })
        menu.addItem(MenuAction.item(localized("Delete")) { [weak self] in self?.delete(block) })
        return menu
    }

    /// Un clic sur ⋮⋮ : le menu, sous la poignée.
    func openBlockMenu(at point: CGPoint) {
        guard let menu = blockMenu() else { return }
        if let showBlockMenu {
            showBlockMenu(menu, point)
            return
        }
        menu.popUp(positioning: nil, at: NSPoint(x: blockHandle.frame.minX, y: blockHandle.frame.maxY), in: textView)
    }

    private func contentStart(_ block: HandleBlock) -> Int {
        analysis.lines.starts[block.firstVisibleLine] + analysis.styles[block.firstVisibleLine].prefix
    }

    private func turnBlock(_ block: HandleBlock, into type: BlockType) {
        guard blockHandlesAllowed, block.lines.upperBound < analysis.lines.count else { return }
        apply(EditRules.setBlockType(type, line: block.firstVisibleLine, caret: contentStart(block), in: analysis))
        hideBlockHandles()
    }

    private func duplicate(_ block: HandleBlock) {
        guard blockHandlesAllowed, block.lines.upperBound < analysis.lines.count else { return }
        apply(EditRules.duplicateBlock(line: block.firstVisibleLine, caret: contentStart(block), in: analysis))
        hideBlockHandles()
    }

    private func delete(_ block: HandleBlock) {
        guard blockHandlesAllowed, block.lines.upperBound < analysis.lines.count else { return }
        apply(EditRules.deleteBlock(line: block.firstVisibleLine, in: analysis))
        hideBlockHandles()
    }

    // MARK: Glisser la poignée

    /// La hauteur la plus grande de l'image fantôme (au-delà, seulement le haut du bloc, fondu en bas), son opacité,
    /// et l'opacité du bloc d'origine pendant le glisser.
    static let ghostMaxHeight: CGFloat = 300
    static let ghostOpacity: CGFloat = 0.5
    static let dimmedOpacity: CGFloat = 0.4

    /// Le cadre du bloc dans la zone de texte : de sa première à sa dernière ligne visible, du bord gauche de ce qui
    /// se dessine (puce, citation, fond de code) au bord droit de la colonne.
    func blockRect(_ block: HandleBlock) -> NSRect? {
        let visible = block.lines.filter { $0 < analysis.lines.count && !analysis.styles[$0].isHidden }
        guard let first = visible.first, let last = visible.last, let top = lineRect(first)?.minY,
              let bottom = lineBottom(last) else { return nil }
        let left = blockLeft(first)
        let right = textView.textContainerOrigin.x + (textView.textContainer?.lineFragmentPadding ?? 0) + columnWidth
        return NSRect(x: left, y: top, width: max(1, right - left), height: max(1, bottom - top))
    }

    /// L'image du haut du bloc (au plus `ghostMaxHeight`), prise à la taille d'écran ; `fades` si le bloc est plus haut.
    private func ghostImage(of rect: NSRect) -> (image: CGImage, fades: Bool)? {
        let shown = NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: min(rect.height, Self.ghostMaxHeight))
        guard let rep = textView.bitmapImageRepForCachingDisplay(in: shown) else { return nil }
        textView.cacheDisplay(in: shown, to: rep)
        guard let image = rep.cgImage else { return nil }
        return (image, rect.height > Self.ghostMaxHeight)
    }

    /// Commence à glisser le bloc survolé, pris au point `point` (le milieu de la poignée par défaut).
    func beginBlockDrag(at point: CGPoint? = nil) {
        guard blockDrag == nil, blockHandlesAllowed, let block = hoveredBlock else { return }
        closeSlashMenu()
        hideTableButtons()
        let gaps = EditRules.dropGaps(moving: block, in: analysis)
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.autoscrollStep() }
        }
        RunLoop.main.add(timer, forMode: .common)
        blockDrag = BlockDragState(block: block, gaps: gaps, point: .zero, length: storage.length, timer: timer)
        // L'image du bloc, prise avant que rien ne s'y pose ; elle colle à la main là où le bloc a été saisi.
        let start = point ?? CGPoint(x: blockHandle.frame.midX, y: blockHandle.frame.midY)
        if let rect = blockRect(block), let ghost = ghostImage(of: rect) {
            dragGhost.frame = NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: min(rect.height, Self.ghostMaxHeight))
            dragGhost.alphaValue = Self.ghostOpacity
            dragGhost.show(ghost.image, fades: ghost.fades)
            blockDrag?.grab = CGSize(width: start.x - rect.minX, height: start.y - rect.minY)
            dragDim.frame = rect
            dragDim.isHidden = false
        }
        blockHandle.alphaValue = 0
        blockAddButton.isHidden = true
        NSCursor.closedHand.set()
    }

    /// Le pointeur bouge pendant le glisser : le trait bleu se place à l'endroit le plus proche.
    func updateBlockDrag(at point: CGPoint) {
        guard let drag = blockDrag else { return }
        blockDrag?.point = point
        if dragGhost.image != nil {
            dragGhost.setFrameOrigin(NSPoint(x: point.x - drag.grab.width, y: point.y - drag.grab.height))
        }
        // Le bas d'un bloc pas encore mis en page n'est qu'une estimation de TextKit 2 : le voile se recale à chaque
        // mouvement (et pendant le défilement), quand la suite du bloc est mise en page.
        if !dragDim.isHidden, let rect = blockRect(drag.block), rect != dragDim.frame { dragDim.frame = rect }
        currentDropGap = dropGap(at: point)
        guard let gap = currentDropGap, let y = gapY(gap) else {
            dropIndicator.isHidden = true
            return
        }
        let x = gapX(gap.level)
        let right = textView.textContainerOrigin.x + (textView.textContainer?.lineFragmentPadding ?? 0) + columnWidth
        dropIndicator.frame = NSRect(x: x, y: y - 1, width: max(8, right - x), height: 2)
        dropIndicator.isHidden = false
    }

    /// Le bouton est relâché : le bloc est déposé à l'endroit le plus proche du point.
    func endBlockDrag(at point: CGPoint) {
        guard let drag = blockDrag else { return }
        updateBlockDrag(at: point)
        let gap = currentDropGap
        cancelBlockDrag()
        hideBlockHandles()
        guard drag.length == storage.length, blockHandlesAllowed, let gap,
              let edit = EditRules.moveBlock(drag.block, to: gap, caret: textView.selectedRange().location, in: analysis)
        else { return }
        textView.breakUndoCoalescing()
        apply(edit)
        textView.breakUndoCoalescing()
    }

    func cancelBlockDrag() {
        blockDrag?.timer?.invalidate()
        blockDrag = nil
        currentDropGap = nil
        dropIndicator.isHidden = true
        dragGhost.clear()
        dragDim.isHidden = true
        NSCursor.arrow.set()
    }

    /// L'abscisse du trait bleu pour ce niveau d'imbrication.
    private func gapX(_ level: Int) -> CGFloat {
        textView.textContainerOrigin.x + (textView.textContainer?.lineFragmentPadding ?? 0) + CGFloat(level) * theme.listIndent
    }

    /// La hauteur du trait bleu : entre la ligne du dessus et celle du dessous.
    private func gapY(_ g: DropGap) -> CGFloat? {
        let top = g.above.flatMap(lineBottom)
        let bottom = g.below.flatMap { lineRect($0)?.minY }
        switch (top, bottom) {
        case let (t?, b?): return (t + b) / 2
        case let (t?, nil): return t + 2
        case let (nil, b?): return b - 2
        default: return nil
        }
    }

    /// L'endroit de dépôt le plus proche du point, pendant un glisser. À égale hauteur (fin d'un repliable et
    /// bloc suivant), le pointeur choisit par sa position : le plus imbriqué dont le retrait est à sa gauche.
    func dropGap(at point: CGPoint) -> DropGap? {
        guard let drag = blockDrag, drag.length == storage.length else { return nil }
        // Seulement les endroits de la partie visible (plus une marge), pour ne pas mettre en page tout le document.
        var candidates = drag.gaps
        let visible = textView.visibleRect
        if !visible.isEmpty {
            let lo = (line(atY: visible.minY) ?? 0) - 3
            let hi = (line(atY: visible.maxY) ?? analysis.lines.count - 1) + 3
            let near = drag.gaps.filter { g in
                (g.above.map { $0 >= lo && $0 <= hi } ?? false) || (g.below.map { $0 >= lo && $0 <= hi } ?? false)
            }
            if !near.isEmpty { candidates = near }
        }
        var scored: [(DropGap, CGFloat)] = []
        for g in candidates {
            if let y = gapY(g) { scored.append((g, abs(y - point.y))) }
        }
        guard let best = scored.map(\.1).min() else { return nil }
        let ties = scored.filter { $0.1 - best <= 1 }.map(\.0)
        if let inner = ties.filter({ gapX($0.level) <= point.x }).max(by: { $0.level < $1.level }) { return inner }
        return ties.min { $0.level < $1.level }
    }

    /// Le défilement voulu pendant un glisser, le pointeur étant à ce point : vers le haut (négatif) ou le bas
    /// (positif) près des bords de la partie visible, plus vite au-delà ; 0 ailleurs.
    func autoscrollDelta(at point: CGPoint) -> CGFloat {
        let v = textView.visibleRect
        guard !v.isEmpty else { return 0 }
        let zone: CGFloat = 40
        let step: CGFloat = 20
        if point.y > v.maxY - zone { return min(2 * step, step * (point.y - (v.maxY - zone)) / zone) }
        if point.y < v.minY + zone { return -min(2 * step, step * ((v.minY + zone) - point.y) / zone) }
        return 0
    }

    /// Un pas du défilement automatique (appelé par une minuterie pendant le glisser).
    func autoscrollStep() {
        guard let drag = blockDrag, let clip = textView.enclosingScrollView?.contentView else { return }
        let delta = autoscrollDelta(at: drag.point)
        guard delta != 0 else { return }
        let limit = max(0, textView.frame.height - clip.bounds.height)
        let y = min(max(0, clip.bounds.origin.y + delta), limit)
        let moved = y - clip.bounds.origin.y
        guard moved != 0 else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
        textView.enclosingScrollView?.reflectScrolledClipView(clip)
        // Le pointeur n'a pas bougé à l'écran : dans la zone de texte, il a avancé d'autant.
        updateBlockDrag(at: CGPoint(x: drag.point.x, y: drag.point.y + moved))
    }
}
