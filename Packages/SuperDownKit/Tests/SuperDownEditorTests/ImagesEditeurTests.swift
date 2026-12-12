import AppKit
import CoreVideo
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SuperDownEditor
@testable import SuperDownCore

/// Un dossier temporaire avec une page `Page.md` et des images générées (rien de personnel).
@MainActor
struct PageAvecImages {
    let dossier: URL
    var page: URL { dossier.appendingPathComponent("Page.md") }

    init() throws {
        dossier = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-img-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dossier.appendingPathComponent("Page"), withIntermediateDirectories: true)
    }

    /// Une image unie de `l` × `h` pixels, au format PNG (ou JPEG), avec sa résolution (ppp).
    @discardableResult
    func image(_ chemin: String, _ l: Int, _ h: Int, rouge: Bool = true, ppp: Double = 72, type: UTType = .png) throws -> URL {
        let url = dossier.appendingPathComponent(chemin)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)
        let ctx = CGContext(data: nil, width: l, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: rouge ? 1 : 0, green: 0, blue: rouge ? 0 : 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: l, height: h))
        let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImagePropertyDPIWidth: ppp, kCGImagePropertyDPIHeight: ppp] as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        return url
    }

    func editeur(_ texte: String, caret: Int = 0, largeur: CGFloat = 900) -> EditorController {
        let e = SuperDownEditorTests.editeur(texte, caret: caret)
        e.textView.setFrameSize(NSSize(width: largeur, height: 600))
        e.documentURL = page
        return e
    }
}

@MainActor
extension EditorController {
    /// La hauteur imposée à la ligne `l` (ligne image).
    func hauteurLigne(_ l: Int) -> CGFloat {
        let ps = storage.attribute(.paragraphStyle, at: analysis.lines.starts[l], effectiveRange: nil) as? NSParagraphStyle
        return ps?.minimumLineHeight ?? 0
    }

    func affichage(_ l: Int) -> ImageDisplay? {
        (storage.attribute(.superDownBlock, at: analysis.lines.starts[l], effectiveRange: nil) as? BlockDecoration)?.image
    }

