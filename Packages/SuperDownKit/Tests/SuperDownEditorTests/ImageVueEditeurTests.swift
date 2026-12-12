import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Une image en bloc est montrée par sa propre vue (`ImageBlockView`), dont le calque affiche directement l'image
/// réduite du cache : le bloc de TextKit ne la redessine plus dans sa surface (12 Mo par image de la largeur de la
/// colonne sur le second Mac, en demi-flottants ; décision Q22).
@MainActor @Suite(.serialized) struct ImageVueEditeurTests {
    let m = ImageDisplay.margin

    /// L'éditeur dans une fenêtre hors écran (jamais affichée), affiché comme Core Animation le ferait.
    func dansUneFenetre(_ e: EditorController, hauteur: CGFloat = 800) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: hauteur), styleMask: [.titled],
                         backing: .buffered, defer: false)
        w.contentView = e.scrollView
        e.scrollView.frame = NSRect(x: 0, y: 0, width: 900, height: hauteur)
        e.scrollView.wantsLayer = true
        afficher(w)
        return w
    }

    /// Une image à l'écran : mise en page des vues, puis des calques, dessin ; puis la boucle d'évènements.
    func afficher(_ w: NSWindow) {
        w.displayIfNeeded()
        func calques(_ l: CALayer) { l.layoutIfNeeded(); l.displayIfNeeded(); for s in l.sublayers ?? [] { calques(s) } }
        if let l = w.contentView?.layer { calques(l) }
        CATransaction.flush()
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }

    func vues(_ e: EditorController) -> [ImageBlockView] { e.textView.subviews.compactMap { $0 as? ImageBlockView } }

    /// Le fragment TextKit de la ligne `l`.
    func fragment(_ e: EditorController, ligne l: Int) -> BlockLayoutFragment? {
        guard let lm = e.textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage,
              let loc = cs.location(cs.documentRange.location, offsetBy: e.analysis.lines.starts[l]) else { return nil }
        return lm.textLayoutFragment(for: loc) as? BlockLayoutFragment
    }

    @Test func imageMontreeParSaVueALaPlaceDuBloc() throws {
        let p = try PageAvecImages()
        try p.image("Page/rouge.png", 400, 300)
        let e = p.editeur("Avant\n\n![](Page/rouge.png)\n\nAprès")
        let w = dansUneFenetre(e)
        e.attendreImages()
        afficher(w)
        let v = try #require(vues(e).first)
        #expect(vues(e).count == 1)
        let d = try #require(e.affichage(2))
        let bitmap = try #require(ImageStore.shared.bitmap(d.location!, maxPixel: d.maxPixel, exact: d.exactPixels))
        #expect(v.bitmap === bitmap, "la vue montre l'image réduite du cache")
        // L'IOSurface du cache elle-même, que Core Animation affiche telle quelle : une image CGImage donnée au calque y
        // était convertie puis recopiée (pic de 205 Mo au banc, mesuré), et la recopier nous-mêmes la faisait compter.
        #expect(v.layer?.contents as AnyObject? === bitmap.surface, "sans copie")
        #expect(!bitmap.isVolatile, "montrée : macOS ne peut pas la reprendre")
        let ligne = try #require(e.lineRect(2))
        #expect(v.frame == EditorController.pixelAligned(NSRect(x: ligne.minX, y: ligne.minY + m, width: d.size.width, height: d.size.height),
                                                    scale: e.imageBackingScale))
        // Sous les blocs (la sélection et les puces du bloc passent dessus), au-dessus de rien d'autre à nous.
        let i = try #require(e.textView.subviews.firstIndex(of: v))
        let blocs = try #require(e.textView.subviews.firstIndex { $0.subviews.contains { b in b.layer?.sublayers?.isEmpty == false } })
        #expect(i < blocs, "la vue d'image est sous les calques des blocs")
        #expect(v.hitTest(NSPoint(x: v.frame.midX, y: v.frame.midY)) == nil, "les clics vont à la zone de texte")
        // Le bloc ne garde qu'une surface étroite (marge des puces et des barres), plus celle de l'image.
        let f = try #require(fragment(e, ligne: 2))
        #expect(f.renderingSurfaceBounds.width < 50, "\(f.renderingSurfaceBounds)")
        // Et ne peint rien à la place de l'image (ni l'image, ni un cadre gris) : dessiné seul, l'endroit reste vide.
        let l = Int(f.layoutFragmentFrame.maxX) + 10, h = Int(f.layoutFragmentFrame.height)
        let ctx = try #require(CGContext(data: nil, width: l, height: h, bitsPerComponent: 8, bytesPerRow: l * 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        f.draw(at: CGPoint(x: f.layoutFragmentFrame.minX, y: 0), in: ctx)
        let px = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let centre = (h / 2) * l + Int(d.size.width / 2) + 5
        #expect(px[centre * 4 + 3] == 0, "rien de peint sur l'image : alpha \(px[centre * 4 + 3])")
        #expect(try #require(fragment(e, ligne: 0)).renderingSurfaceBounds.width > 600, "un paragraphe garde toute la largeur")

        // Image sortie du cache, bloc remis en page : le bloc redessine son cadre gris (et redemande l'image) ; la vue
        // garde dessous l'image qu'elle montrait : jamais de trou.
        ImageStore.shared.purge()
        e.restyleImageLines()
        w.displayIfNeeded()
        #expect(try #require(fragment(e, ligne: 2)).renderingSurfaceBounds.width > 600, "cadre gris dessiné par le bloc")
        #expect(vues(e).first?.bitmap === bitmap, "la vue garde son image")
        e.attendreImages()
        afficher(w)
        #expect(vues(e).count == 1, "l'image revient")
    }

    /// Le cache garde les images réduites dans des IOSurfaces volatiles : macOS peut les reprendre s'il manque de mémoire,
    /// et elles ne comptent pas dans la mémoire de l'app ; seules celles qu'une vue montre sont gardées.
    @Test func imagesDuCacheVolatilesSaufCellesMontrees() throws {
        let p = try PageAvecImages()
        try p.image("Page/a.png", 400, 300)
        let e = p.editeur("![](Page/a.png)")
        let w = dansUneFenetre(e)
        e.attendreImages()
        afficher(w)
        let d = try #require(e.affichage(0))
        let bitmap = try #require(ImageStore.shared.bitmap(d.location!, maxPixel: d.maxPixel, exact: d.exactPixels))
        #expect(!bitmap.isVolatile)
        // Une image préparée mais jamais montrée est volatile dès son arrivée dans le cache.
        var prete = false
        ImageStore.shared.load(d.location!, maxPixel: d.maxPixel / 2) { prete = true }
        e.attendreImages()
        #expect(prete)
        #expect(try #require(ImageStore.shared.bitmap(d.location!, maxPixel: d.maxPixel / 2)).isVolatile)
        e.isRaw = true
        afficher(w)
        #expect(vues(e).isEmpty)
        #expect(bitmap.isVolatile, "plus montrée : volatile")
        // Reprise par macOS : l'image n'est plus prête (le bloc redessine un cadre gris et la redemande).
        var etat = IOSurfacePurgeabilityState.purgeableEmpty
        bitmap.surface.setPurgeable(.purgeableEmpty, oldState: &etat)
        #expect(ImageStore.shared.bitmap(d.location!, maxPixel: d.maxPixel, exact: d.exactPixels) == nil, "reprise : plus dans le cache")
        e.isRaw = false
        afficher(w)
        e.attendreImages()
        afficher(w)
        #expect(vues(e).count == 1, "redécodée")
        // Page fermée (zone de texte hors de la fenêtre) : l'image redevient volatile.
        let montree = try #require(vues(e).first?.bitmap)
        #expect(!montree.isVolatile)
        w.contentView = nil
        #expect(montree.isVolatile, "plus montrée hors de la fenêtre")
    }

    /// Une image reprise par macOS juste avant d'être montrée : la vue reste vide (et le dit).
    @Test func vueSurUneImageReprise() throws {
        let surface = try #require(ImageStore.makeSurface(width: 8, height: 8, space: CGColorSpace(name: CGColorSpace.sRGB)!))
        let bitmap = Bitmap(surface)
        var etat = IOSurfacePurgeabilityState.purgeableEmpty
        surface.setPurgeable(.purgeableEmpty, oldState: &etat)
        let v = ImageBlockView()
        #expect(v.show(bitmap) == false)
        #expect(v.bitmap == nil)
        let bonne = Bitmap(try #require(ImageStore.makeSurface(width: 8, height: 8, space: CGColorSpace(name: CGColorSpace.sRGB)!)))
        #expect(v.show(bonne))
        #expect(v.bitmap === bonne && !bonne.isVolatile)
    }

    @Test func imageIntrouvableOuPasPreteDessineeParLeBloc() throws {
        let p = try PageAvecImages()
        let e = p.editeur("![](Page/absente.png)")
        _ = dansUneFenetre(e)
        #expect(vues(e).isEmpty)
        #expect(try #require(fragment(e, ligne: 0)).renderingSurfaceBounds.width > 600, "cadre gris dessiné par le bloc")
    }

    @Test func selectionDeLImageSurSaVue() throws {
        let p = try PageAvecImages()
        try p.image("Page/a.png", 400, 300)
        let s = "Avant\n\n![](Page/a.png)"
        let e = p.editeur(s, caret: 5)
        let w = dansUneFenetre(e)
        e.attendreImages()
        afficher(w)
        #expect(vues(e).first?.isSelected == false)
        e.textView.moveRight(nil)
        afficher(w)
        let v = try #require(vues(e).first)
        #expect(v.isSelected, "curseur sur la ligne de l'image : sélectionnée")
        #expect(v.selectionLayer.isHidden == false)
        e.textView.moveLeft(nil)
        afficher(w)
        #expect(vues(e).first?.isSelected == false)
        #expect(vues(e).first?.selectionLayer.isHidden == true)
    }

    @Test func modeBrutSansVue() throws {
        let p = try PageAvecImages()
        try p.image("Page/a.png", 400, 300)
        let e = p.editeur("![](Page/a.png)")
        let w = dansUneFenetre(e)
        e.attendreImages()
        afficher(w)
        #expect(vues(e).count == 1)
        e.isRaw = true
        afficher(w)
        #expect(vues(e).isEmpty, "mode brut : le texte du fichier, aucune image")
        e.isRaw = false
        afficher(w)
        #expect(vues(e).count == 1)
    }

    @Test func imageDansUneCitationEtUneListe() throws {
        let p = try PageAvecImages()
        try p.image("Page/a.png", 200, 100)
        let e = p.editeur("> ![](Page/a.png)\n\n- ![](Page/a.png)")
        let w = dansUneFenetre(e)
        e.attendreImages()
        afficher(w)
        let v = vues(e).sorted { $0.frame.minY < $1.frame.minY }
        #expect(v.count == 2)
        for (k, l) in [0, 2].enumerated() where k < v.count {
            let ligne = try #require(e.lineRect(l))
            // Posée sur la grille des pixels de l'écran (Q180).
            let attendu = EditorController.pixelAligned(CGRect(x: ligne.minX, y: ligne.minY + m, width: 0, height: 0),
                                                        scale: e.imageBackingScale)
            #expect(v[k].frame.origin == attendu.origin, "ligne \(l)")
        }
        #expect(v.first.map { $0.frame.minX > 90 + 5 + 10 } == true, "décalée comme le texte de la citation")
    }

    @Test func largeurDeLaFenetreSuivieParLaVue() throws {
        let p = try PageAvecImages()
        try p.image("Page/grande.png", 2000, 1000)
        let e = p.editeur("![](Page/grande.png)")
        let w = dansUneFenetre(e)
        e.attendreImages()
        afficher(w)
        #expect(vues(e).first?.frame.width == 710)
        w.setContentSize(NSSize(width: 500, height: 800))
        e.scrollView.frame = NSRect(x: 0, y: 0, width: 500, height: 800)
        afficher(w)
        e.attendreImages()
        afficher(w)
        let v = try #require(vues(e).first)
        let d = try #require(e.affichage(0))
        #expect(v.frame.size == d.size && d.size.width < 500, "\(v.frame) \(d.size)")
    }

    @Test func defilementLesVuesSuiventLesBlocsVisibles() throws {
        let p = try PageAvecImages()
        try p.image("Page/a.png", 400, 300)
        let texte = (1...12).map { "Paragraphe \($0)\n\n![](Page/a.png)" }.joined(separator: "\n\n")
        let e = p.editeur(texte)
        let w = dansUneFenetre(e, hauteur: 600)
        e.attendreImages()
        afficher(w)
        let haut = vues(e)
        #expect(!haut.isEmpty && haut.count < 6, "seulement les images autour de la partie visible : \(haut.count)")
        e.textView.scrollToEndOfDocument(nil)
        afficher(w)
        e.attendreImages()
        // La mise en page entière (0,3 s après l'ouverture) donne leur vraie hauteur aux blocs du haut : tout ce qui est
        // en dessous descend, les vues avec. Attendue ici : lancé seul, le test tombait sur elle ou non selon le temps.
        let fin = Date().addingTimeInterval(2)
        while e.wholeLayoutTimer != nil, Date() < fin { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        #expect(e.wholeLayoutTimer == nil, "mise en page entière faite")
        afficher(w)
        let bas = vues(e)
        #expect(!bas.isEmpty && bas.count < 6, "\(bas.count)")
        let visible = e.textView.visibleRect
        #expect(bas.contains { $0.frame.intersects(visible) }, "l'image du bas a sa vue")
        #expect(bas.allSatisfy { $0.frame.minY > 1000 }, "les vues du haut sont parties : \(bas.map(\.frame.minY))")
        // Chaque image visible (bloc dans la partie mise en page) a sa vue : aucun trou.
        for l in 0..<e.analysis.lines.count where e.analysis.styles[l].kind == .image {
            guard let r = e.lineRect(l), r.intersects(visible) else { continue }
            #expect(bas.contains { abs($0.frame.minY - (r.minY + m)) < 0.5 }, "ligne \(l)")
        }
    }

    @Test func imageFantomeEtCaptureContiennentLImage() throws {
        let p = try PageAvecImages()
        try p.image("Page/rouge.png", 400, 300)
        let e = p.editeur("Avant\n\n![](Page/rouge.png)\n\nAprès")
        let w = dansUneFenetre(e)
        e.attendreImages()
        afficher(w)
        // Comme l'image fantôme du glisser ⋮⋮ : la zone de texte dessinée hors calques (cacheDisplay).
        let v = try #require(vues(e).first)
        let rep = try #require(e.textView.bitmapImageRepForCachingDisplay(in: v.frame))
        e.textView.cacheDisplay(in: v.frame, to: rep)
        let c = try #require(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        #expect(c.redComponent > 0.8 && c.greenComponent < 0.4, "l'image est dans la capture : \(c)")
    }

    /// Une image affichée puis cachée (hide() appelé : devient volatile).
    /// Si macOS la purge pendant qu'elle est cachée, son retour à l'écran doit la recharger : jamais de surface vide montrée.
    @Test func imageCacheePuisPurgeeParMacOSDoitEtreRechargeeAuRetour() throws {
        let p = try PageAvecImages()
        try p.image("Page/a.png", 400, 300)
        let e = p.editeur("![](Page/a.png)")
        let w = dansUneFenetre(e)
        e.attendreImages()
        afficher(w)
        let v = try #require(vues(e).first)
        let bitmap = try #require(v.bitmap)
        #expect(!bitmap.isVolatile, "affichée : non-volatile")

        // 1. Cachée : hide() rend la surface volatile
        bitmap.hide()
        #expect(bitmap.isVolatile, "cachée : redevenue volatile")

        // 2. Sous pression mémoire, macOS purge la surface volatile
        var etat = IOSurfacePurgeabilityState.purgeableEmpty
        bitmap.surface.setPurgeable(.purgeableEmpty, oldState: &etat)
        #expect(bitmap.isEmpty, "purgée par macOS")

        // 3. Retour au premier plan : mise en page et réaffichage
        e.updateImageViews()
        afficher(w)
        e.attendreImages()
        afficher(w)

        // Exigences : image réaffichée, rechargée, non vide et protégée contre la purge
        let vueRetour = try #require(vues(e).first, "la vue doit être présente")
        let nouveauBitmap = try #require(vueRetour.bitmap, "un bitmap doit être attaché")
        #expect(nouveauBitmap !== bitmap, "un nouveau bitmap doit avoir remplacé la surface purgée")
        #expect(!nouveauBitmap.isEmpty, "la nouvelle surface ne doit pas être vide")
        #expect(!nouveauBitmap.isVolatile, "affichée : macOS ne peut plus la reprendre")
    }

    /// Le fragment ne doit pas dessiner de cadre de repli (gris ou sélection) pendant le rechargement d'une image existante.
    @Test func rechargementNePeintAucunCadreSurLImage() throws {
        let p = try PageAvecImages()
        try p.image("Page/a.png", 400, 300)
        let e = p.editeur("![](Page/a.png)", caret: 0)
        let w = dansUneFenetre(e)
        e.attendreImages()
        afficher(w)
        let f = try #require(fragment(e, ligne: 0))
        let d = try #require(e.affichage(0))
        // Purge du cache : l'image existe toujours sur disque mais readyBitmap est nil
        ImageStore.shared.purge()
        let l = Int(f.layoutFragmentFrame.maxX) + 10, h = Int(f.layoutFragmentFrame.height)
        let ctx = try #require(CGContext(data: nil, width: l, height: h, bitsPerComponent: 8, bytesPerRow: l * 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        f.draw(at: CGPoint(x: f.layoutFragmentFrame.minX, y: 0), in: ctx)
        let px = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let centre = (h / 2) * l + Int(d.size.width / 2) + 5
        #expect(px[centre * 4 + 3] == 0, "aucun repli dessiné sur l'image : alpha \(px[centre * 4 + 3])")
    }

    /// Une image cachée sans purge par macOS redevient non-volatile dès son réaffichage.
    @Test func imageCacheeSansPurgeRedevientNonVolatileAuRetour() throws {
        let p = try PageAvecImages()
        try p.image("Page/a.png", 400, 300)
        let e = p.editeur("![](Page/a.png)")
        let w = dansUneFenetre(e)
        e.attendreImages()
        afficher(w)
        let v = try #require(vues(e).first)
        let bitmap = try #require(v.bitmap)
        #expect(!bitmap.isVolatile)

        bitmap.hide()
        #expect(bitmap.isVolatile)

        e.updateImageViews()
        afficher(w)

        #expect(vues(e).first?.bitmap === bitmap, "la même surface est réutilisée")
        #expect(vues(e).first?.bitmap?.isVolatile == false, "réaffichée : redevient non-volatile")
    }
}
