import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownEditor

@MainActor @Suite struct BarreEnCartesTests {
    @Test func deuxCartesArrondiesEtCouleursSuiventLApparence() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let cartes = SpaceWindowController(space: t.space, theme: EditorTheme())
        let fenetre = try #require(cartes.window)
        fenetre.appearance = NSAppearance(named: .darkAqua)
        var rouge: CGFloat = 0
        fenetre.effectiveAppearance.performAsCurrentDrawingAppearance {
            rouge = fenetre.backgroundColor.usingColorSpace(.sRGB)?.redComponent ?? -1
        }
        #expect(abs(rouge - 24.0 / 255.0) < 0.005)
        let c = try #require(cartes.window?.contentViewController as? BarreEnCartesController)
        c.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 760)
        c.view.layoutSubtreeIfNeeded()
        #expect(c.panneau.frame.minX == 10)
        #expect(c.panneau.frame.width == 224)
        #expect(c.cartePage.frame.minX == 244)
        #expect(c.cartePage.frame.maxX == 1090)
        #expect(c.cartePage.frame.minY == c.panneau.frame.minY)
        #expect(c.cartePage.frame.maxY == c.panneau.frame.maxY)
        #expect(c.cartePage.layer?.cornerRadius == 13)
        #expect(c.panneau.layer?.cornerRadius == 13)
        #expect(c.sidebar.outline.backgroundColor == .clear)
        // Largeur de la fenêtre changée : la carte latérale garde ses 224 pt, la page prend le reste.
        c.view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        c.view.layoutSubtreeIfNeeded()
        #expect(c.panneau.frame.width == 224)
        #expect(c.cartePage.frame.minX == 244 && c.cartePage.frame.maxX == 790)
        #expect(c.sidebar.spaceBar.frame.width >= 200)
        #expect(c.sidebar.outline.enclosingScrollView!.frame.width >= 200)
    }
}

extension BarreEnCartesTests {
    @Test func rechercheEnHautDeLaCarte() throws {
        let t = try SpaceTemp(["Accueil.md": "bonjour", "Notes/Idée.md": "texte"])
        let a = SpaceWindowController(space: t.space, theme: EditorTheme())
        let ca = try #require(a.window?.contentViewController as? BarreEnCartesController)
        ca.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 760)
        ca.view.layoutSubtreeIfNeeded()
        // La recherche est dans la carte latérale (plus dans la barre du haut).
        #expect(a.sidebar.search.field.isDescendant(of: a.sidebar.view))
        #expect(!a.toolbarDefaultItemIdentifiers(a.window!.toolbar!).contains(.init("SpaceSearch")))
        // Chercher ne change rien à la carte : elle est toujours ouverte, de la même largeur.
        a.sidebar.search.field.stringValue = "bonjour"
        a.sidebar.search.fieldChanged(a.sidebar.search.field)
        a.sidebar.search.searchNow()
        ca.view.layoutSubtreeIfNeeded()
        #expect(a.sidebar.search.query == "bonjour")
        #expect(ca.panneau.frame.width == 224 && !ca.panneau.isHidden)
        a.sidebar.search.update("")
    }
}

extension BarreEnCartesTests {
    /// ‹ › ne sont plus des éléments du système (2026-11-13, voir `BarreDuHautTests`) : le titre vient en premier, ni lui
    /// ni l'éditeur brut ne sont « de navigation » (le bouton de repli n'existe plus).
    @Test func boutonsDeNavigationAGaucheAvantLeTitre() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let cartes = SpaceWindowController(space: t.space, theme: EditorTheme())
        let barre = try #require(cartes.window?.toolbar)
        let ids = cartes.toolbarDefaultItemIdentifiers(barre)
        #expect(ids.first == .init("PageTitle"))
        for nom in ["Back", "Forward"] {
            #expect(cartes.toolbar(barre, itemForItemIdentifier: .init(nom), willBeInsertedIntoToolbar: true) == nil)
        }
        let titre = try #require(cartes.toolbar(barre, itemForItemIdentifier: .init("PageTitle"), willBeInsertedIntoToolbar: true))
        #expect(!titre.isNavigational)
        let brut = try #require(cartes.toolbar(barre, itemForItemIdentifier: .init("RawMarkdown"), willBeInsertedIntoToolbar: true))
        #expect(!brut.isNavigational)
    }
}