    /// Attend la fin des préparations d'images (décodage en arrière-plan).
    func attendreImages(_ secondes: Double = 5) {
        let fin = Date().addingTimeInterval(secondes)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        while ImageStore.shared.pendingCount > 0, Date() < fin { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
}

/// Une couleur de l'image rendue (fraction de la largeur et de la hauteur).
func couleur(_ png: Data, _ x: CGFloat, _ y: CGFloat) -> (r: Int, g: Int, b: Int) {
    let rep = NSBitmapImageRep(data: png)!
    let c = rep.colorAt(x: Int(x * CGFloat(rep.pixelsWide)), y: Int(y * CGFloat(rep.pixelsHigh)))!.usingColorSpace(.sRGB)!
    return (Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
}

@MainActor @Suite(.serialized) struct ImagesEditeurTests {
    let m = ImageDisplay.margin

    @Test func hauteurDeLaLigneAvantLeDecodage() throws {
        let p = try PageAvecImages()
        try p.image("Page/petite.png", 400, 200)
        try p.image("Page/grande.png", 2000, 1000)
        try p.image("Page/retina.png", 400, 200, ppp: 144)
        let e = p.editeur("![](Page/petite.png)\n\n![](Page/grande.png)\n\n<img src=\"Page/petite.png\" width=\"100\">\n\n![](Page/retina.png)")
        let colonne = e.columnWidth
        #expect(colonne == 710, "fenêtre de 900 : colonne de 720 moins les marges du conteneur")
        #expect(e.hauteurLigne(0) == 200 + 2 * m, "taille réelle, plus petite que la colonne")
        #expect(e.hauteurLigne(2) == (colonne / 2).rounded() + 2 * m, "réduite à la largeur de la colonne")
        #expect(e.hauteurLigne(4) == 50 + 2 * m, "largeur écrite en <img width> respectée")
        #expect(e.affichage(6)?.size == CGSize(width: 200, height: 100), "capture Retina (144 ppp) à sa taille d'écran")
        #expect(ImageStore.shared.pendingCount == 0, "rien n'est décodé avant d'être dessiné")
    }

    @Test func imageIntrouvableCadreGrisAvecSonNom() throws {
        let p = try PageAvecImages()
        let e = p.editeur("![](Page/absente%20ici.png)")
        #expect(e.affichage(0)?.state == .missing)
        #expect(e.affichage(0)?.name == "absente ici.png")
        #expect(e.hauteurLigne(0) == ImageDisplay.missingHeight + 2 * m)
    }

    @Test func imageDessineeApresSaPreparation() throws {
        let p = try PageAvecImages()
        try p.image("Page/rouge.png", 400, 300)
        let e = p.editeur("Avant\n\n![](Page/rouge.png)\n\nAprès")
        _ = e.snapshotPNG()
        e.attendreImages()
        let png = try #require(e.snapshotPNG())
        // Le centre de l'image : à gauche de la colonne (marge 90 + 5), au milieu de sa ligne.
        let ligne = try #require(e.cadre(ligne: 2))
        let c = couleur(png, (90 + 5 + 200) / 900, ligne.midY / e.textView.bounds.height)
        #expect(c.r > 200 && c.g < 100 && c.b < 100, "l'image est dessinée : \(c)")
        // Alignée sur le texte : rien de rouge juste à gauche de la colonne (marge 90 + 5).
        let bord = couleur(png, (90 + 3) / 900, ligne.midY / e.textView.bounds.height)
        #expect(bord.r < 100, "l'image commence avec le texte : \(bord)")
        #expect(e.textView.textLayoutManager != nil, "toujours en TextKit 2")
    }

    @Test func vignetteReduiteALaTailleAffichee() throws {
        let p = try PageAvecImages()
        try p.image("Page/photo.jpg", 4000, 3000, type: .jpeg)
        let e = p.editeur("![](Page/photo.jpg)")
        _ = e.snapshotPNG()
        e.attendreImages()
        let d = try #require(e.affichage(0))
        let bitmap = try #require(ImageStore.shared.bitmap(d.location!, maxPixel: d.maxPixel, exact: d.exactPixels))
        #expect(d.size.width == 710)
        #expect(bitmap.surface.width <= Int(710 * 2), "réduite à l'écran : \(bitmap.surface.width) px au lieu de 4000")
        // Décodée par la lecture directe (JPEG à 1/2, puis réduit dans notre IOSurface BGRA) et non par la réduction
        // toute faite d'ImageIO, qui laissait des surfaces graphiques (pic de RAM, 151 → 137 Mo au banc).
        #expect(bitmap.surface.pixelFormat == kCVPixelFormatType_32BGRA)
        #expect(ImageStore.shared.cache.totalCostLimit == 50 << 20)
        ImageStore.shared.purge()
        #expect(ImageStore.shared.bitmap(d.location!, maxPixel: d.maxPixel, exact: d.exactPixels) == nil, "vidé si macOS manque de mémoire")
    }

    @Test func facteurDeSousEchantillonnage() {
        // Le JPEG est décodé directement à 1/2, 1/4 ou 1/8, sans descendre sous la taille demandée.
        #expect(ImageStore.subsampleFactor(longest: 4000, maxPixel: 1420) == 2)
        #expect(ImageStore.subsampleFactor(longest: 4000, maxPixel: 900) == 4)
        #expect(ImageStore.subsampleFactor(longest: 12000, maxPixel: 700) == 8)
        #expect(ImageStore.subsampleFactor(longest: 1000, maxPixel: 1420) == 1)
        #expect(ImageStore.subsampleFactor(longest: 2000, maxPixel: 1000) == 2)
    }

    @Test func orientationDeLaPhotoAppliquee() throws {
        // Une photo prise en portrait : pixels en paysage (40 × 20), orientation EXIF 6 (tournée de 90°).
        let p = try PageAvecImages()
        let url = p.dossier.appendingPathComponent("Page/portrait.jpg")
        let ctx = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20)) // moitié gauche rouge
        ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 20, y: 0, width: 20, height: 20)) // moitié droite bleue
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImagePropertyOrientation: 6] as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        let image = try #require(ImageStore.decode(CGImageSourceCreateWithURL(url as CFURL, nil), maxPixel: 1000))
        #expect((image.width, image.height) == (20, 40), "tournée : en portrait")
        // Orientation 6 : le haut de l'image affichée est le côté gauche des pixels (rouge).
        let haut = pixel(image, x: 10, y: 3), bas = pixel(image, x: 10, y: 36)
        #expect(haut.r > 180 && haut.b < 90, "haut rouge : \(haut)")
        #expect(bas.b > 180 && bas.r < 90, "bas bleu : \(bas)")
    }

    @Test func gifAnimePremiereImageSeulement() throws {
        let p = try PageAvecImages()
        let url = p.dossier.appendingPathComponent("Page/anim.gif")
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 2, nil)!
        for rouge in [true, false] {
            let ctx = CGContext(data: nil, width: 20, height: 10, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(red: rouge ? 1 : 0, green: 0, blue: rouge ? 0 : 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 10))
            CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        }
        #expect(CGImageDestinationFinalize(dest))
        let e = p.editeur("![](Page/anim.gif)")
        _ = e.snapshotPNG()
        e.attendreImages()
        let d = try #require(e.affichage(0))
        #expect(d.size == CGSize(width: 20, height: 10))
        let bitmap = try #require(ImageStore.shared.bitmap(d.location!, maxPixel: d.maxPixel, exact: d.exactPixels))
        // La première image (rouge), pas la seconde (bleue).
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(try #require(bitmap.cgImage()), in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let px = ctx.data!.assumingMemoryBound(to: UInt8.self)
        #expect(px[0] > 200 && px[2] < 60, "première image : \(px[0]) \(px[1]) \(px[2])")
    }

    @Test func largeurDeLaFenetreSuivie() throws {
        let p = try PageAvecImages()
        try p.image("Page/grande.png", 2000, 1000)
        let e = p.editeur("![](Page/grande.png)")
        #expect(e.hauteurLigne(0) == 355 + 2 * m)
        e.textView.setFrameSize(NSSize(width: 500, height: 600))
        #expect(e.hauteurLigne(0) == ((500 - 96 - 10) / 2).rounded() + 2 * m, "fenêtre plus étroite : image plus petite")
    }

    @Test func curseurSurLImageLaSelectionne() throws {
        let p = try PageAvecImages()
        try p.image("Page/a.png", 40, 20)
        let s = "Avant\n\n![](Page/a.png)"
        let e = p.editeur(s, caret: 5)
        let couleurNormale = e.textView.insertionPointColor
        e.textView.moveRight(nil)
        #expect(e.textView.selectedRange().location == (s as NSString).length)
        #expect(e.textView.insertionPointColor == .clear, "pas de curseur clignotant sur une image sélectionnée")
        e.textView.moveLeft(nil)
        #expect(e.textView.selectedRange().location == 5)
        #expect(e.textView.insertionPointColor == couleurNormale)
        // Le texte d'une image sélectionné (⌘Z qui la remet le sélectionne dans l'app) : l'image est sélectionnée.
        e.textView.setSelectedRange(NSRange(location: 7, length: 15))
        #expect(e.textView.selectedRange() == NSRange(location: 22, length: 0))
        e.textView.setSelectedRange(NSRange(location: 5, length: 17))
        #expect(e.textView.selectedRange() == NSRange(location: 22, length: 0), "avec la ligne vide d'avant (⌘Z après Retour arrière)")
        e.textView.setSelectedRange(NSRange(location: 2, length: 10))
        #expect(e.textView.selectedRange().length > 0, "une sélection qui part du texte d'avant reste une sélection")
    }

    @Test func retourArriereEnleveLImageEtGardeLeFichier() throws {
        let p = try PageAvecImages()
        let fichier = try p.image("Page/a.png", 40, 20)
        let s = "Avant\n\n![](Page/a.png)"
        let e = p.editeur(s, caret: (s as NSString).length)
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        e.textView.deleteBackward(nil)
        #expect(e.text == "Avant")
        #expect(FileManager.default.fileExists(atPath: fichier.path), "le fichier image reste sur le disque")
        undo.undo()
        #expect(e.text == s, "⌘Z remet l'image")
        #expect(e.textView.selectedRange() == NSRange(location: (s as NSString).length, length: 0), "et la sélectionne")
        e.textView.insertNewline(nil)
        #expect(e.text == s + "\n\n", "Entrée après ⌘Z écrit sous l'image, sans l'effacer")
    }

    @Test func frappeSurLImageEcritDessous() throws {
        let p = try PageAvecImages()
        let s = "![](Page/a.png)"
        let e = p.editeur(s, caret: (s as NSString).length)
        e.taper("x*")
        #expect(e.text == "![](Page/a.png)\n\nx*")
        let f = p.editeur(s, caret: (s as NSString).length)
        f.taper("/")
        #expect(f.slash != nil, "le menu « / » s'ouvre sur la nouvelle ligne")
        #expect(f.text == "![](Page/a.png)\n\n/")
    }

    @Test func collerUneImage() throws {
        let p = try PageAvecImages()
        let source = try p.image("source.png", 8, 4)
        let pb = NSPasteboard(name: NSPasteboard.Name("superdown-test-\(UUID().uuidString)"))
        pb.clearContents()
        pb.setData(try Data(contentsOf: source), forType: .png)
        let e = p.editeur("Texte", caret: 5)
        #expect(e.textView.canPasteImages(from: pb), "Edit › Paste reste actif avec une image seule")
        #expect(e.insertImages(from: pb))
        let ns = e.text as NSString
        let lien = try #require(try NSRegularExpression(pattern: #"^Texte\n\n!\[\]\(Page/(image-\d{8}-\d{6}\.png)\)$"#)
            .firstMatch(in: e.text, range: NSRange(location: 0, length: ns.length)))
        let nom = ns.substring(with: lien.range(at: 1))
        #expect(try Data(contentsOf: p.dossier.appendingPathComponent("Page/" + nom)) == Data(contentsOf: source), "octets gardés")
        #expect(e.textView.selectedRange().location == ns.length, "l'image ajoutée est sélectionnée")
        pb.releaseGlobally()
    }

    @Test func glisserDesFichiersImages() throws {
        let p = try PageAvecImages()
        let a = try p.image("ailleurs/vue du lac.png", 8, 4)
        let b = try p.image("ailleurs/plan.jpg", 8, 4, type: .jpeg)
        let pb = NSPasteboard(name: NSPasteboard.Name("superdown-test-\(UUID().uuidString)"))
        pb.clearContents()
        pb.writeObjects([a as NSURL, b as NSURL])
        let e = p.editeur("")
        #expect(e.insertImages(from: pb))
        #expect(e.text == "![](Page/vue%20du%20lac.png)\n\n![](Page/plan.jpg)")
        #expect(FileManager.default.fileExists(atPath: a.path), "copiée, jamais déplacée")
        pb.releaseGlobally()
    }

    @Test func pasDImageSansDossierNiPourDuTexte() throws {
        let p = try PageAvecImages()
        let source = try p.image("source.png", 8, 4)
        let pb = NSPasteboard(name: NSPasteboard.Name("superdown-test-\(UUID().uuidString)"))
        pb.clearContents()
        pb.setData(try Data(contentsOf: source), forType: .png)
        let e = editeur("x")
        #expect(!e.textView.canPasteImages(from: pb))
        #expect(!e.insertImages(from: pb), "document jamais enregistré : pas de dossier pour l'image")
        #expect(e.text == "x")
        pb.clearContents()
        pb.setData(try Data(contentsOf: source), forType: .tiff)
        pb.setData(Data("{\\rtf1 a}".utf8), forType: .rtf)
        let f = p.editeur("x")
        #expect(!f.insertImages(from: pb), "un texte mis en forme qui contient une image reste un texte")
        pb.releaseGlobally()
    }

    @Test func collerDansUnDocumentJamaisEnregistre() throws {
        let p = try PageAvecImages()
        let source = try p.image("source.png", 8, 4)
        let pb = NSPasteboard(name: NSPasteboard.Name("superdown-test-\(UUID().uuidString)"))
        pb.clearContents()
        pb.setData(try Data(contentsOf: source), forType: .png)
        // Enregistrement accepté : l'image est rangée à côté du fichier choisi, puis collée.
        let e = editeur("Texte", caret: 5)
        var demandes = 0
        e.saveBeforeAddingImages = { fini in
            demandes += 1
            e.documentURL = p.page
            fini(true)
        }
        #expect(e.textView.canPasteImages(from: pb), "Edit › Paste actif : on proposera d'enregistrer")
        #expect(e.insertImages(from: pb))
        #expect(demandes == 1, "on propose d'enregistrer d'abord")
        #expect(e.text.hasPrefix("Texte\n\n![](Page/image-"))
        let nom = String(e.text.dropFirst("Texte\n\n![](Page/".count).dropLast())
        #expect(FileManager.default.fileExists(atPath: p.dossier.appendingPathComponent("Page/" + nom).path))
        // Enregistrement annulé : rien n'est collé, rien n'est écrit.
        let f = editeur("Texte", caret: 5)
        f.saveBeforeAddingImages = { fini in fini(false) }
        #expect(f.insertImages(from: pb))
        #expect(f.text == "Texte")
        pb.releaseGlobally()
    }

    @Test func commandeImageDuMenuSlash() throws {
        let p = try PageAvecImages()
        let a = try p.image("ailleurs/plan du jardin.png", 8, 4)
        let b = try p.image("ailleurs/vue.jpg", 8, 4, type: .jpeg)
        // Le sélecteur de fichier (images seulement) rend deux images : ajoutées comme un glisser.
        let e = p.editeur("Avant", caret: 5)
        e.taper("\n")
        var types: [UTType] = []
        e.chooseImageFiles = { allowed, done in
            types = allowed
            done([a, b])
        }
        e.taper("/image")
        #expect(e.slash?.selectedItem?.action == .image)
        e.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(e.slash == nil)
        #expect(types == [.image], "images seulement")
        #expect(e.text == "Avant\n\n![](Page/plan%20du%20jardin.png)\n\n![](Page/vue.jpg)")
        #expect(FileManager.default.fileExists(atPath: p.dossier.appendingPathComponent("Page/vue.jpg").path))
        // Sélecteur annulé : le « /image » tapé disparaît, rien d'autre ne change.
        let f = p.editeur("Avant", caret: 5)
        f.taper("\n")
        f.chooseImageFiles = { _, done in done([]) }
        f.taper("/photo")
        f.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(f.text == "Avant\n\n")
        // Document jamais enregistré : on propose d'abord de l'enregistrer.
        let g = editeur("", caret: 0)
        g.chooseImageFiles = { _, done in done([a]) }
        g.saveBeforeAddingImages = { fini in
            g.documentURL = p.page
            fini(true)
        }
        g.taper("/image")
        g.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(g.text == "![](Page/plan%20du%20jardin-2.png)")
    }

    @Test func etiquetteDansUnePhraseEtCommandeClic() throws {
        let p = try PageAvecImages()
        try p.image("Page/a.png", 8, 4)
        let s = "Voir ![le plan](Page/a.png) ici"
        let e = p.editeur(s)
        let i = (s as NSString).range(of: "le plan").location
        #expect(e.storage.attribute(.superDownImage, at: i, effectiveRange: nil) as? String == "Page/a.png")
        #expect(e.imageLocation(atCharacter: i) == .file(p.dossier.appendingPathComponent("Page/a.png")))
        #expect(e.imageLocation(atCharacter: 1) == nil)
    }

    @Test func syntaxeObsidianTrouveeDansLeSpace() throws {
        let p = try PageAvecImages()
        try p.image("Pièces jointes/photo.png", 60, 30)
        let e = p.editeur("![[photo.png]]")
        e.spaceRoots = [p.dossier]
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        #expect(e.affichage(0)?.state == .ready)
        #expect(e.affichage(0)?.size == CGSize(width: 60, height: 30))
        #expect(e.text == "![[photo.png]]", "jamais réécrite en markdown standard")
    }

    @Test func imageDuWebNonTelechargeeAvantLeDessin() throws {
        let p = try PageAvecImages()
        let e = p.editeur("![](https://exemple.invalid/a.png)")
        e.theme.remoteImages = .always // page hors d'un Space : bloquée d'office (Q100, `SecuriteLiensEditeurTests`)
        let d = try #require(e.affichage(0))
        #expect(d.location == .remote(URL(string: "https://exemple.invalid/a.png")!))
        #expect(d.state == .loading)
        #expect(ImageStore.shared.pendingCount == 0)
    }

    @Test func ouvrirNeModifieRien() throws {
        let p = try PageAvecImages()
        try p.image("Page/a.png", 40, 20)
        let corpus = [
            "![](Page/a.png)", "![alt](<Page/a.png> \"titre\")", "Voir ![x](Page/a.png) et ![[a.png]]\r\n\r\nfin",
            "<img src=\"Page/a.png\" width=\"20\">\n", "- ![](Page/a.png)\n- b", "> ![](https://exemple.invalid/x.png)",
            "![[a.png|10]]", "![](Page/a%20b.png)", "![](Pagé/é.png)",
        ]
        for s in corpus {
            let e = p.editeur(s)
            _ = e.snapshotPNG()
            e.attendreImages()
            #expect(e.text == s)
        }
    }
}

@MainActor
extension EditorController {
    /// Le cadre de la ligne `l` dans la zone de texte (après mise en page).
    func cadre(ligne l: Int) -> CGRect? {
        guard let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage,
              let loc = cs.location(cs.documentRange.location, offsetBy: analysis.lines.starts[l]) else { return nil }
        lm.ensureLayout(for: lm.documentRange)
        guard let f = lm.textLayoutFragment(for: loc)?.layoutFragmentFrame else { return nil }
        return f.offsetBy(dx: textView.textContainerOrigin.x, dy: textView.textContainerOrigin.y)
    }
}

/// La couleur d'un pixel d'une image (x, y depuis le haut à gauche).
func pixel(_ image: CGImage, x: Int, y: Int) -> (r: Int, g: Int, b: Int) {
    let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
    let i = (y * image.width + x) * 4
    return (Int(p[i]), Int(p[i + 1]), Int(p[i + 2]))
}
