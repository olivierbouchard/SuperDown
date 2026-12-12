import AppKit
import ImageIO
import IOSurface
import SuperDownCore

private func localized(_ key: String) -> String { NSLocalizedString(key, bundle: .module, comment: "") }

/// Q178 (issue #20) : un double-clic sur une image en bloc prête l'ouvre à 100 % dans une fenêtre à elle, 1 pixel
/// d'image pour 1 pixel d'écran (comme Aperçu, « Actual Size », pour une capture). La fenêtre prend 85 % de l'écran
/// au plus ; au-delà, l'image défile. Escape et ⌘W la ferment ; son titre est le nom du fichier.
///
/// L'image est décodée en entier, à part du cache des pages (elle n'y prendrait que de la place) : elle n'existe que
/// le temps que sa fenêtre est ouverte.
final class ImageViewerWindow: NSWindow {
    /// Les fenêtres ouvertes (gardées ici : une fenêtre fermée part avec son image).
    static private(set) var open: [ImageViewerWindow] = []

    let location: ImageLocation
    let imageView: ImageActualSizeView?

    init(surface: IOSurface, name: String, location: ImageLocation, on screen: NSScreen?) {
        self.location = location
        let view = ImageActualSizeView(surface: surface)
        imageView = view
        let scale = screen?.backingScaleFactor ?? 2
        let image = ImageScale.actualSize(pixels: view.pixelSize, backingScale: scale)
        let room = screen?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        let content = ImageScale.viewerContentSize(image: image, screen: room)
        super.init(contentRect: NSRect(origin: .zero, size: content),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        title = name
        subtitle = localized("Actual Size")
        contentMinSize = ImageScale.viewerMinimumSize
        contentMaxSize = CGSize(width: max(image.width, ImageScale.viewerMinimumSize.width),
                                height: max(image.height, ImageScale.viewerMinimumSize.height))
        let scroll = NSScrollView(frame: NSRect(origin: .zero, size: content))
        scroll.contentView = CenteringClipView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = .windowBackgroundColor
        scroll.documentView = view
        contentView = scroll
        view.fitToBacking(scale)
        if let screen {
            let f = screen.visibleFrame
            setFrameOrigin(NSPoint(x: f.midX - frame.width / 2, y: f.midY - frame.height / 2))
        }
        Self.open.append(self)
    }

    override func close() {
        super.close()
        imageView?.release()
        Self.open.removeAll { $0 === self }
    }

    /// Escape ferme la fenêtre.
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { close() } else { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) { close() }

    /// ⌘W ferme la fenêtre (aussi sans menu File › Close, et avant celui-ci, qui viserait la page).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
            close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// L'image à 100 % : son calque montre l'IOSurface décodée, sans copie ni lissage (pixel pour pixel).
final class ImageActualSizeView: NSView {
    /// Taille de l'image en pixels (orientation EXIF appliquée).
    let pixelSize: CGSize

    init(surface: IOSurface) {
        pixelSize = CGSize(width: surface.width, height: surface.height)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contents = surface
        layer?.contentsGravity = .resize
        layer?.magnificationFilter = .nearest
        layer?.minificationFilter = .nearest
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}

    /// 1 pixel d'image pour 1 pixel d'écran, à l'échelle `scale` (2 sur Retina).
    func fitToBacking(_ scale: CGFloat) {
        setFrameSize(ImageScale.actualSize(pixels: pixelSize, backingScale: scale))
    }

    /// La fenêtre passe sur un écran d'une autre échelle : l'image garde 1 pixel pour 1 pixel.
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let window { fitToBacking(window.backingScaleFactor) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { fitToBacking(window.backingScaleFactor) }
    }

    /// Fenêtre fermée : l'image est rendue (sa mémoire part avec elle).
    func release() { layer?.contents = nil }

    override func accessibilityLabel() -> String? { window?.title }
}

/// Une image plus petite que la fenêtre reste au milieu (pas collée en haut à gauche).
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposedBounds)
        guard let doc = documentView?.frame else { return r }
        if doc.width < r.width { r.origin.x = (doc.width - r.width) / 2 }
        if doc.height < r.height { r.origin.y = (doc.height - r.height) / 2 }
        return r
    }
}

extension ImageStore {
    /// Côté le plus long d'une image montrée à 100 % : au-delà, Core Animation ne la montrerait pas en un calque.
    static let fullSizeLimit = 16384

    /// L'image entière (pas réduite, ni gardée dans le cache), décodée en arrière-plan ; `done` sur le fil principal.
    /// Un SVG, sans pixels à lui, est dessiné à sa taille × `svgScale`.
    func loadFull(_ location: ImageLocation, svgScale: CGFloat, done: @escaping @MainActor (IOSurface?) -> Void) {
        let finish: @Sendable (IOSurface?) -> Void = { surface in onMain { done(surface) } }
        switch location {
        case .file(let url):
            queue.addOperation {
                let src = CGImageSourceCreateWithURL(url as CFURL, nil)
                if let side = Self.longestPixelSide(src) {
                    finish(Self.decodeSurface(src, maxPixel: min(side, Self.fullSizeLimit)))
                } else if url.pathExtension.lowercased() == "svg", let image = NSImage(contentsOf: url), image.size.width > 0 {
                    let side = Int((max(image.size.width, image.size.height) * svgScale).rounded())
                    finish(Self.svgThumbnail(url, maxPixel: min(max(side, 1), Self.fullSizeLimit)).flatMap(Self.surface(of:)))
                } else {
                    finish(nil)
                }
            }
        case .remote(let url):
            let queue = self.queue
            session.dataTask(with: url) { data, _, _ in
                queue.addOperation {
                    let src = data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
                    finish(Self.longestPixelSide(src).flatMap { Self.decodeSurface(src, maxPixel: min($0, Self.fullSizeLimit)) })
                }
            }.resume()
        }
    }

    /// Le côté le plus long de l'image, en pixels, lu dans son en-tête.
    nonisolated static func longestPixelSide(_ src: CGImageSource?) -> Int? {
        guard let src, CGImageSourceGetCount(src) > 0,
              let p = CGImageSourceCopyPropertiesAtIndex(src, CGImageSourceGetPrimaryImageIndex(src), nil) as? [CFString: Any],
              let w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, w > 0, h > 0 else { return nil }
        return max(w, h)
    }
}

extension EditorController {
    /// Un double-clic sur une image en bloc prête l'ouvre à 100 % (`true` : l'évènement est pris). Un simple clic,
    /// une image pas prête, introuvable ou du web bloquée (réglage Remote Images) : rien (`false`).
    func openImageOnDoubleClick(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard event.clickCount == 2, let found = blockImage(at: point), found.display.state == .ready,
              let location = found.display.location else { return false }
        if case .remote = location, !remoteImagesAllowed { return false }
        openImageAtActualSize(location, name: found.display.name)
        return true
    }

    /// Ouvre la fenêtre de l'image à 100 % (ou ramène devant celle déjà ouverte), une fois l'image décodée.
    func openImageAtActualSize(_ location: ImageLocation, name: String) {
        if let already = ImageViewerWindow.open.first(where: { $0.location == location }) {
            presentImageViewer(already)
            return
        }
        let screen = textView.window?.screen ?? NSScreen.main
        ImageStore.shared.loadFull(location, svgScale: screen?.backingScaleFactor ?? 2) { [weak self] surface in
            guard let self, let surface else { return }
            if let already = ImageViewerWindow.open.first(where: { $0.location == location }) {
                presentImageViewer(already)
                return
            }
            presentImageViewer(ImageViewerWindow(surface: surface, name: name, location: location, on: screen))
        }
    }
}
