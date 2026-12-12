import AppKit
import SuperDownCore

/// Le redimensionnement en cours d'une image (Q152, 11/11).
struct ImageResizeState {
    var line: Int
    var side: ImageResizeHandle.Side
    /// Où le bouton a été pressé (abscisse dans la zone de texte), et la largeur de l'image à ce moment.
    var startX: CGFloat
    var startWidth: CGFloat
    /// La largeur montrée maintenant.
    var width: CGFloat
    /// La taille de l'image déjà prête : elle est étirée pendant le glisser, sans nouveau décodage.
    var maxPixel: Int
    var exactPixels: CGSize?
}

/// Une poignée de taille, sur le bord gauche ou droit d'une image survolée (comme Notion) : une petite barre arrondie,
/// sombre à bord clair, qui se voit sur toutes les images. Tirer change la largeur (proportions gardées) ; un
/// double-clic rend la taille d'origine.
final class ImageResizeHandle: NSView {
    enum Side { case left, right }

    let side: Side
    weak var controller: EditorController?

    init(side: Side) {
        self.side = side
        super.init(frame: .zero)
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.handle)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: r.width / 2, yRadius: r.width / 2)
        NSColor.black.withAlphaComponent(0.6).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.9).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

    private func point(_ event: NSEvent) -> CGPoint? {
        controller.map { $0.textView.convert(event.locationInWindow, from: nil) }
    }

    override func mouseDown(with event: NSEvent) {
        guard let c = controller, let p = point(event) else { return }
        if event.clickCount >= 2 {
            c.cancelImageResize()
            c.resetImageSize()
        } else {
            c.beginImageResize(side, at: p)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let c = controller, let p = point(event) else { return }
        c.updateImageResize(at: p)
        c.textView.autoscroll(with: event)
    }

    override func mouseUp(with event: NSEvent) { controller?.endImageResize() }

    override func accessibilityLabel() -> String? {
        controller?.localized("Resize Image")
    }
}

/// Q152 (11/11) : la taille d'une image en bloc, en tirant ses poignées ; son texte alternatif (clic droit ›
/// Edit Alt Text…). Seule l'image change dans le fichier (`ImageEditing`), en une étape d'annulation. Rien en mode
/// brut ni dans un fichier de code ; rien n'est créé tant qu'aucune image n'est survolée.
extension EditorController {
    /// Les images d'une page markdown se modifient-elles ici (hors mode brut, page modifiable, analyse à jour) ?
    var canEditImages: Bool {
        documentKind.isMarkdown && !isRaw && textView.isEditable && analysis.lines.length == storage.length
    }

    /// Le cadre de l'image en bloc de la ligne `l` (dans la zone de texte), une fois mise en page, et ce qu'elle montre.
    func imageBlock(line l: Int) -> (frame: CGRect, display: ImageDisplay)? {
        guard l < analysis.lines.count, analysis.styles[l].kind == .image,
              let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage,
              let loc = cs.location(cs.documentRange.location, offsetBy: analysis.lines.starts[l]) else { return nil }
        guard let b = lm.textLayoutFragment(for: loc) as? BlockLayoutFragment, let d = b.decoration?.image,
              let frame = b.imageFrame else { return nil }
        let origin = textView.textContainerOrigin
        return (frame.offsetBy(dx: origin.x, dy: origin.y), d)
    }

    /// La ligne de l'image en bloc sous le point (dans la zone de texte). `ready` : seulement une image prête (sa
    /// taille d'origine est connue, elle peut changer de taille).
    func imageLine(at point: CGPoint, ready: Bool) -> Int? {
        guard canEditImages, let found = blockImage(at: point) else { return nil }
        if ready, found.display.state != .ready { return nil }
        return found.line
    }