extension BarreEnCartesTests {
    /// En cartes, le « + » du bas devient une roue dentée qui ouvre le menu du Space ; le menu du haut disparaît.
    @Test func rouePrendLePlaceDuPlusEtDuMenuDuHaut() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let menu = NSMenu()
        menu.addItem(withTitle: "New Space…", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Rename Space…", action: nil, keyEquivalent: "")

        let cartes = SpaceWindowController(space: t.space, theme: EditorTheme())
        _ = cartes.sidebar.view
        let barre = cartes.sidebar.spaceBar
        #expect(barre.gear.accessibilityIdentifier() == "SpaceBarMenu")
        #expect(barre.gear.toolTip == "Space Settings")
        #expect(barre.gear.image?.accessibilityDescription == "Space Settings")
        cartes.sidebar.spaceMenuProvider = { menu }
        var montre: (NSMenu, NSView, NSPoint)?
        cartes.sidebar.presentMenu = { montre = ($0, $1, $2) }
        barre.gear.performClick(nil)
        let (ouvert, ancre, point) = try #require(montre)
        #expect(ancre === barre.gear)
        // Vers le haut : le coin haut-gauche du menu est au-dessus du bouton, de la hauteur du menu.
        let b = barre.gear
        #expect(ouvert.size.height > 0)
        if b.isFlipped { #expect(point.y + ouvert.size.height <= b.bounds.minY) }
        else { #expect(point.y - ouvert.size.height >= b.bounds.maxY) }
        // Départ au bord gauche de la rangée : le menu ne déborde pas de la fenêtre à gauche.
        #expect(abs(barre.gear.convert(point, to: barre).x - 8) < 0.5)
        #expect(ouvert.items.map(\.title) == ["New Space…", "Rename Space…"])
        // Le changement de Space par les icônes du bas reste.
        #expect(barre.buttons.count >= 1)
        var choisi: UUID?
        cartes.sidebar.onSelectSpace = { choisi = $0.id }
        let premier = try #require(barre.buttons.first)
        barre.spaceClicked(premier)
        #expect(choisi != nil && choisi == premier.spaceID)
    }
}

extension BarreEnCartesTests {
    /// En cartes, la recherche est en haut de la carte latérale, sur toute sa largeur ; l'icône de filtre par type
    /// est DANS le champ, à droite (comme un bouton d'accessoire) ; la liste des pages commence juste dessous.
    @Test func rechercheEnHautDeLaCarteAvecLeFiltreDansLeChamp() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let cartes = SpaceWindowController(space: t.space, theme: EditorTheme())
        let c = try #require(cartes.window?.contentViewController as? BarreEnCartesController)
        c.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 760)
        let champ = cartes.sidebar.search.field
        let filtre = cartes.sidebar.typeFilter.button
        let liste = try #require(cartes.sidebar.outline.enclosingScrollView)
        let sidebarVue = cartes.sidebar.view
        let cellule = try #require(champ.cell as? NSSearchFieldCell)

        // Sans type dans le Space : le bouton est caché, la recherche prend toute la largeur, le texte aussi.
        filtre.isHidden = true
        cartes.sidebar.typeFilter.onVisibilityChange?()
        c.view.layoutSubtreeIfNeeded()
        #expect(champ.isDescendant(of: sidebarVue))
        let largeur = champ.convert(champ.bounds, to: sidebarVue).width
        let panneau = sidebarVue.bounds.width
        #expect(abs(largeur - (panneau - 20)) <= 1, "la recherche ne prend pas toute la largeur de la carte")
        let texteSeul = cellule.searchTextRect(forBounds: champ.bounds)

        // Avec le bouton : dans le champ, à droite, centré ; la largeur du champ ne change pas ; le texte lui laisse la place.
        filtre.isHidden = false
        cartes.sidebar.typeFilter.onVisibilityChange?()
        c.view.layoutSubtreeIfNeeded()
        #expect(filtre.isDescendant(of: champ), "le filtre n'est pas dans le champ")
        // Le rectangle visible du bouton (son cadre contient des marges d'alignement).
        let b = champ.convert(filtre.alignmentRect(forFrame: filtre.frame), from: filtre.superview)
        #expect(champ.bounds.contains(b), "le filtre sort du champ : \(b) dans \(champ.bounds)")
        #expect(b.maxX >= champ.bounds.width - 12, "le filtre n'est pas à droite")
        #expect(abs(b.midY - champ.bounds.midY) <= 1.5)
        #expect(abs(champ.convert(champ.bounds, to: sidebarVue).width - largeur) <= 0.5)
        let texte = cellule.searchTextRect(forBounds: champ.bounds)
        #expect(texte.maxX <= b.minX, "le texte passe sous le filtre")
        #expect(texte.width < texteSeul.width)

        // En haut de la carte, la liste juste dessous : pas de bande vide.
        let f = champ.convert(champ.bounds, to: sidebarVue)
        let l = liste.convert(liste.bounds, to: sidebarVue)
        let hautChamp = sidebarVue.isFlipped ? f.minY : sidebarVue.bounds.height - f.maxY
        #expect(hautChamp <= 14, "la recherche n'est pas en haut de la carte (\(hautChamp) pt)")
        let ecart = sidebarVue.isFlipped ? l.minY - f.maxY : f.minY - l.maxY
        #expect(ecart >= 0 && ecart <= 14, "écart de \(ecart) pt entre la recherche et la liste")

        // Le filtre garde son menu et son état.
        #expect(filtre.action == #selector(SidebarTypeFilter.showMenu(_:)))
        #expect(filtre.accessibilityIdentifier() == "TypeFilter")
        #expect(cartes.sidebar.typeFilter.menu().items.first?.title == "All")
    }
}

