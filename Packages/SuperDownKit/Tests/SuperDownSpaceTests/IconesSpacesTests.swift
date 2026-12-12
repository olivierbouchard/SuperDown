import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Issue #11 : une icône par Space, la rangée des Spaces en bas de la barre latérale, et le changement de Space dans
/// la même fenêtre.
@MainActor @Suite(.serialized) struct IconesSpacesTests {
    // MARK: L'icône dans space.json

    @Test func ancienSpaceJsonLuSansIconeEtJamaisReecrit() throws {
        let ancien = #"{"name":"Projet","favorites":["A.md"]}"#
        let t = try SpaceTemp(["A.md": "a", ".superdown/space.json": ancien])
        t.space.reloadConfig()
        let fichier = SpaceConfig.url(for: t.url)
        #expect(t.space.name == "Projet")
        #expect(t.space.config.icon == nil)
        #expect(t.space.iconName == SpaceIcons.defaultName)
        try t.space.setIcon(nil)
        try t.space.setIcon(SpaceIcons.defaultName)
        #expect(try Data(contentsOf: fichier) == Data(ancien.utf8), "l'icône n'a pas changé : fichier intact")
    }

    @Test func iconeEnregistreeDansSpaceJson() throws {
        let t = try SpaceTemp(["A.md": "a", ".superdown/space.json": #"{"name":"Projet","favorites":["A.md"]}"#])
        t.space.reloadConfig()
        try t.space.setIcon("star")
        let texte = try #require(t.lire(".superdown/space.json"))
        #expect(texte.contains(#""icon" : "star""#))
        #expect(texte.contains(#""name" : "Projet""#))
        #expect(texte.contains("A.md"), "les favoris restent")
        let relu = SpaceConfig.load(root: t.url)
        #expect(relu.icon == "star")
        #expect(relu.favorites == ["A.md"])
        t.space.reloadConfig()
        #expect(t.space.iconName == "star")
        let date = try SpaceConfig.url(for: t.url).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        try t.space.setIcon("star")
        #expect(try SpaceConfig.url(for: t.url).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == date)
        try t.space.setIcon(nil)
        #expect(t.lire(".superdown/space.json")?.contains("icon") == false, "retour à l'icône par défaut : clé retirée")
    }

    @Test func iconeInconnueDonneLIconeParDefaut() throws {
        let t = try SpaceTemp(["A.md": "a", ".superdown/space.json": #"{"name":"P","icon":"pas.un.symbole.xyz"}"#])
        t.space.reloadConfig()
        #expect(t.space.config.icon == "pas.un.symbole.xyz", "gardée telle quelle dans le fichier")
        #expect(SpaceIcons.image(named: t.space.iconName) != nil, "mais dessinée avec l'icône par défaut")
    }

    // MARK: Le catalogue du sélecteur d'icône

    @Test func catalogueDUneSoixantaineDeSymbolesQuiExistent() {
        let tous = SpaceIcons.all
        #expect((55...70).contains(tous.count))
        #expect(Set(tous).count == tous.count, "sans doublon")
        #expect(tous.first == SpaceIcons.defaultName)
        for nom in tous { #expect(NSImage(systemSymbolName: nom, accessibilityDescription: nil) != nil, "\(nom)") }
    }

    @Test func rechercheParNom() {
        #expect(SpaceIcons.search("") == SpaceIcons.all)
        #expect(SpaceIcons.search("  ") == SpaceIcons.all)
        let livres = SpaceIcons.search("book")
        #expect(!livres.isEmpty)
        #expect(livres.allSatisfy { $0.contains("book") })
        #expect(SpaceIcons.search("BOOK") == livres, "sans tenir compte des majuscules")
        #expect(SpaceIcons.search("zzzz").isEmpty)
        #expect(SpaceIcons.search("music note").contains("music.note"), "les points du nom valent des espaces")
    }

    // MARK: La rangée en bas de la barre latérale

    @Test func rangeeUneIconeParSpaceCeluiDeLaFenetreEnSurbrillance() throws {
        let a = try SpaceTemp(["A.md": "a"])
        let b = try SpaceTemp(["B.md": "b"])
        try b.space.setIcon("leaf")
        let rangee = SpaceBarItem.items(spaces: [a.space, b.space], current: b.space)
        #expect(rangee.map(\.id) == [a.space.id, b.space.id], "dans l'ordre des Spaces (⌃⌘1, ⌃⌘2…)")
        #expect(rangee.map(\.name) == [a.space.name, b.space.name])
        #expect(rangee.map(\.icon) == [SpaceIcons.defaultName, "leaf"])
        #expect(rangee.map(\.isCurrent) == [false, true])
        let c = try SpaceTemp(["C.md": "c"])
        try FileManager.default.removeItem(at: c.url)
        #expect(SpaceBarItem.items(spaces: [a.space, c.space], current: a.space).map(\.id) == [a.space.id],
                "dossier absent : pas d'icône")
        #expect(SpaceBarItem.items(spaces: [a.space, c.space], current: c.space).map(\.id) == [a.space.id, c.space.id],
                "sauf pour le Space de la fenêtre")
    }

    @Test func laBarreLateraleMontreLaRangee() throws {
        let a = try SpaceTemp(["A.md": "a"])
        let b = try SpaceTemp(["B.md": "b"])
        let bar = a.fenetre.sidebar.spaceBar
        let ids = bar.buttons.map(\.spaceID)
        #expect(ids.contains(a.space.id) && ids.contains(b.space.id))
        #expect(bar.buttons.first { $0.spaceID == a.space.id }?.isCurrent == true)
        #expect(bar.buttons.first { $0.spaceID == b.space.id }?.isCurrent == false)
        #expect(bar.buttons.first { $0.spaceID == b.space.id }?.toolTip == b.space.name)
        var choisi: UUID?
        a.fenetre.sidebar.onSelectSpace = { choisi = $0.id }
        bar.buttons.first { $0.spaceID == b.space.id }?.performClick(nil)
        #expect(choisi == b.space.id)
        try b.space.setIcon("flame")
        SpaceStore.shared.save()
        #expect(bar.buttons.first { $0.spaceID == b.space.id }?.symbolName == "flame", "l'icône changée se voit tout de suite")
    }

    /// Des icônes pour la rangée, sans créer de Spaces.
    private func icones(_ n: Int) -> [SpaceBarItem] {
        (0..<n).map { SpaceBarItem(id: UUID(), name: "S\($0)", icon: SpaceIcons.defaultName, isCurrent: $0 == 0) }
    }

    @Test func rangeeCentreeEspaceeEtAereeEnHauteur() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let bar = t.fenetre.sidebar.spaceBar
        for n in 1...3 {
            bar.update(icones(n))
            bar.window?.layoutIfNeeded()
            bar.layoutSubtreeIfNeeded()
            let cadres = bar.buttons.map { $0.convert($0.bounds, to: bar) }
            let rangee = cadres.dropFirst().reduce(cadres[0]) { $0.union($1) }
            #expect(abs(rangee.midX - bar.bounds.midX) <= 1, "\(n) Space(s) : rangée centrée dans la barre (\(rangee), \(bar.bounds))")
            #expect(rangee.maxX <= bar.gear.frame.minX, "la roue dentée ne chevauche pas la rangée")
            for (g, d) in zip(cadres, cadres.dropFirst()) {
                #expect(d.minX - g.maxX >= 8, "écart entre deux icônes : \(d.minX - g.maxX)")
            }
            for b in bar.buttons {
                let fond = b.convert(b.selectionRect, to: bar)
                #expect(fond.width == 26 && fond.height == 26, "fond de sélection carré 26 × 26 : \(fond.size)")
                #expect(fond.minY - bar.bounds.minY >= 6 && bar.bounds.maxY - fond.maxY >= 6,
                        "air au-dessus et au-dessous du fond de sélection (\(fond), barre \(bar.bounds))")
            }
        }
    }

    @Test func rangeeTropLongueDefileDepuisLaGaucheSansToucherLePlus() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let bar = t.fenetre.sidebar.spaceBar
        bar.update(icones(30))
        bar.window?.layoutIfNeeded()
        bar.layoutSubtreeIfNeeded()
        let clip = try #require(bar.buttons[0].enclosingScrollView?.contentView)
        let visible = clip.convert(clip.bounds, to: bar)
        let premiere = bar.buttons[0].convert(bar.buttons[0].bounds, to: bar)
        let derniere = bar.buttons[29].convert(bar.buttons[29].bounds, to: bar)
        #expect(derniere.maxX > visible.maxX, "la rangée déborde : elle défile")
        #expect(abs(premiere.minX - visible.minX) <= 1, "elle part de la gauche (\(premiere), \(visible))")
        #expect(visible.maxX <= bar.gear.frame.minX, "la partie visible ne passe pas sous la roue dentée")
    }