    /// L'image en bloc sous le point (dans la zone de texte) : sa ligne et ce qu'elle montre, même dans une page qui
    /// ne se modifie pas (le double-clic l'ouvre à 100 %). Rien en mode brut ni dans un fichier de code.
    func blockImage(at point: CGPoint) -> (line: Int, display: ImageDisplay)? {
        guard !analysis.images.isEmpty, documentKind.isMarkdown, !isRaw, analysis.lines.length == storage.length,
              let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage else { return nil }
        let origin = textView.textContainerOrigin
        guard let f = lm.textLayoutFragment(for: CGPoint(x: point.x - origin.x, y: point.y - origin.y)) as? BlockLayoutFragment,
              let d = f.decoration?.image, let frame = f.imageFrame,
              frame.offsetBy(dx: origin.x, dy: origin.y).contains(point) else { return nil }
        let l = analysis.lines.line(containing: cs.offset(from: cs.documentRange.location, to: f.rangeInElement.location))
        return analysis.image(onLine: l) == nil ? nil : (l, d)
    }

    // MARK: Survol

    /// La souris bouge sur la zone de texte : l'image survolée montre ses poignées. Une page sans image ne fait rien.
    func updateImageHover(at point: CGPoint) {
        guard imageResize == nil, !analysis.images.isEmpty || hoveredImageLine != nil else { return }
        var found = imageLine(at: point, ready: true)
        if found == nil, let l = hoveredImageLine, imageHandles.contains(where: { !$0.isHidden && $0.frame.contains(point) }) {
            found = l
        }
        guard found != hoveredImageLine else { return }
        hoveredImageLine = found
        updateImageHandles()
    }

    /// La souris quitte la page (ou le texte change) : plus de poignées, sauf pendant un redimensionnement.
    func hideImageHover() {
        guard imageResize == nil, hoveredImageLine != nil else { return }
        hoveredImageLine = nil
        updateImageHandles()
    }

    /// Place les poignées sur l'image survolée (ou en cours de redimensionnement) ; les cache sinon.
    func updateImageHandles() {
        guard let l = imageResize?.line ?? hoveredImageLine, canEditImages, let block = imageBlock(line: l),
              block.display.state == .ready else {
            for h in imageHandles { h.isHidden = true }
            return
        }
        if imageHandles.isEmpty {
            imageHandles = [ImageResizeHandle(side: .left), ImageResizeHandle(side: .right)]
            for h in imageHandles {
                h.controller = self
                textView.addSubview(h)
            }
        }
        let frame = block.frame
        let w: CGFloat = 6, inset: CGFloat = 6
        let h = min(48, max(16, (frame.height * 0.35).rounded()))
        for handle in imageHandles {
            let x = handle.side == .left ? frame.minX + inset : frame.maxX - inset - w
            handle.frame = NSRect(x: x, y: (frame.midY - h / 2).rounded(), width: w, height: h)
            handle.isHidden = false
        }
        textView.window?.invalidateCursorRects(for: textView)
    }

    // MARK: Tirer une poignée

    func beginImageResize(_ side: ImageResizeHandle.Side, at point: CGPoint) {
        guard let l = hoveredImageLine, canEditImages, let block = imageBlock(line: l), block.display.state == .ready else { return }
        imageResize = ImageResizeState(line: l, side: side, startX: point.x, startWidth: block.frame.width,
                                       width: block.frame.width, maxPixel: block.display.maxPixel,
                                       exactPixels: block.display.exactPixels)
    }

    /// La largeur suit le pointeur (proportions gardées), entre 48 pt et la largeur de la colonne ; rien n'est écrit.
    func updateImageResize(at point: CGPoint) {
        guard var r = imageResize else { return }
        let dx = point.x - r.startX
        let wanted = r.side == .right ? r.startWidth + dx : r.startWidth - dx
        let width = CGFloat(ImageEditing.clampedWidth(wanted, column: imageAvailableWidth(line: r.line)))
        guard width != r.width else { return }
        r.width = width
        imageResize = r
        restyleImageLines { $0.line == r.line }
        if let lm = textView.textLayoutManager { lm.textViewportLayoutController.layoutViewport() }
        updateImageHandles()
    }

