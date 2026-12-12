import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Q152 (11/11) dans l'éditeur : les poignées de taille d'une image survolée (rien créé sans survol), la largeur qui
/// suit le pointeur sans rien écrire, écrite au relâchement dans la forme de l'image (un seul ⌘Z), les bornes, le
/// double-clic, le texte alternatif par le clic droit ; rien en mode brut ni dans un fichier de code.
@MainActor @Suite(.serialized) struct TailleImagesEditeurTests {
    static let texte = "Avant\n\n![](Page/rouge.png)\n\nAprès"

    /// Une page avec une image rouge de 400 × 300, dans une fenêtre hors écran (jamais affichée), image prête.
    func page(_ texte: String = Self.texte, largeur: CGFloat = 900,
              apparence: NSAppearance.Name? = nil) throws -> (EditorController, UndoManager, NSWindow, PageAvecImages) {
        let p = try PageAvecImages()
        try p.image("Page/rouge.png", 400, 300)
        let e = p.editeur(texte, largeur: largeur)
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        // Le dessin demande la préparation de l'image (`snapshotPNG` la pose dans une fenêtre à lui, d'abord).
        _ = e.snapshotPNG(width: largeur)
        e.attendreImages()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: largeur, height: 700), styleMask: [.titled],
                         backing: .buffered, defer: false)
        if let apparence { w.appearance = NSAppearance(named: apparence) }
        w.contentView = e.scrollView
        e.scrollView.frame = NSRect(x: 0, y: 0, width: largeur, height: 700)
        e.finishStyling()
        mettreEnPage(e)
        #expect(!w.isVisible)
        return (e, undo, w, p)
    }

    func mettreEnPage(_ e: EditorController) {
        guard let lm = e.textView.textLayoutManager else { return }
        lm.ensureLayout(for: lm.documentRange)
        lm.textViewportLayoutController.layoutViewport()
        e.textView.layoutSubtreeIfNeeded()
    }

    func cadre(_ e: EditorController, ligne l: Int = 2) throws -> CGRect {
        try #require(e.imageBlock(line: l)?.frame)
    }

    func milieu(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }

    /// Tire la poignée `side` de l'image de la ligne `l` de `dx` points, puis relâche (si `relacher`).
    func tirer(_ e: EditorController, _ side: ImageResizeHandle.Side, de dx: CGFloat, ligne l: Int = 2, relacher: Bool = true) throws {
        let f = try cadre(e, ligne: l)
        e.updateImageHover(at: milieu(f))
        let h = try #require(e.imageHandles.first { $0.side == side })
        let depart = milieu(h.frame)
        e.beginImageResize(side, at: depart)
        e.updateImageResize(at: CGPoint(x: depart.x + dx / 2, y: depart.y))
        e.updateImageResize(at: CGPoint(x: depart.x + dx, y: depart.y + 30))
        mettreEnPage(e)
        if relacher { e.endImageResize() }
    }

    // MARK: Survol

    @Test func miseEnPageNeDeplacePasLesPoigneesDansLaHierarchie() throws {
        let (e, _, w, _) = try page()
        defer { w.contentView = nil }
        e.updateImageHover(at: milieu(try cadre(e)))
        let poignees = e.imageHandles
        #expect(poignees.count == 2)
        // Une autre sous-vue peut être ajoutée par TextKit après les poignées.
        let autre = NSView(frame: .zero)
        e.textView.addSubview(autre)
        let ordre = e.textView.subviews.map(ObjectIdentifier.init)
        for _ in 0..<3 {
            e.textView.layout()
            #expect(e.textView.subviews.map(ObjectIdentifier.init) == ordre, "La mise en page ne réajoute aucune poignée")
        }
        #expect(e.imageHandles.elementsEqual(poignees, by: { $0 === $1 }))
    }

    @Test func poigneesAuSurvolSeulement() throws {
        let (e, _, w, _) = try page()
        defer { w.contentView = nil }
        #expect(e.imageHandles.isEmpty, "rien n'est créé tant qu'aucune image n'est survolée")
        let f = try cadre(e)
        #expect(f.size == CGSize(width: 400, height: 300))
        let avant = try #require(e.segmentRects(NSRange(location: 0, length: 1)).first)
        e.updateImageHover(at: milieu(avant))
        #expect(e.imageHandles.isEmpty, "survol du texte : toujours rien")
        e.updateImageHover(at: milieu(f))
        #expect(e.imageHandles.count == 2 && e.imageHandles.allSatisfy { !$0.isHidden })
        let gauche = try #require(e.imageHandles.first { $0.side == .left }).frame
        let droite = try #require(e.imageHandles.first { $0.side == .right }).frame
        #expect(gauche.minX > f.minX && gauche.maxX < f.minX + 20, "sur le bord gauche : \(gauche) dans \(f)")
        #expect(droite.maxX < f.maxX && droite.minX > f.maxX - 20, "sur le bord droit : \(droite) dans \(f)")
        #expect(abs(gauche.midY - f.midY) < 1 && abs(droite.midY - f.midY) < 1, "au milieu de la hauteur")
        #expect(e.textView.subviews.last === e.imageHandles.last, "au-dessus de l'image")
        #expect(e.textView.cursor(at: milieu(droite)) == .resizeLeftRight)
        e.updateImageHover(at: milieu(avant))
        #expect(e.imageHandles.allSatisfy { $0.isHidden })
        e.updateImageHover(at: milieu(f))
        e.hideImageHover()
        #expect(e.imageHandles.allSatisfy { $0.isHidden }, "la souris quitte la page")
        #expect(e.text == Self.texte, "le survol n'écrit rien")
    }

    @Test func rienEnModeBrutNiDansUnFichierDeCode() throws {
        let (e, _, w, _) = try page()
        defer { w.contentView = nil }
        let f = try cadre(e)
        e.isRaw = true
        mettreEnPage(e)
        e.updateImageHover(at: milieu(f))
        #expect(e.imageHandles.isEmpty)
        #expect(e.imageMenuItems(at: milieu(f)).isEmpty)
        e.isRaw = false
        e.documentKind = .code(.swift)
        mettreEnPage(e)
        e.updateImageHover(at: milieu(f))
        #expect(e.imageHandles.isEmpty)
        #expect(e.imageMenuItems(at: milieu(f)).isEmpty)
    }

    @Test func imageDuWebPasPreteNiTelechargee() throws {
        let (e, _, w, _) = try page("Avant\n\n![](https://example.invalid/x.png)\n\nAprès")
        defer { w.contentView = nil }
        let f = try cadre(e)
        e.updateImageHover(at: milieu(f))
        #expect(e.imageHandles.isEmpty, "taille inconnue : pas de poignées")
        #expect(ImageStore.shared.pendingCount == 0, "le survol ne télécharge rien")
    }

    // MARK: Tirer

    @Test func tirerLaPoigneeDroiteEcritAuRelachementUnSeulAnnuler() throws {
        let (e, undo, w, _) = try page()
        defer { w.contentView = nil }
        let maxPixel = try #require(e.affichage(2)).maxPixel
        try tirer(e, .right, de: -100, relacher: false)
        #expect(e.affichage(2)?.size == CGSize(width: 300, height: 225), "en direct, proportions gardées")
        #expect(e.affichage(2)?.maxPixel == maxPixel, "l'image prête est étirée : pas de nouveau décodage")
        #expect(ImageStore.shared.pendingCount == 0)
        #expect(e.text == Self.texte, "rien n'est écrit pendant le glisser")
        #expect(!undo.canUndo)
        let droite = try #require(e.imageHandles.first { $0.side == .right }).frame
        #expect(abs(droite.maxX - (try cadre(e).maxX - 6)) < 1, "la poignée suit le bord")
        e.endImageResize()
        #expect(e.text == "Avant\n\n<img src=\"Page/rouge.png\" width=\"300\">\n\nAprès")
        #expect(e.affichage(2)?.size == CGSize(width: 300, height: 225))
        #expect(undo.undoActionName == "Resize Image")
        undo.undo()
        #expect(e.text == Self.texte, "un seul ⌘Z")
        #expect(!undo.canUndo)
    }

    @Test func poigneeGaucheTireeVersLaDroiteRetrecit() throws {
        let (e, _, w, _) = try page("Avant\n\n<img src=\"Page/rouge.png\" width=\"400\" height=\"300\">\n\nAprès")
        defer { w.contentView = nil }
        try tirer(e, .left, de: 160)
        #expect(e.text == "Avant\n\n<img src=\"Page/rouge.png\" width=\"240\" height=\"180\">\n\nAprès", "hauteur proportionnelle")
    }

    @Test func bornes() throws {
        let (e, _, w, _) = try page()
        defer { w.contentView = nil }
        try tirer(e, .right, de: -1000, relacher: false)
        #expect(e.affichage(2)?.size.width == 48, "pas moins de 48 pt")
        e.updateImageResize(at: CGPoint(x: 5000, y: 0))
        #expect(e.affichage(2)?.size.width == e.imageAvailableWidth(line: 2), "pas plus large que la colonne")
        e.endImageResize()
        #expect(e.text.contains("width=\"\(Int(e.imageAvailableWidth(line: 2)))\""))
    }

    @Test func relacherSansBougerNEcritRien() throws {
        let (e, undo, w, _) = try page()
        defer { w.contentView = nil }
        try tirer(e, .right, de: 0)
        #expect(e.text == Self.texte)
        #expect(!undo.canUndo)
    }

    @Test func formesGardees() throws {
        for (avant, apres) in [("![[rouge.png|200]]", "![[rouge.png|100]]"),
                               ("![Rouge|200](Page/rouge.png)", "![Rouge|100](Page/rouge.png)"),
                               ("> <img src='Page/rouge.png' width='200'>", "> <img src='Page/rouge.png' width='100'>")] {
            let (e, _, w, _) = try page("Avant\n\n\(avant)\n\nAprès")
            defer { w.contentView = nil }
            try tirer(e, .right, de: -100)
            #expect(e.text == "Avant\n\n\(apres)\n\nAprès")
        }
    }

    @Test func crlfEtResteDuFichierIntacts() throws {
        let texte = "Avant  \r\n\r\n![Un *chat*](Page/rouge.png \"t\")\r\n\r\n- Après\r\n"
        let (e, undo, w, _) = try page(texte)
        defer { w.contentView = nil }
        try tirer(e, .right, de: -50)
        #expect(e.text == "Avant  \r\n\r\n<img src=\"Page/rouge.png\" alt=\"Un *chat*\" title=\"t\" width=\"350\">\r\n\r\n- Après\r\n")
        undo.undo()
        #expect(e.text == texte, "octet pour octet")
    }

    // MARK: Double-clic

    @Test func doubleClicTailleDOrigine() throws {
        let texte = "Avant\n\n<img src=\"Page/rouge.png\" alt=\"r\" width=\"120\">\n\nAprès"
        let (e, undo, w, _) = try page(texte)
        defer { w.contentView = nil }
        #expect(try cadre(e).width == 120)
        e.updateImageHover(at: milieu(try cadre(e)))
        e.resetImageSize()
        #expect(e.text == "Avant\n\n<img src=\"Page/rouge.png\" alt=\"r\">\n\nAprès")
        mettreEnPage(e)
        e.attendreImages()
        #expect(e.affichage(2)?.size == CGSize(width: 400, height: 300), "taille d'origine")
        #expect(undo.undoActionName == "Resize Image")
        undo.undo()
        #expect(e.text == texte)
        // Sans largeur : rien à retirer, rien d'écrit.
        undo.removeAllActions()
        let (e2, undo2, w2, _) = try page()
        defer { w2.contentView = nil }
        e2.updateImageHover(at: milieu(try cadre(e2)))
        e2.resetImageSize()
        #expect(e2.text == Self.texte && !undo2.canUndo)
    }

    // MARK: Texte alternatif

    @Test func texteAlternatifParLeClicDroit() throws {
        let texte = "Avant\n\n![Un chat|200](Page/rouge.png)\n\nAprès"
        let (e, undo, w, _) = try page(texte)
        defer { w.contentView = nil }
        var bulle: NSPopover?
        e.presentBubble = { popover, _ in bulle = popover }
        let items = e.imageMenuItems(at: milieu(try cadre(e)))
        #expect(items.map(\.title) == ["Edit Alt Text…"])
        let item = try #require(items.first)
        _ = (item.target as? NSObject)?.perform(item.action, with: item)
        let popover = try #require(bulle)
        let champ = try #require(popover.contentViewController?.view.subviews.compactMap { $0 as? NSTextField }.first)
        #expect(champ.stringValue == "Un chat", "sans la largeur d'Obsidian")
        champ.stringValue = "Un chat roux"
        _ = (champ.target as? NSObject)?.perform(champ.action, with: champ)
        #expect(e.text == "Avant\n\n![Un chat roux|200](Page/rouge.png)\n\nAprès", "seul l'alt change")
        #expect(undo.undoActionName == "Edit Alt Text")
        undo.undo()
        #expect(e.text == texte)
    }

    @Test func texteAlternatifGriseePourObsidian() throws {
        let (e, _, w, _) = try page("Avant\n\n![[rouge.png]]\n\nAprès")
        defer { w.contentView = nil }
        let item = try #require(e.imageMenuItems(at: milieu(try cadre(e))).first)
        #expect(item.action == nil, "![[nom]] n'a pas de texte alternatif")
        let avant = try #require(e.segmentRects(NSRange(location: 0, length: 1)).first)
        #expect(e.imageMenuItems(at: milieu(avant)).isEmpty, "rien hors d'une image")
    }

    // MARK: Rendus

    /// Rendus hors écran, clair et sombre : poignées au survol, puis après redimensionnement. Écrits (si
    /// `SUPERDOWN_RENDUS=1`) dans `build.noindex/banc/taille-images/`.
    @Test func rendusClairEtSombre() throws {
        let dossier = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../build.noindex/banc/taille-images").standardizedFileURL
        let texte = "# Taille des images\n\nSurvolez l'image : deux poignées sur ses bords.\n\n![Un carré rouge](Page/rouge.png)\n\nEt du texte après.\n"
        for (nom, fichier) in [(NSAppearance.Name.aqua, "clair"), (.darkAqua, "sombre")] {
            let (e, _, w, _) = try page(texte, largeur: 760, apparence: nom)
            defer { w.contentView = nil }
            let l = 4
            e.updateImageHover(at: milieu(try cadre(e, ligne: l)))
            let survol = try rendu(e)
            let poignee = try #require(e.imageHandles.first { $0.side == .right })
            #expect(encre(survol.rep, e.scrollView, e.textView.convert(poignee.frame, to: e.scrollView)) > 5,
                    "la poignée se voit (\(fichier))")
            try tirer(e, .right, de: -160, ligne: l)
            e.attendreImages()
            mettreEnPage(e)
            e.updateImageHover(at: CGPoint(x: 5, y: 5))
            let apres = try rendu(e)
            #expect(e.text.contains("width=\"240\""))
            if ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS"] == "1" {
                try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
                try survol.png.write(to: dossier.appendingPathComponent("poignees-\(fichier).png"))
                try apres.png.write(to: dossier.appendingPathComponent("apres-\(fichier).png"))
            }
        }
    }

    func rendu(_ e: EditorController) throws -> (png: Data, rep: NSBitmapImageRep) {
        let v = e.scrollView
        v.layoutSubtreeIfNeeded()
        e.textView.layoutSubtreeIfNeeded()
        let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
        v.effectiveAppearance.performAsCurrentDrawingAppearance { v.cacheDisplay(in: v.bounds, to: rep) }
        return (try #require(rep.representation(using: .png, properties: [:])), rep)
    }

    /// Des points qui tranchent sur le fond dans le cadre `r` (coordonnées de `v`).
    func encre(_ rep: NSBitmapImageRep, _ v: NSView, _ r: NSRect) -> Int {
        let sx = CGFloat(rep.pixelsWide) / v.bounds.width, sy = CGFloat(rep.pixelsHigh) / v.bounds.height
        var n = 0
        for y in stride(from: r.minY, to: r.maxY, by: 1) {
            for x in stride(from: r.minX, to: r.maxX, by: 1) {
                let py = v.isFlipped ? y : v.bounds.height - y
                guard let c = rep.colorAt(x: Int(x * sx), y: Int(py * sy))?.usingColorSpace(.sRGB) else { continue }
                // Ni le rouge de l'image : le gris foncé ou le blanc de la poignée.
                if abs(c.redComponent - c.greenComponent) < 0.2 { n += 1 }
            }
        }
        return n
    }
}