extension BarreEnCartesTests {
    /// Règle Q57 : l'icône n'apparaît (et le champ ne lui réserve de la place) que si une page du Space a un type.
    @Test func filtreDansLeChampSeulementSiUnePageATypee() async throws {
        let avec = try SpaceTemp(["A.md": "---\ntype: Projet\n---\ntexte", "B.md": "b"])
        let e1 = SpaceWindowController(space: avec.space, theme: EditorTheme())
        _ = e1.sidebar.view
        await e1.sidebar.typeFilter.scanned()
        #expect(!e1.sidebar.typeFilter.button.isHidden)
        #expect(e1.sidebar.search.field.reserveADroite > 0)

        let sans = try SpaceTemp(["A.md": "a", "B.md": "b"])
        let e2 = SpaceWindowController(space: sans.space, theme: EditorTheme())
        _ = e2.sidebar.view
        await e2.sidebar.typeFilter.scanned()
        #expect(e2.sidebar.typeFilter.button.isHidden)
        #expect(e2.sidebar.search.field.reserveADroite == 0)
    }
}

extension BarreEnCartesTests {
    /// Dès qu'il y a du texte, la croix REMPLACE l'icône de filtre (même place, à droite) ; texte effacé : l'icône revient.
    /// Un type déjà choisi reste appliqué pendant la saisie (seule l'icône est cachée).
    @Test func laCroixRemplaceLIconeDeFiltrePendantLaSaisie() async throws {
        let t = try SpaceTemp(["A.md": "---\ntype: Projet\n---\nplan", "B.md": "b"])
        let cartes = SpaceWindowController(space: t.space, theme: EditorTheme())
        let c = try #require(cartes.window?.contentViewController as? BarreEnCartesController)
        c.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 760)
        _ = cartes.sidebar.view
        await cartes.sidebar.typeFilter.scanned()
        cartes.sidebar.typeFilter.choose("Projet")
        await cartes.sidebar.typeFilter.scanned()
        let champ = cartes.sidebar.search.field
        let filtre = cartes.sidebar.typeFilter.button
        let cellule = try #require(champ.cell as? NSSearchFieldCell)
        c.view.layoutSubtreeIfNeeded()

        // Champ vide : l'icône (pleine : un type est choisi), à droite dans le champ.
        #expect(!filtre.isHidden)
        #expect(filtre.accessibilityValue() as? String == "Projet")
        let vide = champ.convert(filtre.alignmentRect(forFrame: filtre.frame), from: filtre.superview)
        #expect(vide.maxX >= champ.bounds.width - 12)
        let texteAvecIcone = cellule.searchTextRect(forBounds: champ.bounds).width

