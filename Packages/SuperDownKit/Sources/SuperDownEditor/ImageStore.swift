import Accelerate
import AppKit
import CoreVideo
import ImageIO
import IOSurface
import SuperDownCore

/// Les images affichées dans les pages, pour toute l'app (décision 0.3.0, point 12).
///
/// - La taille d'une image se lit dans son en-tête, sans la décoder : la hauteur de sa ligne est connue tout de
///   suite, rien ne saute quand l'image arrive.
/// - Une image n'est décodée qu'au moment d'être dessinée (donc visible), en arrière-plan, réduite à sa taille à
///   l'écran : environ 5 Mo pour une photo de la largeur de la colonne, au lieu de 48 Mo en pleine taille. Un JPEG
///   est décodé directement à 1/2, 1/4 ou 1/8 (`decode`) : la réduction toute faite d'ImageIO passait par le
///   décodeur matériel et laissait des surfaces graphiques (pic de 151 Mo au lieu de 132-137, mesuré).
/// - Les images réduites tiennent dans un cache de 50 Mo au plus, vidé si macOS manque de mémoire. Chacune est une
///   IOSurface, que la vue de son bloc (`ImageBlockView`) donne telle quelle à Core Animation, sans copie ; tant
///   qu'aucune vue ne la montre, elle est « volatile » : macOS peut la reprendre, et elle ne compte pas dans la
///   mémoire de l'app (décision Q22).
/// - Une image du web est téléchargée quand elle devient visible, gardée réduite en mémoire le temps de la session,
///   jamais écrite sur le disque.
final class ImageStore {
    static let shared = ImageStore()

    /// Ce que l'on sait d'une image avant de la dessiner.
    enum Info: Equatable {
        /// Taille naturelle en points (orientation EXIF comprise).
        case size(CGSize)
        /// Fichier absent ou illisible.
        case missing
        /// Pas encore connue : image du web pas encore téléchargée, fichier iCloud pas encore sur ce Mac.
        case unknown
    }

    static let cacheLimit = 50 << 20
    let cache = NSCache<NSString, Bitmap>()
    /// Tailles lues dans les en-têtes (quelques octets par image), par fichier et date de modification.
    private var sizes: [String: Info] = [:]
    /// Tailles des images du web, connues une fois téléchargées.
    private var remoteSizes: [URL: Info] = [:]
    private var waiting: [String: [() -> Void]] = [:]
    let queue: OperationQueue = {
        let q = OperationQueue()
        // Une image à la fois : décoder une photo de 12 Mpx coûte un moment environ 32 Mo (mesuré), même réduite.
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .utility
        q.name = "SuperDown.Images"
        return q
    }()
    let session = URLSession(configuration: {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        return c
    }())
    private var pressure: (any DispatchSourceMemoryPressure)?

    /// Nombre de décodages en cours (pour les tests).
    var pendingCount: Int { waiting.count }
    /// Nombre de préparations lancées depuis le début (pour les tests : aucun décodage de trop).
    private(set) var loads = 0

