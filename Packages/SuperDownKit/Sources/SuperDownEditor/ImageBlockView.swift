import AppKit
import SuperDownCore

/// L'image d'une ligne image, dans sa propre vue (décision Q22) : son calque affiche directement l'IOSurface du cache,
/// sans copie. Dessinée par le bloc de TextKit, elle coûtait en plus sa surface de dessin : 12 Mo par image de la
/// largeur de la colonne sur le second Mac, où macOS fait ces surfaces en demi-flottants (mesuré).
///
/// Posée sous les calques des blocs : la sélection, la puce d'un élément de liste ou la barre d'une citation que
/// dessine le bloc passent dessus. Elle ne reçoit aucun clic (ils vont à la zone de texte).
final class ImageBlockView: NSView {
    /// Le bloc de TextKit dont elle montre l'image.
    weak var fragment: NSTextLayoutFragment?
    /// L'image montrée (gardée hors d'atteinte de macOS tant qu'elle l'est).
    private(set) var bitmap: Bitmap?
    var isSelected = false {
        didSet { if isSelected != oldValue { needsDisplay = true } }
    }
    /// Le cadre de la couleur d'accent d'une image sélectionnée : 3 pt autour de l'image, voile de 0,18 dessus.
    let selectionLayer = CALayer()
    /// L'échelle de l'écran à laquelle l'image est décodée (celle de l'éditeur, imposée dans les tests).
    var backingScale: CGFloat?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityElement(false)
        selectionLayer.borderWidth = 3
        selectionLayer.isHidden = true
        layer?.addSublayer(selectionLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let layer else { return }
        layer.contents = bitmap?.surface
        layer.contentsGravity = .resize
        // Pixel pour pixel (image réduite par moitiés et décodée à sa taille à l'écran, Q178) : sans lissage, qui la
        // flouterait d'un demi-pixel quand elle ne tombe pas pile sur la grille de l'écran. Étirée (poignée) : lissée.
        let scale = backingScale ?? window?.backingScaleFactor ?? layer.contentsScale
        let exact = bitmap.map { ImageScale.isOneToOne(pixels: CGSize(width: $0.surface.width, height: $0.surface.height),
                                                       points: bounds.size, scale: scale) } ?? false
        layer.magnificationFilter = exact ? .nearest : .linear
        layer.minificationFilter = exact ? .nearest : .linear
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        selectionLayer.isHidden = !isSelected
        selectionLayer.frame = layer.bounds.insetBy(dx: -3, dy: -3)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            selectionLayer.borderColor = NSColor.controlAccentColor.cgColor
            selectionLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        needsDisplay = true
    }

    /// Autre écran, autre échelle : le lissage est revu.
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    /// Montre `bitmap` (ou plus rien). `false` si macOS l'avait reprise : la vue reste vide.
    @discardableResult func show(_ new: Bitmap?) -> Bool {
        if new === bitmap {
            guard let bitmap else { return true }
            if bitmap.isEmpty {
                bitmap.hide()
                self.bitmap = nil
                needsDisplay = true
                return false
            }
            if bitmap.isVolatile {
                guard bitmap.show() else {
                    bitmap.hide()
                    self.bitmap = nil
                    needsDisplay = true
                    return false
                }
            }
            return true
        }
        bitmap?.hide()
        bitmap = new
        needsDisplay = true
        guard let new, !new.show() else { return true }
        new.hide()
        bitmap = nil
        return false
    }

