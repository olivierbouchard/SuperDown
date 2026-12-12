import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Issue #20 (captures floues) dans l'éditeur : une image trop large est réduite à la colonne (Q180), décodée
/// exactement à sa taille en pixels d'écran, posée sur la grille des pixels et affichée sans lissage ; décodée de
/// nouveau quand la fenêtre change d'écran ; un double-clic l'ouvre à 100 % dans une fenêtre (Q178, jamais affichée
/// ici : la présentation est remplacée), fermée par Escape ou ⌘W. L'échelle de l'écran est imposée (1 ou 2).
@MainActor @Suite(.serialized) struct CapturesNettesEditeurTests {
    static let texte = "Avant\n\n![](Page/capture.png)\n\nAprès"

    /// Une page avec une capture de 1182 × 800 px à 72 ppp, dans une fenêtre hors écran (jamais affichée), prête.
    func page(_ texte: String = Self.texte, image: (Int, Int) = (1182, 800),
              echelle: CGFloat? = nil) throws -> (EditorController, NSWindow, PageAvecImages, [ImageViewerWindow]) {
        let p = try PageAvecImages()
        try p.image("Page/capture.png", image.0, image.1)
        let e = p.editeur(texte, largeur: 900)
        e.imageScaleOverride = echelle
        _ = e.snapshotPNG(width: 900)
        e.attendreImages()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled],
                         backing: .buffered, defer: false)
        w.contentView = e.scrollView
        e.scrollView.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        e.finishStyling()
        mettreEnPage(e)
        e.attendreImages()
        mettreEnPage(e)
        #expect(!w.isVisible)
        return (e, w, p, [])
    }

    func mettreEnPage(_ e: EditorController) {
        guard let lm = e.textView.textLayoutManager else { return }
        lm.ensureLayout(for: lm.documentRange)
        lm.textViewportLayoutController.layoutViewport()
        e.textView.layoutSubtreeIfNeeded()
    }

    func doubleClic(_ e: EditorController, _ point: CGPoint, clics: Int = 2) -> NSEvent {
        NSEvent.mouseEvent(with: .leftMouseDown, location: e.textView.convert(point, to: nil), modifierFlags: [],
                           timestamp: 0, windowNumber: e.textView.window?.windowNumber ?? 0, context: nil,
                           eventNumber: 0, clickCount: clics, pressure: 1)!
    }

    func touche(_ w: NSWindow, _ caracteres: String, code: UInt16, commande: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: commande ? .command : [], timestamp: 0,
                         windowNumber: w.windowNumber, context: nil, characters: caracteres,
                         charactersIgnoringModifiers: caracteres, isARepeat: false, keyCode: code)!
    }

    /// Attend que la fenêtre à 100 % soit présentée (l'image se décode en arrière-plan).
    func attendreFenetre(_ secondes: Double = 5, _ ouvertes: () -> [ImageViewerWindow]) {
        let fin = Date().addingTimeInterval(secondes)
        while ouvertes().isEmpty, Date() < fin { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    // MARK: Réduite à la colonne, sans second rééchantillonnage (Q180)

    /// L'image montrée par la vue : taille de sa surface, filtre, et si son cadre tombe sur la grille des pixels.
    func rendu(_ e: EditorController, echelle: CGFloat) throws -> (surface: CGSize, filtre: CALayerContentsFilter?, grille: Bool, cadre: CGRect) {
        let vue = try #require(e.imageViews.first)
        let surface = try #require(vue.bitmap?.surface)
        vue.updateLayer()
        let f = vue.frame
        let grille = [f.minX, f.minY, f.width, f.height].allSatisfy { abs(($0 * echelle).rounded() - $0 * echelle) < 0.001 }
        return (CGSize(width: surface.width, height: surface.height), vue.layer?.magnificationFilter, grille, f)
    }

    @Test func captureTropLargeReduiteALaColonne() throws {
        let (e, w, _, _) = try page(echelle: 1)
        defer { w.contentView = nil }
        #expect(e.imageAvailableWidth(line: 2) == 710)
        let bloc = try #require(e.imageBlock(line: 2))
        #expect(bloc.frame.size == CGSize(width: 710, height: 481))
        // Écran 1x : décodée à 710 × 481 px, posée sur la grille des pixels, sans lissage (aucun second passage).
        let r = try rendu(e, echelle: 1)
        #expect(r.surface == CGSize(width: 710, height: 481))
        #expect(r.grille, "cadre \(r.cadre)")
        #expect(r.filtre == .nearest)
    }

    @Test func decodeeExactementSurRetina() throws {
        // 2000 × 1001 dans 710 pt : 710 × 355 pt, soit 1420 × 710 px. Réduite d'après son côté le plus long seulement,
        // elle ferait 1420 × 711 px et serait étirée d'un pixel par Core Animation.
        let (e, w, _, _) = try page(image: (2000, 1001), echelle: 2)
        defer { w.contentView = nil }
        let bloc = try #require(e.imageBlock(line: 2))
        #expect(bloc.frame.size == CGSize(width: 710, height: 355))
        let r = try rendu(e, echelle: 2)
        #expect(r.surface == CGSize(width: 1420, height: 710))
        #expect(r.grille, "cadre \(r.cadre)")
        #expect(r.filtre == .nearest)
    }

    @Test func pasAgrandieAuDecodage() throws {
        // 1182 px montrés sur 710 pt en Retina (1420 px) : décodée à sa taille (1182 px), jamais agrandie en mémoire ;
        // Core Animation l'agrandit, lissée.
        let (e, w, _, _) = try page(echelle: 2)
        defer { w.contentView = nil }
        let r = try rendu(e, echelle: 2)
        #expect(r.surface == CGSize(width: 1182, height: 800))
        #expect(r.filtre == .linear)
    }

    @Test func autreEcranAutreDecodage() throws {
        // Décodée pour un écran Retina, puis la fenêtre passe sur un écran 1x : décodée de nouveau à 710 px (sinon
        // Core Animation réduirait 1182 px à 710, sans le soin du décodage : flou).
        let (e, w, _, _) = try page(image: (2000, 1001), echelle: 2)
        defer { w.contentView = nil }
        #expect(try rendu(e, echelle: 2).surface == CGSize(width: 1420, height: 710))
        e.imageScaleOverride = 1
        e.textView.viewDidChangeBackingProperties()
        mettreEnPage(e)
        e.attendreImages()
        mettreEnPage(e)
        let un = try rendu(e, echelle: 1)
        #expect(un.surface == CGSize(width: 710, height: 355))
        #expect(un.filtre == .nearest)
        // Et retour sur l'écran Retina.
        e.imageScaleOverride = 2
        e.textView.viewDidChangeBackingProperties()
        mettreEnPage(e)
        e.attendreImages()
        mettreEnPage(e)
        #expect(try rendu(e, echelle: 2).surface == CGSize(width: 1420, height: 710))
    }

    @Test func largeurDemandeePlafonneeEtLisseeQuandEtiree() throws {
        let (e, w, _, _) = try page("Avant\n\n<img src=\"Page/capture.png\" width=\"300\">\n\nAprès")
        defer { w.contentView = nil }
        let bloc = try #require(e.imageBlock(line: 2))
        #expect(bloc.frame.size == CGSize(width: 300, height: 203))
        // Décodée à sa taille à l'écran : pixel pour pixel elle aussi.
        let vue = try #require(e.imageViews.first)
        vue.updateLayer()
        #expect(vue.layer?.magnificationFilter == .nearest)
        // Étirée pendant qu'on tire une poignée (image déjà prête, pas redécodée) : lissée.
        e.updateImageHover(at: milieu(bloc.frame))
        let h = try #require(e.imageHandles.first { $0.side == .right })
        let depart = milieu(h.frame)
        e.beginImageResize(.right, at: depart)
        e.updateImageResize(at: CGPoint(x: depart.x + 100, y: depart.y))
        mettreEnPage(e)
        let etiree = try #require(e.imageViews.first)
        #expect(etiree.frame.width > 300)
        etiree.updateLayer()
        #expect(etiree.layer?.magnificationFilter == .linear)
        e.cancelImageResize()
    }

    // MARK: Double-clic à 100 %

    @Test func doubleClicOuvreLImageATailleReelle() throws {
        let (e, w, _, _) = try page()
        defer { w.contentView = nil }
        var ouvertes: [ImageViewerWindow] = []
        e.presentImageViewer = { ouvertes.append($0) }
        let centre = milieu(try #require(e.imageBlock(line: 2)).frame)
        e.textView.mouseDown(with: doubleClic(e, centre))
        attendreFenetre { ouvertes }
        let f = try #require(ouvertes.first)
        defer { f.close() }
        #expect(!f.isVisible)
        #expect(f.title == "capture.png")
        // 1 pixel d'image = 1 pixel d'écran, selon l'échelle de l'écran de la fenêtre.
        let vue = try #require(f.imageView)
        #expect(vue.frame.size == ImageScale.actualSize(pixels: CGSize(width: 1182, height: 800), backingScale: f.backingScaleFactor))
        #expect(vue.pixelSize == CGSize(width: 1182, height: 800))
        #expect(vue.layer?.magnificationFilter == .nearest)
        // Le texte n'a pas changé.
        #expect(e.text == Self.texte)
    }

    @Test func unSeulClicNOuvreRien() throws {
        let (e, w, _, _) = try page()
        defer { w.contentView = nil }
        var ouvertes: [ImageViewerWindow] = []
        e.presentImageViewer = { ouvertes.append($0) }
        let centre = milieu(try #require(e.imageBlock(line: 2)).frame)
        // Un simple clic (qui irait ensuite à NSTextView : sélection, poignées) n'est pas pris par l'image.
        #expect(!e.openImageOnDoubleClick(doubleClic(e, centre, clics: 1), at: centre))
        // À côté de l'image, un double-clic n'est pas pris non plus (il sélectionne un mot).
        #expect(!e.openImageOnDoubleClick(doubleClic(e, centre), at: CGPoint(x: centre.x, y: 5)))
        attendreFenetre(0.5) { ouvertes }
        #expect(ouvertes.isEmpty)
    }

    @Test func imageDuWebBloqueeNeSOuvrePas() throws {
        let (e, w, _, _) = try page("Avant\n\n![](https://exemple.invalid/capture.png)\n\nAprès")
        defer { w.contentView = nil }
        e.theme.remoteImages = .never
        mettreEnPage(e)
        var ouvertes: [ImageViewerWindow] = []
        e.presentImageViewer = { ouvertes.append($0) }
        let bloc = try #require(e.imageBlock(line: 2))
        #expect(bloc.display.state == .blocked)
        #expect(!e.openImageOnDoubleClick(doubleClic(e, milieu(bloc.frame)), at: milieu(bloc.frame)))
        attendreFenetre(0.5) { ouvertes }
        #expect(ouvertes.isEmpty)
    }

    @Test func escapeEtCommandeWFerment() throws {
        let (e, w, _, _) = try page()
        defer { w.contentView = nil }
        var ouvertes: [ImageViewerWindow] = []
        e.presentImageViewer = { ouvertes.append($0) }
        let centre = milieu(try #require(e.imageBlock(line: 2)).frame)
        e.textView.mouseDown(with: doubleClic(e, centre))
        attendreFenetre { ouvertes }
        let f = try #require(ouvertes.first)
        #expect(ImageViewerWindow.open.contains { $0 === f })
        f.keyDown(with: touche(f, "\u{1b}", code: 53))
        #expect(!ImageViewerWindow.open.contains { $0 === f }, "Escape la ferme")

        e.textView.mouseDown(with: doubleClic(e, centre))
        attendreFenetre { ouvertes.count > 1 ? ouvertes : [] }
        let g = try #require(ouvertes.last)
        #expect(g !== f)
        #expect(g.performKeyEquivalent(with: touche(g, "w", code: 13, commande: true)))
        #expect(!ImageViewerWindow.open.contains { $0 === g }, "⌘W la ferme")
    }
}