    init() {
        cache.totalCostLimit = Self.cacheLimit
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.purge() } }
        source.resume()
        pressure = source
    }

    /// Vide le cache des images réduites (macOS manque de mémoire).
    func purge() {
        cache.removeAllObjects()
    }

    // MARK: Taille

    func info(for location: ImageLocation) -> Info {
        switch location {
        case .remote(let url):
            return remoteSizes[url] ?? .unknown
        case .file(let url):
            let key = fileKey(url)
            if let known = sizes[key] { return known }
            let info = Self.readInfo(url)
            if info != .unknown { sizes[key] = info }
            return info
        }
    }

    private func fileKey(_ url: URL) -> String {
        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        return url.path + "|" + String(date)
    }

    /// Lit la taille dans l'en-tête du fichier, sans décoder l'image.
    nonisolated static func readInfo(_ url: URL) -> Info {
        let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        if values?.isUbiquitousItem == true, values?.ubiquitousItemDownloadingStatus != .current {
            // Fichier iCloud pas encore téléchargé : lire son en-tête bloquerait. On le demande, place provisoire.
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            return .unknown
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil), let size = size(of: src) { return .size(size) }
        // SVG (que ImageIO ne lit pas) : NSImage sait le lire.
        if url.pathExtension.lowercased() == "svg", let image = NSImage(contentsOf: url), image.size.width > 0 {
            return .size(image.size)
        }
        return .missing
    }

    /// Taille en points : pixels ramenés à 72 ppp (une capture Retina à 144 ppp s'affiche à sa taille d'écran),
    /// largeur et hauteur échangées pour les orientations EXIF 5 à 8.
    nonisolated static func size(of src: CGImageSource) -> CGSize? {
        let index = CGImageSourceGetPrimaryImageIndex(src)
        guard let p = CGImageSourceCopyPropertiesAtIndex(src, index, nil) as? [CFString: Any],
              let w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, w > 0, h > 0 else { return nil }
        let dpi = (p[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
        let scale = dpi > 72 ? 72 / dpi : 1
        let orientation = (p[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let size = CGSize(width: w * scale, height: h * scale)
        return orientation >= 5 ? CGSize(width: size.height, height: size.width) : size
    }

    // MARK: Image réduite

    func cacheKey(_ location: ImageLocation, maxPixel: Int, exact: CGSize? = nil) -> String {
        let size = exact.map { "#\(Int($0.width))x\(Int($0.height))" } ?? ""
        switch location {
        case .remote(let url): return url.absoluteString + "#" + String(maxPixel) + size
        case .file(let url): return fileKey(url) + "#" + String(maxPixel) + size
        }
    }

    /// L'image réduite si elle est déjà prête (et pas reprise par macOS depuis).
    func bitmap(_ location: ImageLocation, maxPixel: Int, exact: CGSize? = nil) -> Bitmap? {
        let key = cacheKey(location, maxPixel: maxPixel, exact: exact) as NSString
        guard let bitmap = cache.object(forKey: key) else { return nil }
        if bitmap.isEmpty {
            cache.removeObject(forKey: key)
            return nil
        }
        return bitmap
    }

    /// Prépare l'image réduite en arrière-plan ; `done` est appelé sur le fil principal quand elle est prête (ou
    /// introuvable). Une seule préparation par image et par taille à la fois.
    /// `exact` : la taille en pixels d'écran du cadre affiché (une réduction seulement), pour que l'image y tombe pixel
    /// pour pixel, sans second rééchantillonnage par Core Animation (Q180).
    func load(_ location: ImageLocation, maxPixel: Int, exact: CGSize? = nil, done: @escaping () -> Void) {
        let key = cacheKey(location, maxPixel: maxPixel, exact: exact)
        if waiting[key] != nil {
            waiting[key]?.append(done)
            return
        }
        waiting[key] = [done]
        loads += 1
        let finish: @Sendable (IOSurface?, CGSize?) -> Void = { [weak self] surface, size in
            onMain {
                guard let self else { return }
                if let surface {
                    self.cache.setObject(Bitmap(surface), forKey: key as NSString, cost: surface.allocationSize)
                }
                if case .remote(let url) = location { self.remoteSizes[url] = size.map(Info.size) ?? .missing }
                if surface == nil, case .file(let url) = location { self.sizes[self.fileKey(url)] = .missing }
                let callbacks = self.waiting.removeValue(forKey: key) ?? []
                for c in callbacks { c() }
            }
        }
        switch location {
        case .file(let url):
            queue.addOperation {
                let surface = Self.decodeSurface(CGImageSourceCreateWithURL(url as CFURL, nil), maxPixel: maxPixel, exact: exact)
                    ?? Self.svgThumbnail(url, maxPixel: maxPixel).flatMap(Self.surface(of:))
                finish(surface, nil)
            }
        case .remote(let url):
            let queue = self.queue
            session.dataTask(with: url) { data, _, _ in
                queue.addOperation {
                    // Les octets téléchargés ne sont gardés que le temps de la réduction.
                    let src = data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
                    finish(Self.decodeSurface(src, maxPixel: maxPixel), src.flatMap(Self.size(of:)))
                }
            }.resume()
        }
    }

    /// Le plus grand facteur (1, 2, 4 ou 8) qui garde au moins `maxPixel` pixels sur le côté le plus long.
    nonisolated static func subsampleFactor(longest: Int, maxPixel: Int) -> Int {
        var f = 1
        while f < 8, longest / (f * 2) >= maxPixel { f *= 2 }
        return f
    }

    /// Décodage réduit (la première image d'un GIF animé) dans une image ordinaire, orientation appliquée.
    nonisolated static func decode(_ src: CGImageSource?, maxPixel: Int, exact: CGSize? = nil) -> CGImage? {
        decode(src, maxPixel: maxPixel, exact: exact) { w, h, space in
            CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: bgra)
        }?.makeImage()
    }

    /// Décodage réduit dans une IOSurface (celle du cache, que Core Animation affiche sans copie).
    nonisolated static func decodeSurface(_ src: CGImageSource?, maxPixel: Int, exact: CGSize? = nil) -> IOSurface? {
        var surface: IOSurface?
        let done = decode(src, maxPixel: maxPixel, exact: exact) { w, h, space in
            guard let s = makeSurface(width: w, height: h, space: space) else { return nil }
            s.lock(options: [], seed: nil)
            surface = s
            return CGContext(data: s.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: s.bytesPerRow,
                             space: space, bitmapInfo: bgra)
        }
        surface?.unlock(options: [], seed: nil)
        return done == nil ? nil : surface
    }

    /// Une image ordinaire recopiée dans une IOSurface (SVG).
    nonisolated static func surface(of image: CGImage) -> IOSurface? {
        let space = outputSpace(image)
        guard let s = makeSurface(width: image.width, height: image.height, space: space) else { return nil }
        s.lock(options: [], seed: nil)
        defer { s.unlock(options: [], seed: nil) }
        guard let ctx = CGContext(data: s.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: s.bytesPerRow, space: space, bitmapInfo: bgra) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return s
    }

    nonisolated static let bgra = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    nonisolated static func outputSpace(_ image: CGImage) -> CGColorSpace {
        image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
    }

    /// Une IOSurface BGRA, avec son espace de couleur (Core Animation en tient compte à l'affichage).
    nonisolated static func makeSurface(width: Int, height: Int, space: CGColorSpace) -> IOSurface? {
        guard let s = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4,
                                             .pixelFormat: kCVPixelFormatType_32BGRA]) else { return nil }
        if let colors = space.copyPropertyList() { IOSurfaceSetValue(s, kIOSurfaceColorSpace, colors) }
        return s
    }

    /// Décodage réduit dans le contexte que `target` crée (largeur, hauteur, espace de couleur), orientation EXIF
    /// appliquée : le JPEG (et HEIF, PNG, TIFF) est lu directement à une fraction de sa taille, puis réduit à
    /// `maxPixel` (ou exactement à `exact`, largeur et hauteur une fois redressée, quand c'est une réduction : la
    /// hauteur ne dépend plus d'un arrondi à part). Jamais agrandie. Rend le contexte rempli.
    nonisolated static func decode(_ src: CGImageSource?, maxPixel: Int, exact: CGSize? = nil,
                                   into target: (Int, Int, CGColorSpace) -> CGContext?) -> CGContext? {
        guard let src, CGImageSourceGetCount(src) > 0 else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(src)
        var orientation = 1
        var image: CGImage?
        if let p = CGImageSourceCopyPropertiesAtIndex(src, index, nil) as? [CFString: Any],
           let w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
           let h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, w > 0, h > 0 {
            orientation = (p[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            let options: [CFString: Any] = [kCGImageSourceSubsampleFactor: subsampleFactor(longest: max(w, h), maxPixel: maxPixel),
                                            kCGImageSourceShouldCacheImmediately: true]
            image = CGImageSourceCreateImageAtIndex(src, index, options as CFDictionary)
        }
        guard let image else {
            // Réduction toute faite d'ImageIO (orientation déjà appliquée), si la lecture directe échoue.
            guard let thumb = thumbnail(src, maxPixel: maxPixel),
                  let ctx = target(thumb.width, thumb.height, outputSpace(thumb)) else { return nil }
            ctx.draw(thumb, in: CGRect(x: 0, y: 0, width: thumb.width, height: thumb.height))
            return ctx
        }
        let k = min(1, Double(maxPixel) / Double(max(image.width, image.height)))
        var sw = max(1, Int((Double(image.width) * k).rounded()))
        var sh = max(1, Int((Double(image.height) * k).rounded()))
        if let exact, exact.width >= 1, exact.height >= 1 {
            // La taille demandée, avant redressement (orientations 5 à 8 : largeur et hauteur échangées).
            let (ew, eh) = orientation >= 5 ? (Int(exact.height), Int(exact.width)) : (Int(exact.width), Int(exact.height))
            if ew <= image.width, eh <= image.height { (sw, sh) = (ew, eh) }
        }
        let (ow, oh) = orientation >= 5 ? (sh, sw) : (sw, sh)
        let space = outputSpace(image)
        guard let ctx = target(ow, oh, space) else { return nil }
        // Une réduction passe par vImage (Lanczos, Q181) : plus net que CGContext .high pour le texte d'une capture.
        if sw < image.width || sh < image.height,
           lanczos(image, width: sw, height: sh, space: space, orientation: orientation, into: ctx) {
            return ctx
        }
        // Agrandissement impossible (jamais au décodage), même taille, ou vImage en échec : l'ancien chemin.
        ctx.clear(CGRect(x: 0, y: 0, width: ow, height: oh))
        ctx.interpolationQuality = .high
        ctx.concatenate(orientationTransform(orientation, width: CGFloat(ow), height: CGFloat(oh), imageWidth: CGFloat(sw)))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: sw, height: sh))
        return ctx
    }

    /// Réduit `image` à `width` × `height` pixels avec vImage (Lanczos : `kvImageHighQualityResampling`) dans `ctx`
    /// (BGRA 8 bits prémultiplié, espace `space`), redressée selon son orientation EXIF. Q181 (issue #20).
    ///
    /// - L'image est d'abord convertie (16 bits, niveaux de gris, alpha non prémultiplié, autre ordre des octets) en
    ///   BGRA 8 bits prémultiplié dans l'espace de sortie : la seule copie à sa taille, libérée aussitôt après.
    /// - Sans rotation, la réduction s'écrit directement dans la mémoire de `ctx` (l'IOSurface du cache) : aucun
    ///   tampon de plus. Avec, dans un tampon à la taille réduite, redressé ensuite par Core Graphics, pixel pour pixel.
    /// - Lanczos peut dépasser un peu l'alpha au bord d'un dessin transparent : les couleurs sont ramenées sous
    ///   l'alpha (prémultiplié valide).
    /// `false` si vImage échoue (rien d'utile n'a été écrit) : l'appelant reprend l'ancien chemin.
    nonisolated static func lanczos(_ image: CGImage, width: Int, height: Int, space: CGColorSpace, orientation: Int,
                                    into ctx: CGContext) -> Bool {
        guard var format = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: space,
                                                bitmapInfo: CGBitmapInfo(rawValue: bgra)),
              var source = try? vImage_Buffer(cgImage: image, format: format) else { return false }
        defer { source.free() }
        let alpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        func scale(into destination: inout vImage_Buffer) -> Bool {
            let flags = vImage_Flags(kvImageHighQualityResampling | kvImageEdgeExtend)
            guard vImageScale_ARGB8888(&source, &destination, nil, flags) == kvImageNoError else { return false }
            // BGRA : alpha en dernier (`vImageClipToAlpha_BGRA8888` est une macro C de cette fonction).
            if alpha { vImageClipToAlpha_RGBA8888(&destination, &destination, vImage_Flags(kvImageNoFlags)) }
            return true
        }
        if orientation <= 1, let data = ctx.data, ctx.width == width, ctx.height == height {
            var destination = vImage_Buffer(data: data, height: vImagePixelCount(height), width: vImagePixelCount(width),
                                            rowBytes: ctx.bytesPerRow)
            return scale(into: &destination)
        }
        guard var destination = try? vImage_Buffer(width: width, height: height, bitsPerPixel: 32) else { return false }
        guard scale(into: &destination) else {
            destination.free()
            return false
        }
        // L'image réduite garde le tampon (libéré avec elle, sans copie).
        var error = vImage_Error(kvImageNoError)
        guard let reduced = vImageCreateCGImageFromBuffer(&destination, &format, { _, data in free(data) }, nil,
                                                          vImage_Flags(kvImageNoAllocate), &error)?.takeRetainedValue() else {
            destination.free()
            return false
        }
        let (ow, oh) = orientation >= 5 ? (height, width) : (width, height)
        ctx.saveGState()
        ctx.interpolationQuality = .none
        ctx.concatenate(orientationTransform(orientation, width: CGFloat(ow), height: CGFloat(oh), imageWidth: CGFloat(width)))
        ctx.draw(reduced, in: CGRect(x: 0, y: 0, width: width, height: height))
        ctx.restoreGState()
        return true
    }

    /// Ce qui redresse une image selon son orientation EXIF (1 à 8), dans un contexte de `width` × `height`.
    nonisolated static func orientationTransform(_ o: Int, width: CGFloat, height: CGFloat, imageWidth: CGFloat) -> CGAffineTransform {
        var t = CGAffineTransform.identity
        switch o {
        case 3, 4: t = t.translatedBy(x: width, y: height).rotated(by: .pi)
        case 5, 8: t = t.translatedBy(x: width, y: 0).rotated(by: .pi / 2)
        case 6, 7: t = t.translatedBy(x: 0, y: height).rotated(by: -.pi / 2)
        default: break
        }
        if [2, 4, 5, 7].contains(o) { t = t.translatedBy(x: imageWidth, y: 0).scaledBy(x: -1, y: 1) }
        return t
    }

    /// Réduction toute faite d'ImageIO, si la lecture directe échoue.
    nonisolated static func thumbnail(_ src: CGImageSource?, maxPixel: Int) -> CGImage? {
        guard let src, CGImageSourceGetCount(src) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, CGImageSourceGetPrimaryImageIndex(src), options as CFDictionary)
    }

    nonisolated static func svgThumbnail(_ url: URL, maxPixel: Int) -> CGImage? {
        guard url.pathExtension.lowercased() == "svg", let image = NSImage(contentsOf: url), image.size.width > 0 else { return nil }
        let scale = CGFloat(maxPixel) / max(image.size.width, image.size.height)
        var rect = CGRect(origin: .zero, size: CGSize(width: image.size.width * scale, height: image.size.height * scale))
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}