        // Du texte : plus d'icône, la croix à la place de l'icône, le texte reprend la place.
        champ.stringValue = "pl"
        cartes.sidebar.search.fieldChanged(champ)
        c.view.layoutSubtreeIfNeeded()
        #expect(filtre.isHidden, "l'icône reste affichée pendant la saisie")
        #expect(champ.reserveADroite == 0)
        let croix = cellule.cancelButtonRect(forBounds: champ.bounds)
        #expect(croix.maxX >= champ.bounds.width - 12, "la croix n'est pas à la place de l'icône")
        #expect(croix.minX >= vide.minX - 6, "la croix déborde sur le texte")
        #expect(cellule.searchTextRect(forBounds: champ.bounds).width > texteAvecIcone)
        // Le type choisi reste appliqué.
        #expect(t.space.typeFilter == "Projet")

        // Un seul caractère de plus ou de moins : toujours pas d'icône tant que le champ n'est pas vide.
        champ.stringValue = "p"
        cartes.sidebar.search.fieldChanged(champ)
        #expect(filtre.isHidden)

        // Texte effacé (croix ou Échap) : l'icône revient, avec le type toujours choisi.
        cartes.sidebar.search.update("")
        c.view.layoutSubtreeIfNeeded()
        #expect(champ.stringValue.isEmpty)
        #expect(!filtre.isHidden, "l'icône ne revient pas")
        #expect(champ.reserveADroite > 0)
        #expect(filtre.accessibilityValue() as? String == "Projet")
        #expect(t.space.typeFilter == "Projet")    }
}

extension BarreEnCartesTests {
    /// Décision du propriétaire : en cartes, la carte latérale est TOUJOURS ouverte. Plus de bouton de repli dans la
    /// barre du haut, View › Show/Hide Sidebar et ⌘\ ne trouvent rien à qui parler (macOS grise alors l'article), plus
    /// de rail d'initiales ; un ancien réglage de repli est ignoré.
    @Test func laCarteLateraleEstToujoursOuverte() throws {
        let t = try SpaceTemp(["A.md": "a", "Notes/B.md": "b"])
        // Un ancien réglage du rail (A) ou du repli (B) est ignoré au lancement.
        for ancien in ["A", "B"] {
            UserDefaults.standard.set(ancien, forKey: "SuperDownEssaiRepli")
            defer { UserDefaults.standard.removeObject(forKey: "SuperDownEssaiRepli") }
            let cartes = SpaceWindowController(space: t.space, theme: EditorTheme())
            let c = try #require(cartes.window?.contentViewController as? BarreEnCartesController)
            c.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 760)
            c.view.layoutSubtreeIfNeeded()
            #expect(c.panneau.frame.width == 224, "la carte n'est pas ouverte (réglage \(ancien))")
            #expect(c.cartePage.frame.minX == 244)
            #expect(!c.panneau.isHidden && !c.sidebar.view.isHidden)

            // Plus d'action de repli en cartes : le contrôleur n'en a pas, et NSWindow (qui répond à toggleSidebar:
            // pour les fenêtres à panneau) refuse l'article View › Show/Hide Sidebar : macOS le grise, ⌘\ ne fait rien.
            let action = #selector(NSSplitViewController.toggleSidebar(_:))
            #expect(!c.responds(to: action), "la barre en cartes sait encore se replier")
            var maillon: NSResponder? = cartes.window?.firstResponder
            var repondeurs: [NSResponder] = []
            while let m = maillon { if m.responds(to: action), !(m is NSWindow) { repondeurs.append(m) }; maillon = m.nextResponder }
            #expect(repondeurs.isEmpty, "quelqu'un répond encore à toggleSidebar: \(repondeurs)")
            let article = NSMenuItem(title: "Show Sidebar", action: action, keyEquivalent: "\\")
            #expect(try #require(cartes.window).validateMenuItem(article) == false, "View › Show Sidebar reste actif en cartes")

            // La barre du haut : le titre (avec le logo et ‹ ›) puis l'éditeur brut ; plus de bouton de barre.
            let barre = try #require(cartes.window?.toolbar)
            let ids = cartes.toolbarDefaultItemIdentifiers(barre).map(\.rawValue)
            #expect(ids == ["PageTitle", "RawMarkdown"], "\(ids)")
            #expect(cartes.toolbarAllowedItemIdentifiers(barre).map(\.rawValue).contains("ToggleBarre") == false)
            #expect(cartes.toolbar(barre, itemForItemIdentifier: .init("ToggleBarre"), willBeInsertedIntoToolbar: true) == nil)
        }
    }
}