    /// Hors de la fenêtre (page fermée) : l'image redevient volatile ; la mise en page suivante la remet.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { show(nil) }
    }

    /// Dessin hors calques (image fantôme du glisser ⋮⋮, captures) : `cacheDisplay` ne montre pas le contenu d'un calque.
    override func draw(_ dirtyRect: NSRect) {
        guard let image = bitmap?.cgImage(), let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.interpolationQuality = .high
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: bounds)
        context.restoreGState()
        if isSelected {
            NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
            bounds.fill()
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension EditorController {
    /// Une vue par image en bloc prête dans la partie mise en page de la zone de texte (ce qui est visible, plus la
    /// marge de TextKit), à la place de l'image dans son bloc ; les autres vues partent (l'image reste dans le cache).
    /// Appelé après chaque mise en page de la zone de texte : défilement, frappe, image prête, largeur changée.
    /// Le cadre posé sur la grille des pixels d'un écran d'échelle `scale` (dans la zone de texte, dont l'origine est
    /// sur la grille : la page défile par pixels entiers) : origine au pixel le plus proche, taille au pixel près.
    static func pixelAligned(_ r: CGRect, scale: CGFloat) -> CGRect {
        let s = max(scale, 1)
        func px(_ v: CGFloat) -> CGFloat { (v * s).rounded() / s }
        return CGRect(x: px(r.minX), y: px(r.minY), width: px(r.width), height: px(r.height))
    }

    func updateImageViews() {
        var wanted: [(fragment: BlockLayoutFragment, image: ImageDisplay, frame: CGRect, start: Int)] = []
        if let lm = textView.textLayoutManager, let range = lm.textViewportLayoutController.viewportRange {
            lm.enumerateTextLayoutFragments(from: range.location, options: []) { f in
                guard f.rangeInElement.location.compare(range.endLocation) == .orderedAscending else { return false }
                if let b = f as? BlockLayoutFragment, let image = b.decoration?.image, let frame = b.imageFrame {
                    wanted.append((b, image, frame, lm.offset(from: lm.documentRange.location, to: f.rangeInElement.location)))
                }
                return true
            }
        }
        var spare = imageViews
        var shown: [ImageBlockView] = []
        let origin = textView.textContainerOrigin
        for w in wanted {
            let same = spare.firstIndex { $0.fragment === w.fragment }.map { spare.remove(at: $0) }
            // Image sortie du cache depuis : la vue garde celle qu'elle montre (le bloc ne la dessine plus).
            guard let bitmap = w.image.readyBitmap ?? same?.bitmap else {
                if let same { spare.append(same) }
                continue
            }
            let view = same ?? spare.popLast() ?? ImageBlockView()
            view.fragment = w.fragment
            if !view.show(bitmap), let location = w.image.location {
                // Reprise par macOS juste avant d'être montrée : redécodée, le bloc remet son cadre gris d'ici là.
                ImageStore.shared.cache.removeObject(forKey: ImageStore.shared.cacheKey(location, maxPixel: w.image.maxPixel,
                                                                                        exact: w.image.exactPixels) as NSString)
                requestImage(w.image)
                onMain { [weak self] in self?.restyleImageLines { self?.location(for: $0).location == location } }
                spare.append(view)
                continue
            }
            view.isSelected = selectedImageLine.map { analysis.lines.starts[$0] == w.start } ?? false
            // Sur la grille des pixels de l'écran (Q180) : une image décodée à la taille de son cadre y tombe pixel pour
            // pixel ; à un demi-pixel près, elle serait lissée ou décalée d'un demi-pixel.
            let scale = imageBackingScale
            view.backingScale = scale
            view.frame = Self.pixelAligned(w.frame.offsetBy(dx: origin.x, dy: origin.y), scale: scale)
            if view.superview !== textView {
                // Sous la vue qui porte les calques des blocs (la première sous-vue de TextKit qui en a).
                if let blocks = textView.subviews.first(where: { !($0 is ImageBlockView) && !$0.subviews.isEmpty }) {
                    textView.addSubview(view, positioned: .below, relativeTo: blocks)
                } else {
                    textView.addSubview(view, positioned: .above, relativeTo: textView.subviews.first)
                }
            }
            shown.append(view)
        }
        for view in spare {
            view.show(nil)
            view.removeFromSuperview()
        }
        imageViews = shown
    }
}

extension EditorController {
    /// Une page qui a des images en bloc est mise en page en entier (issue Gitea #2). TextKit estime la hauteur de ce
    /// qu'il n'a pas encore mis en page ; en remontant depuis une image, ce qui est au-dessus prend sa vraie hauteur,
    /// plus grande, et tout ce qui est à l'écran saute vers le bas de 80 à 200 pt d'un coup. Faite quand la frappe ou
    /// l'ouverture s'arrête (0,3 s sans rien de nouveau), jamais à chaque touche : la mise en page entière coûte
    /// ~4 ms par frappe dans un long document.
    func layOutWholePageIfImages() {
        wholeLayoutTimer?.invalidate()
        wholeLayoutTimer = nil
        // Texte encore en attente de mise en forme (gros document) : refaite quand tout est en forme (`LazyStyling`).
        guard !isRaw, unstyledLines.isEmpty, analysis.images.contains(where: { $0.line != nil }) else { return }
        let timer = Timer(timeInterval: 0.3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.wholeLayoutTimer = nil
                guard let lm = self.textView.textLayoutManager else { return }
                lm.ensureLayout(for: lm.documentRange)
                // Les blocs ont bougé : la partie visible est remise en page (elle replace aussi les vues des images,
                // `layout()`). Sans elle, les vues restaient à leur ancienne place, une centaine de points trop haut,
                // jusqu'au prochain défilement.
                lm.textViewportLayoutController.layoutViewport()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        wholeLayoutTimer = timer
    }
}