/// Une image réduite dans le cache : une IOSurface BGRA, volatile tant qu'aucune vue ne la montre.
final class Bitmap: NSObject {
    let surface: IOSurface
    /// Nombre de vues qui la montrent.
    private var shown = 0

    init(_ surface: IOSurface) {
        self.surface = surface
        super.init()
        setPurgeable(.purgeableVolatile)
    }

    /// Une vue la montre : macOS ne doit plus la reprendre. `false` s'il l'a déjà reprise (contenu perdu).
    @MainActor func show() -> Bool {
        shown += 1
        return shown > 1 || setPurgeable([]) != .purgeableEmpty
    }

    /// Plus montrée par cette vue.
    @MainActor func hide() {
        shown -= 1
        if shown == 0 { setPurgeable(.purgeableVolatile) }
    }

    /// Reprise par macOS (contenu perdu).
    var isEmpty: Bool { setPurgeable(.purgeableKeepCurrent) == .purgeableEmpty }
    var isVolatile: Bool { setPurgeable(.purgeableKeepCurrent) != [] }

    /// Change l'état et rend l'ancien.
    @discardableResult private func setPurgeable(_ state: IOSurfacePurgeabilityState) -> IOSurfacePurgeabilityState {
        var old = IOSurfacePurgeabilityState()
        surface.setPurgeable(state, oldState: &old)
        return old
    }