    // MARK: Changer de Space dans la même fenêtre

    @Test func changerDeSpaceDansLaMemeFenetre() throws {
        let a = try SpaceTemp(["A.md": "texte a", "A2.md": "a2"])
        let b = try SpaceTemp(["B.md": "texte b", "Autre.md": "x"])
        b.space.lastPage = b.url.appendingPathComponent("B.md")
        let f = a.fenetre
        f.open(a.url.appendingPathComponent("A.md"))
        f.open(a.url.appendingPathComponent("A2.md"))
        f.switchSpace(to: b.space)
        #expect(f.space.id == b.space.id)
        #expect(f.sidebar.space.id == b.space.id)
        #expect(a.lignesDe(f).first == "[\(b.url.lastPathComponent)]", "la barre latérale passe à ce Space")
        #expect(a.lignesDe(f).contains("Autre"))
        #expect(!a.lignesDe(f).contains("A2"))
        #expect(f.editor.text == "texte b", "dernière page ouverte de ce Space")
        #expect(f.window?.title == "B.md")
        #expect(f.window?.subtitle == b.space.name)
        #expect(f.editor.spaceRoots == [b.url])
        #expect(f.sidebar.spaceBar.buttons.first { $0.spaceID == b.space.id }?.isCurrent == true)
        let retour = NSMenuItem(title: "", action: #selector(SpaceWindowController.goBack(_:)), keyEquivalent: "")
        #expect(!f.validateMenuItem(retour), "historique propre à chaque Space : rien avant B")
        f.switchSpace(to: a.space)
        #expect(f.editor.text == "a2")
        #expect(f.validateMenuItem(retour), "l'historique de A revient")
        f.goBack(nil)
        #expect(f.editor.text == "texte a")
    }

    @Test func spaceSansDernierePageMontreLaPageVide() throws {
        let a = try SpaceTemp(["A.md": "a"])
        let b = try SpaceTemp(["B.md": "b"])
        b.space.lastPage = nil
        a.fenetre.open(a.url.appendingPathComponent("A.md"))
        a.fenetre.switchSpace(to: b.space)
        #expect(a.fenetre.session == nil)
        #expect(a.fenetre.window?.title == b.space.name)
    }

    @Test func pageModifieeEnregistreeAvantLeChangement() throws {
        let a = try SpaceTemp(["A.md": "a"])
        let b = try SpaceTemp(["B.md": "b"])
        let f = a.fenetre
        f.open(a.url.appendingPathComponent("A.md"))
        f.editor.textView.setSelectedRange(NSRange(location: 1, length: 0))
        f.editor.textView.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        f.switchSpace(to: b.space)
        #expect(a.lire("A.md") == "a!")
    }

    @Test func spaceDejaAfficheAilleursPasseAuPremierPlan() throws {
        let a = try SpaceTemp(["A.md": "a"])
        let b = try SpaceTemp(["B.md": "b"])
        let fenetres = SpaceWindows()
        var devant: SpaceWindowController?
        fenetres.bringToFront = { devant = $0 }
        fenetres.register(a.fenetre)
        fenetres.register(b.fenetre)
        let resultat = fenetres.switchSpace(of: a.fenetre, to: b.space)
        #expect(resultat === b.fenetre)
        #expect(devant === b.fenetre)
        #expect(a.fenetre.space.id == a.space.id, "la fenêtre de départ garde son Space : pas deux fenêtres sur B")
        let c = try SpaceTemp(["C.md": "c"])
        devant = nil
        #expect(fenetres.switchSpace(of: a.fenetre, to: c.space) === a.fenetre)
        #expect(a.fenetre.space.id == c.space.id)
        #expect(devant == nil)
    }

    @Test func spacesRouvertsSuiventLeChangement() throws {
        let a = try SpaceTemp(["A.md": "a"])
        let b = try SpaceTemp(["B.md": "b"])
        let store = SpaceStore.shared
        let avant = store.openSpaceIDs
        defer { store.openSpaceIDs = avant }
        store.openSpaceIDs = [a.space.id]
        let fenetres = SpaceWindows()
        fenetres.bringToFront = { _ in }
        fenetres.register(a.fenetre)
        fenetres.switchSpace(of: a.fenetre, to: b.space)
        #expect(store.openSpaceIDs == [b.space.id], "rouvert au lancement : le Space affiché, plus celui quitté")
        #expect(store.recentSpaceIDs.first == b.space.id)
    }

    @Test func changerDeSpaceLibereLaBibliothequeDuSpaceQuitte() throws {
        let a = try SpaceTemp(["A.md": "a", "Dossier/Page.md": "p"])
        let b = try SpaceTemp(["B.md": "b"])
        let f = a.fenetre
        weak var ancienneLigne: SidebarItem?
        autoreleasepool {
            _ = a.lignes
            ancienneLigne = a.element("A")
        }
        #expect(f.sidebar.cachedEntryCount > 0)
        #expect(ancienneLigne != nil)
        autoreleasepool { f.switchSpace(to: b.space) }
        #expect(ancienneLigne == nil, "les lignes du Space quitté ne restent pas en mémoire")
        #expect(f.sidebar.cachedEntryCount <= 4)
    }
}