    /// Relâché : la largeur est écrite dans le fichier (seule cette image change), en une étape d'annulation.
    func endImageResize() {
        guard let r = imageResize else { return }
        imageResize = nil
        let width = Int(r.width.rounded())
        guard width != Int(r.startWidth.rounded()), let item = analysis.image(onLine: r.line) else {
            restyleImageLines { $0.line == r.line }
            updateImageHandles()
            return
        }
        var height: Int?
        if let location = location(for: item).location, case .size(let natural) = ImageStore.shared.info(for: location),
           natural.width > 0 {
            height = Int((CGFloat(width) * natural.height / natural.width).rounded())
        }
        let sel = textView.selectedRange()
        if var edit = ImageEditing.setWidth(width, height: height, of: item, in: storage.string as NSString, caret: sel.location) {
            edit.selectionLength = sel.length
            applyImageEdit(edit, name: localized("Resize Image"))
        } else {
            restyleImageLines { $0.line == r.line }
        }
        updateImageHandles()
    }

    /// Le glisser est abandonné : l'image reprend sa taille, rien n'est écrit.
    func cancelImageResize() {
        guard let r = imageResize else { return }
        imageResize = nil
        restyleImageLines { $0.line == r.line }
    }

    /// Double-clic sur une poignée : la taille d'origine (la largeur est retirée du fichier).
    func resetImageSize() {
        guard let l = hoveredImageLine, canEditImages, let item = analysis.image(onLine: l) else { return }
        let sel = textView.selectedRange()
        guard var edit = ImageEditing.setWidth(nil, of: item, in: storage.string as NSString, caret: sel.location) else { return }
        edit.selectionLength = sel.length
        applyImageEdit(edit, name: localized("Resize Image"))
        updateImageHandles()
    }

    /// Applique une modification d'image en une seule étape d'annulation, nommée.
    private func applyImageEdit(_ edit: Edit, name: String) {
        textView.breakUndoCoalescing()
        apply(edit, scrollToCaret: false)
        textView.undoManager?.setActionName(name)
        textView.breakUndoCoalescing()
    }

    // MARK: Texte alternatif

    /// Les entrées du clic droit sur une image en bloc : « Edit Alt Text… » (grisée pour `![[nom]]`, qui n'en a pas).
    func imageMenuItems(at point: CGPoint) -> [NSMenuItem] {
        guard let l = imageLine(at: point, ready: false), let item = analysis.image(onLine: l) else { return [] }
        let edit = MenuAction.item(localized("Edit Alt Text…")) { [weak self] in self?.editImageAlt(line: l) }
        if !ImageEditing.canEditAlt(item) {
            edit.action = nil
            edit.toolTip = localized("Obsidian image embeds have no alt text.")
        }
        return [edit]
    }

    /// La bulle du texte alternatif d'une image en bloc : le texte actuel, Entrée l'écrit (seul l'alt change).
    func editImageAlt(line l: Int) {
        guard canEditImages, let item = analysis.image(onLine: l), ImageEditing.canEditAlt(item) else { return }
        let field = NSTextField(string: ImageEditing.altText(of: item, in: storage.string as NSString))
        field.placeholderString = localized("Describe the image")
        field.frame = NSRect(x: 10, y: 10, width: 300, height: 24)
        field.setAccessibilityIdentifier("ImageAltField")
        let content = FieldBubbleController(NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 44)), first: field)
        content.view.addSubview(field)
        let popover = NSPopover()
        popover.contentViewController = content
        popover.behavior = .transient
        let source = item.range
        let target = LinkFieldTarget { [weak self, weak popover] alt in
            popover?.performClose(nil)
            guard let self, self.canEditImages,
                  let now = self.analysis.images.first(where: { $0.line != nil && $0.range == source }) else { return }
            let sel = self.textView.selectedRange()
            guard var edit = ImageEditing.setAlt(alt, of: now, in: self.storage.string as NSString, caret: sel.location) else { return }
            edit.selectionLength = sel.length
            self.applyImageEdit(edit, name: self.localized("Edit Alt Text"))
        }
        field.target = target
        field.action = #selector(LinkFieldTarget.done(_:))
        field.cell?.sendsActionOnEndEditing = false
        objc_setAssociatedObject(popover, &LinkFieldTarget.key, target, .OBJC_ASSOCIATION_RETAIN)
        guard let frame = imageBlock(line: l)?.frame else { return }
        let visible = frame.intersection(textView.visibleRect)
        present(popover, at: visible.isNull ? frame : visible, focusing: field)
    }
}