    /// Une copie en image ordinaire (image fantôme du glisser, captures, tests).
    func cgImage() -> CGImage? {
        surface.lock(options: .readOnly, seed: nil)
        defer { surface.unlock(options: .readOnly, seed: nil) }
        let space = IOSurfaceCopyValue(surface, kIOSurfaceColorSpace).flatMap { CGColorSpace(propertyListPlist: $0) }
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        return CGContext(data: surface.baseAddress, width: surface.width, height: surface.height, bitsPerComponent: 8,
                         bytesPerRow: surface.bytesPerRow, space: space, bitmapInfo: ImageStore.bgra)?.makeImage()
    }
}

/// Exécute un bloc sur le fil principal, même pendant une boucle imbriquée (feuille modale, attente d'un test).
nonisolated func onMain(_ block: @escaping @MainActor () -> Void) {
    CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { MainActor.assumeIsolated(block) }
    CFRunLoopWakeUp(CFRunLoopGetMain())
}

/// Ce que le fragment d'une ligne image dessine : l'image réduite à sa taille, ou un cadre gris.
nonisolated final class ImageDisplay: NSObject, @unchecked Sendable {
    enum State {
        case ready
        /// Introuvable : un cadre gris avec son nom.
        case missing
        /// Taille pas encore connue (web, iCloud, recherche dans le Space) : un cadre gris provisoire.
        case loading
        /// Image du web non téléchargée (réglage Remote Images) : dessinée comme `missing`, avec une mention.
        case blocked
    }

    /// Marge au-dessus et au-dessous de l'image, dans sa ligne.
    static let margin: CGFloat = 4
    static let missingHeight: CGFloat = 44
    static let loadingHeight: CGFloat = 160

    let location: ImageLocation?
    let name: String
    let size: CGSize
    let state: State
    /// Côté le plus long de l'image réduite, en pixels (taille affichée × échelle de l'écran).
    let maxPixel: Int
    /// La taille en pixels d'écran du cadre, à laquelle l'image est décodée (une réduction seulement, Q180).
    let exactPixels: CGSize?
    weak var controller: EditorController?

    init(location: ImageLocation?, name: String, size: CGSize, state: State, maxPixel: Int, exactPixels: CGSize? = nil,
         controller: EditorController?) {
        self.location = location
        self.name = name
        self.size = size
        self.state = state
        self.maxPixel = maxPixel
        self.exactPixels = exactPixels
        self.controller = controller
    }

    var lineHeight: CGFloat { size.height + 2 * Self.margin }

    /// L'image réduite, si elle est prête (dans le cache).
    @MainActor var readyBitmap: Bitmap? {
        guard state == .ready, let location else { return nil }
        return ImageStore.shared.bitmap(location, maxPixel: maxPixel, exact: exactPixels)
    }
}
