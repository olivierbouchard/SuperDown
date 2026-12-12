import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Les onglets maison dans la barre du haut (issue #26, décision Q190, option A) : plus de barre d'onglets de macOS ;
/// l'onglet actif est la pastille du titre, les autres de petites pastilles à côté, puis un bouton +. Chaque onglet
/// garde sa page, sa sélection, sa position et son historique. Fenêtres jamais affichées.
@MainActor @Suite(.serialized) struct OngletsMaisonTests {
    private func fenetre(_ t: SpaceTemp, page: String? = nil, largeur: CGFloat = 1100) -> (SpaceWindows, SpaceWindowController) {
        let f = SpaceWindows()
        f.bringToFront = { _ in }
        let c = f.open(t.space, page: page.map { t.url.appendingPathComponent($0) })
        dessine(c, largeur: largeur)
        return (f, c)
    }

    private func dessine(_ c: SpaceWindowController, largeur: CGFloat = 1100) {
        for _ in 0..<2 {
            c.window?.setFrame(NSRect(x: 0, y: 0, width: largeur, height: 760), display: true)
            c.window?.layoutIfNeeded(); c.window?.displayIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        }
    }

    private func url(_ t: SpaceTemp, _ nom: String) -> URL { t.url.appendingPathComponent(nom) }
    private func dansLaFenetre(_ v: NSView) -> NSRect { v.convert(v.bounds, to: nil) }
    private func noms(_ c: SpaceWindowController) -> [String] { c.titreBarre.inactifs.map(\.titre) }

    private func touche(_ c: SpaceWindowController, _ caracteres: String, _ mods: NSEvent.ModifierFlags) -> Bool {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0,
                                 windowNumber: c.window?.windowNumber ?? 0, context: nil, characters: caracteres,
                                 charactersIgnoringModifiers: caracteres, isARepeat: false, keyCode: 0)!
        return c.window!.performKeyEquivalent(with: e)
    }

    private func clicDuMilieu(_ v: NSView) {
        let p = v.convert(NSPoint(x: 10, y: 10), to: nil)
        let cg = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: p, mouseButton: .center)!
        let e = NSEvent(cgEvent: cg)!
        #expect(e.buttonNumber == 2)
        v.otherMouseDown(with: e)
    }

    // MARK: Une seule barre

    /// Plus d'onglets de macOS : la fenêtre refuse leur barre ; un seul onglet : la pastille du titre (comme
    /// avant) et le bouton +, juste après.
    @Test func plusDeBarreDOngletsDeMacOS() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        let w = try #require(c.window)
        #expect(w is FenetreOnglets)
        #expect(w.tabbingMode == .disallowed)
        #expect(c.onglets.count == 1)
        #expect(c.titreBarre.inactifs.isEmpty)
        let pastille = dansLaFenetre(c.titreBarre.pastille), plus = dansLaFenetre(c.titreBarre.plus)
        #expect(plus.minX == pastille.maxX + TitreBarre.ecartPlus, "+ juste après la pastille : \(plus) \(pastille)")
        #expect(abs(plus.midY - pastille.midY) <= 0.5)
        #expect(c.titreBarre.fermerActif.isHidden, "pas de × avec un seul onglet")
        c.titreBarre.survolePastille(true)
        #expect(c.titreBarre.fermerActif.isHidden, "même au survol")
    }

    /// ⌘T : un onglet vide après l'onglet actif ; la page d'avant devient une petite pastille à côté.
    @Test func nouvelOngletVide() throws {
        let t = try SpaceTemp(["Accueil.md": "a"])
        let (f, c) = fenetre(t, page: "Accueil.md")
        defer { f.closed(c) }
        c.newTab(nil)
        dessine(c)
        #expect(c.onglets.count == 2 && c.onglets.active == 1)
        #expect(c.session == nil, "un nouvel onglet est vide")
        #expect(c.titreBarre.titre.stringValue == t.space.name)
        #expect(noms(c) == ["Accueil.md"])
        let petite = dansLaFenetre(c.titreBarre.inactifs[0]), pastille = dansLaFenetre(c.titreBarre.pastille)
        #expect(petite.maxX < pastille.minX, "l'onglet d'avant reste à gauche")
        #expect(petite.height == PastilleOnglet.hauteur && petite.height < pastille.height, "plus discret")
        #expect(abs(petite.midY - pastille.midY) <= 0.5)
        let nav = dansLaFenetre(c.titreBarre.navigation)
        #expect(petite.minX == nav.maxX + TitreBarre.ecartPastilles, "la rangée commence après ‹ ›")
        // Le bouton + fait la même chose.
        c.titreBarre.plus.onClick?()
        #expect(c.onglets.count == 3 && c.onglets.active == 2)
    }

    // MARK: Chaque onglet garde sa page

    /// Chaque onglet garde sa page, sa sélection, sa ligne du haut et son historique ← →.
    @Test func chaqueOngletGardeSaPlace() throws {
        let long = (1...400).map { "Ligne \($0) du long texte." }.joined(separator: "\n\n")
        let t = try SpaceTemp(["Long.md": long, "B.md": "texte b", "C.md": "texte c"])
        let (f, c) = fenetre(t, page: "B.md")
        defer { f.closed(c) }
        c.open(url(t, "Long.md"))
        dessine(c)
        let tv = c.editor.textView
        tv.setSelectedRange(NSRange(location: 2000, length: 5))
        tv.scrollRangeToVisible(NSRange(location: 6000, length: 0))
        dessine(c)
        let haut = try #require(c.editor.ligneDuHaut())
        #expect(haut.location > 3000, "la page a défilé : \(haut)")
        c.openInNewTab(url(t, "C.md"))
        #expect(c.editor.text == "texte c")
        #expect(c.onglets.active == 1 && noms(c) == ["Long.md"])
        c.selectTab(0)
        dessine(c)
        #expect(c.editor.text == long)
        #expect(tv.selectedRange() == NSRange(location: 2000, length: 5), "la sélection revient")
        let retour = try #require(c.editor.ligneDuHaut())
        #expect(retour.location == haut.location, "la même ligne en haut : \(retour) au lieu de \(haut)")
        #expect(abs(retour.ecart - haut.ecart) < 1)
        // L'historique de l'onglet : B puis Long.
        let arriere = NSMenuItem(title: "", action: #selector(SpaceWindowController.goBack(_:)), keyEquivalent: "")
        #expect(c.validateMenuItem(arriere))
        c.goBack(nil)
        #expect(c.editor.text == "texte b")
        // L'autre onglet n'a pas d'arrière (il commence à C).
        c.selectTab(1)
        #expect(c.editor.text == "texte c")
        #expect(!c.validateMenuItem(arriere))
        #expect(!c.titreBarre.navigation.retour.isEnabled)
        c.selectTab(0)
        #expect(c.editor.text == "texte b", "l'onglet 0 est resté sur B")
        let avant = NSMenuItem(title: "", action: #selector(SpaceWindowController.goForward(_:)), keyEquivalent: "")
        #expect(c.validateMenuItem(avant), "et peut revenir à Long")
    }

    /// Changer d'onglet met la page modifiée en sûreté (enregistrée, comme en changeant de page).
    @Test func pageEnregistreeEnChangeantDOnglet() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        c.openInNewTab(url(t, "B.md"))
        c.editor.textView.setSelectedRange(NSRange(location: 1, length: 0))
        c.editor.textView.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        c.selectTab(0)
        #expect(t.lire("B.md") == "b!")
        #expect(t.lire("A.md") == "a", "rien d'autre n'est réécrit")
        #expect(c.editor.text == "a")
    }

    /// Une page enregistrée par ⌘S et modifiée : changer d'onglet ou le fermer pose la question Save / Don't Save /
    /// Cancel, comme en changeant de page ; Cancel garde l'onglet et le texte.
    @Test func pageManuelleDemandeAvantDeChangerDOnglet() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        c.isOnNetworkVolume = { _ in true }
        c.savePolicy = SavePolicy()
        var reponse = UnsavedChangesChoice.cancel
        var demandes = 0
        c.askAboutUnsavedChanges = { _, rendre in demandes += 1; rendre(reponse) }
        c.openInNewTab(url(t, "B.md"))
        #expect(c.session?.autosaves == false)
        c.editor.textView.setSelectedRange(NSRange(location: 1, length: 0))
        c.editor.textView.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        c.selectTab(0)
        #expect(demandes == 1 && c.onglets.active == 1 && c.editor.text == "b!", "Cancel : on reste")
        c.closeTab(1)
        #expect(demandes == 2 && c.onglets.count == 2, "Cancel : l'onglet reste")
        reponse = .dontSave
        c.selectTab(0)
        #expect(demandes == 3 && c.onglets.active == 0 && c.editor.text == "a")
        #expect(t.lire("B.md") == "b", "Don't Save : rien d'écrit")
    }

    /// Deux onglets sur la même page : chacun garde sa sélection.
    @Test func deuxOngletsMemePage() throws {
        let t = try SpaceTemp(["A.md": "abcdefghij"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        c.editor.textView.setSelectedRange(NSRange(location: 2, length: 0))
        c.openInNewTab(url(t, "A.md"))
        #expect(c.onglets.count == 2 && c.onglets[1].url == url(t, "A.md"), "l'onglet montre la page")
        #expect(noms(c) == ["A.md"] && c.titreBarre.titre.stringValue == "A.md")
        c.editor.textView.setSelectedRange(NSRange(location: 7, length: 0))
        c.selectTab(0)
        #expect(c.editor.textView.selectedRange().location == 2)
        c.selectTab(1)
        #expect(c.editor.textView.selectedRange().location == 7)
    }

    // MARK: Fermer

    /// × ou ⌘W sur l'onglet actif : l'onglet de droite devient actif (sinon celui de gauche) ; fermer un autre onglet
    /// ne change pas la page.
    @Test func fermerDesOnglets() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b", "C.md": "c"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        c.openInNewTab(url(t, "B.md"))
        c.openInNewTab(url(t, "C.md"))
        c.selectTab(1)
        #expect(c.editor.text == "b")
        // ⌘W (File › Close) : l'onglet, pas la fenêtre.
        let fermer = NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        c.window?.performClose(fermer)
        #expect(c.onglets.count == 2 && c.editor.text == "c", "l'onglet de droite")
        #expect(f.controllers.contains { $0 === c }, "la fenêtre reste")
        // Fermer l'onglet inactif A (le × de sa pastille).
        dessine(c)
        c.titreBarre.inactifs[0].onClose?()
        #expect(c.onglets.count == 1 && c.editor.text == "c")
        #expect(c.titreBarre.inactifs.isEmpty)
    }

    /// Le dernier onglet fermé ferme la fenêtre ; le bouton rouge ferme la fenêtre et tous ses onglets.
    @Test func dernierOngletFermeLaFenetre() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"])
        let (f, c) = fenetre(t, page: "A.md")
        c.closeTab(0)
        #expect(!f.controllers.contains { $0 === c }, "la fenêtre est fermée")
        let (g, d) = fenetre(t, page: "A.md")
        d.openInNewTab(url(t, "B.md"))
        d.window?.performClose(d.window?.standardWindowButton(.closeButton))
        #expect(!g.controllers.contains { $0 === d }, "le bouton rouge ferme la fenêtre")
    }

    /// Clic du milieu sur un onglet : il se ferme ; sur la pastille du titre : l'onglet actif se ferme.
    @Test func clicDuMilieuFerme() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b", "C.md": "c"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        c.openInNewTab(url(t, "B.md"))
        c.openInNewTab(url(t, "C.md"))
        dessine(c)
        clicDuMilieu(c.titreBarre.inactifs[0])
        #expect(c.onglets.items.map { $0.url?.lastPathComponent } == ["B.md", "C.md"])
        clicDuMilieu(c.titreBarre.pastille)
        #expect(c.onglets.items.map { $0.url?.lastPathComponent } == ["B.md"])
        #expect(c.editor.text == "b")
    }

    /// Le × paraît au survol : sur une petite pastille, et sur la pastille du titre s'il y a d'autres onglets (pas
    /// pendant le renommage).
    @Test func croixAuSurvol() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        c.openInNewTab(url(t, "B.md"))
        dessine(c)
        let p = c.titreBarre.inactifs[0]
        #expect(p.croix == nil, "pas de × avant le premier survol (RAM)")
        p.montreSurvol(true)
        p.layoutSubtreeIfNeeded()
        #expect(!p.fermer.isHidden)
        let point = p.convert(NSPoint(x: p.fermer.frame.midX, y: p.fermer.frame.midY), to: p.superview)
        #expect(p.hitTest(point) === p.fermer, "le clic sur × va au bouton")
        p.montreSurvol(false)
        #expect(p.fermer.isHidden)
        #expect(c.titreBarre.fermerActif.isHidden)
        c.titreBarre.survolePastille(true)
        #expect(!c.titreBarre.fermerActif.isHidden)
        let x = c.titreBarre.fermerActif
        let surX = x.convert(NSPoint(x: 8, y: 8), to: c.titreBarre.pastille.superview)
        #expect(c.titreBarre.pastille.hitTest(surX) === x)
        c.titreBarre.beginEditing()
        #expect(x.isHidden, "pas de × pendant le renommage")
        c.titreBarre.endEditing(rename: false)
        // Le × de la pastille ferme l'onglet actif.
        x.onClick?()
        #expect(c.onglets.count == 1 && c.editor.text == "a")
    }

    /// Un clic sur une petite pastille va à son onglet.
    @Test func clicVaALOnglet() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        c.openInNewTab(url(t, "B.md"))
        dessine(c)
        let p = c.titreBarre.inactifs[0]
        let e = NSEvent.mouseEvent(with: .leftMouseDown, location: p.convert(NSPoint(x: 30, y: 10), to: nil), modifierFlags: [],
                                   timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        p.mouseDown(with: e)
        #expect(c.onglets.active == 0 && c.editor.text == "a")
        #expect(noms(c) == ["B.md"])
    }

    // MARK: Clavier

    /// ⌃Tab, ⌃⇧Tab, ⇧⌘], ⇧⌘[ font le tour ; ⌘1 à ⌘8 vont au n-ième, ⌘9 au dernier. Avec un seul onglet, ⌃Tab
    /// continue son chemin.
    @Test func raccourcis() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b", "C.md": "c"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        #expect(!touche(c, "\t", .control), "un seul onglet")
        c.openInNewTab(url(t, "B.md"))
        c.openInNewTab(url(t, "C.md"))
        #expect(touche(c, "\t", .control))
        #expect(c.onglets.active == 0, "le tour : de C à A")
        #expect(touche(c, "\u{19}", [.control, .shift]))
        #expect(c.onglets.active == 2)
        #expect(touche(c, "{", [.command, .shift]))
        #expect(c.onglets.active == 1 && c.editor.text == "b")
        #expect(touche(c, "}", [.command, .shift]))
        #expect(c.onglets.active == 2)
        #expect(touche(c, "1", .command))
        #expect(c.onglets.active == 0 && c.editor.text == "a")
        #expect(touche(c, "9", .command))
        #expect(c.onglets.active == 2)
        #expect(!touche(c, "5", .command), "pas de 5e onglet")
        #expect(!touche(c, "[", .command), "⌘[ reste à Back")
        // Window › Show Next Tab (le menu de macOS) passe à nos onglets.
        let suivant = NSMenuItem(title: "", action: #selector(NSWindow.selectNextTab(_:)), keyEquivalent: "")
        #expect(c.window!.validateMenuItem(suivant))
        c.window!.selectNextTab(nil)
        #expect(c.onglets.active == 0)
        let fusion = NSMenuItem(title: "", action: #selector(NSWindow.mergeAllWindows(_:)), keyEquivalent: "")
        #expect(!c.window!.validateMenuItem(fusion))
    }

    // MARK: Ouvrir dans un onglet

    /// ⌘-clic dans la barre latérale ou un résultat de recherche : un onglet maison dans la même fenêtre.
    @Test func commandeClicOuvreUnOngletMaison() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "un mot b"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        c.sidebar.onOpen?(url(t, "B.md"), true)
        #expect(f.controllers.count == 1, "pas de nouvelle fenêtre")
        #expect(c.onglets.count == 2 && c.editor.text == "un mot b")
        c.openFound(url(t, "A.md"), range: NSRange(location: 0, length: 1), newTab: true)
        #expect(f.controllers.count == 1 && c.onglets.count == 3 && c.onglets.active == 2)
        #expect(c.editor.textView.selectedRange() == NSRange(location: 0, length: 1), "le mot trouvé est choisi")
        let d = f.open(t.space, page: url(t, "B.md"), newTabFrom: c)
        #expect(d === c && c.onglets.count == 4)
    }

    /// Un `.md` du Space ouvert depuis le Finder : son onglet s'il est déjà ouvert, sinon un nouvel onglet.
    @Test func depuisLeFinder() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        f.openInTab(t.space, page: url(t, "B.md"))
        #expect(c.onglets.count == 2 && c.onglets.active == 1)
        f.openInTab(t.space, page: url(t, "A.md"))
        #expect(c.onglets.count == 2 && c.onglets.active == 0, "l'onglet de A, pas un troisième")
        #expect(c.editor.text == "a")
    }

    // MARK: Beaucoup d'onglets

    /// Trois onglets tiennent à leur largeur ; douze rapetissent jusqu'à la largeur minimale, puis la rangée défile,
    /// l'onglet actif toujours en entier à l'écran ; le + reste au bout, dans la barre.
    @Test func beaucoupDOnglets() throws {
        let fichiers = Dictionary(uniqueKeysWithValues: (1...12).map { ("Page numéro \($0).md", "\($0)") })
        let t = try SpaceTemp(fichiers)
        let (f, c) = fenetre(t, page: "Page numéro 1.md")
        defer { f.closed(c) }
        for i in 2...3 { c.openInNewTab(url(t, "Page numéro \(i).md")) }
        dessine(c)
        let r = c.titreBarre.rangee
        #expect(r.largeurContenu <= r.frame.width + 0.5, "trois onglets tiennent")
        #expect(c.titreBarre.inactifs.allSatisfy { $0.frame.width == PastilleOnglet.largeurNaturelle($0.titre) })
        for i in 4...12 { c.openInNewTab(url(t, "Page numéro \(i).md")) }
        dessine(c)
        #expect(c.titreBarre.inactifs.count == 11)
        #expect(r.largeurContenu > r.frame.width, "la rangée défile")
        #expect(c.titreBarre.inactifs.allSatisfy { abs($0.frame.width - TabWidths.minInactive) < 0.5 })
        let barre = dansLaFenetre(c.titreBarre), plus = dansLaFenetre(c.titreBarre.plus)
        #expect(plus.maxX <= barre.maxX + 0.5, "le + reste dans la barre")
        #expect(plus.minX == dansLaFenetre(r).maxX + TitreBarre.ecartPlus)
        func actifVisible() -> Bool {
            let p = c.titreBarre.pastille.frame
            return p.minX >= -0.5 && p.maxX <= r.bounds.width + 0.5
        }
        #expect(actifVisible(), "le dernier onglet, actif, est montré : \(c.titreBarre.pastille.frame)")
        // Les pastilles hors de la partie visible sont cachées (pas dessinées, pas de mémoire d'affichage).
        let cachees = c.titreBarre.inactifs.filter(\.isHidden)
        #expect(!cachees.isEmpty)
        #expect(cachees.allSatisfy { $0.frame.maxX <= 0 || $0.frame.minX >= r.bounds.width })
        #expect(c.titreBarre.inactifs.filter { !$0.isHidden }.allSatisfy { $0.frame.maxX > 0 && $0.frame.minX < r.bounds.width })
        c.selectTab(0)
        dessine(c)
        #expect(actifVisible(), "le premier aussi")
        #expect(r.decalage == 0)
        // La molette fait défiler la rangée, sans changer d'onglet.
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: -40, wheel2: 0, wheel3: 0)!
        r.scrollWheel(with: NSEvent(cgEvent: cg)!)
        #expect(r.decalage > 0 && c.onglets.active == 0)
        dessine(c)
        #expect(r.decalage > 0, "le défilement tient après une mise en page")
    }

    // MARK: Renommer, déplacer

    /// Avec plusieurs onglets, le double-clic renomme toujours la page de l'onglet actif ; le nom d'un onglet inactif
    /// suit sa page renommée dans la barre latérale.
    @Test func renommerAvecDesOnglets() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        c.openInNewTab(url(t, "B.md"))
        dessine(c)
        #expect(c.renameFromTitle("Bravo"))
        #expect(t.existe("Bravo.md") && c.titreBarre.titre.stringValue == "Bravo.md")
        #expect(c.onglets.current.url?.lastPathComponent == "Bravo.md")
        // A, inactif, renommé dans la barre latérale : son onglet suit.
        let a = try #require(Library.node(for: url(t, "A.md")))
        #expect(c.sidebar.rename(a, to: "Alpha"))
        #expect(noms(c) == ["Alpha.md"])
        c.selectTab(0)
        #expect(c.editor.text == "a" && c.titreBarre.titre.stringValue == "Alpha.md")
    }

    // MARK: Rouverts au lancement

    /// Les onglets sont retenus pour le Space et reviennent avec sa fenêtre, sur le même onglet actif ; un fichier
    /// disparu est sauté.
    @Test func ongletsRouverts() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b", "C.md": "c"])
        let (f, c) = fenetre(t, page: "A.md")
        c.openInNewTab(url(t, "B.md"))
        c.openInNewTab(url(t, "C.md"))
        c.selectTab(1)
        #expect(t.space.openTabs.map(\.lastPathComponent) == ["A.md", "B.md", "C.md"])
        #expect(t.space.activeTab == 1)
        f.closed(c)
        try FileManager.default.removeItem(at: url(t, "A.md"))
        let (g, d) = fenetre(t)
        defer { g.closed(d) }
        #expect(d.onglets.items.map { $0.url?.lastPathComponent } == ["B.md", "C.md"])
        #expect(d.onglets.active == 0 && d.editor.text == "b")
        // Retenus dans l'enregistrement des Spaces.
        let store = SpaceStore(defaults: AppDefaults.temporary())
        let s = store.space(forRoot: t.url)
        s.openTabs = [url(t, "B.md"), url(t, "C.md")]
        s.activeTab = 1
        store.save()
        let relu = SpaceStore(defaults: store.defaults)
        #expect(relu.space(id: s.id)?.openTabs.map(\.lastPathComponent) == ["B.md", "C.md"])
        #expect(relu.space(id: s.id)?.activeTab == 1)
    }

    /// Changer de Space dans la fenêtre : chaque Space retrouve ses onglets.
    @Test func ongletsParSpace() throws {
        let a = try SpaceTemp(["A.md": "a", "A2.md": "a2"])
        let b = try SpaceTemp(["B.md": "b"])
        b.space.lastPage = b.url.appendingPathComponent("B.md")
        let (f, c) = fenetre(a, page: "A.md")
        defer { f.closed(c) }
        c.openInNewTab(a.url.appendingPathComponent("A2.md"))
        c.switchSpace(to: b.space)
        #expect(c.onglets.count == 1 && c.editor.text == "b")
        c.switchSpace(to: a.space)
        #expect(c.onglets.count == 2 && c.onglets.active == 1 && c.editor.text == "a2")
        #expect(noms(c) == ["A.md"])
    }
}
