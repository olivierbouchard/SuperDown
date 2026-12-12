import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Un Space sur un dossier temporaire, avec une fenêtre jamais affichée.
@MainActor
final class SpaceTemp {
    let url: URL
    let space: Space
    let fenetre: SpaceWindowController

    /// `store` : un registre de Spaces à part (épinglés propres au test), sinon le registre commun des tests.
    init(_ fichiers: [String: String], store: SpaceStore? = nil) throws {
        _ = NSApplication.shared
        LibraryOperations.trashAction = { try FileManager.default.removeItem(at: $0) }
        url = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-space-\(UUID().uuidString)", isDirectory: true)
        for (chemin, texte) in fichiers {
            let u = url.appendingPathComponent(chemin)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            if chemin.hasSuffix("/") { try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) }
            else { try Data(texte.utf8).write(to: u) }
        }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        space = (store ?? SpaceStore.shared).space(forRoot: url)
        fenetre = SpaceWindowController(space: space, theme: EditorTheme())
        _ = fenetre.sidebar.view
        _ = fenetre.page.view
    }

    deinit {
        let u = url
        try? FileManager.default.removeItem(at: u)
    }

    func lire(_ c: String) -> String? { try? String(contentsOf: url.appendingPathComponent(c), encoding: .utf8) }
    func existe(_ c: String) -> Bool { FileManager.default.fileExists(atPath: url.appendingPathComponent(c).path) }

    /// Les titres des lignes visibles de la barre latérale.
    var lignes: [String] { lignesDe(fenetre) }

    /// Les lignes visibles de la barre latérale d'une fenêtre (peut-être passée à un autre Space).
    func lignesDe(_ f: SpaceWindowController) -> [String] {
        let o = f.sidebar.outline
        return (0..<o.numberOfRows).compactMap { r in
            guard let i = o.item(atRow: r) as? SidebarItem else { return nil }
            switch i.kind {
            case .favoritesSection: return "[Favorites]"
            case .locationSection(let l, _): return "[\(l.name)]"
            case .node(let n): return String(repeating: "  ", count: o.level(forRow: r) - 1) + n.title
            case .favorite(let u): return "★ " + u.deletingPathExtension().lastPathComponent
            case .pinnedSection: return "[Pinned]"
            case .pinned(let p): return "📌 " + p.displayName + (p.available ? "" : " (missing)")
            }
        }
    }

    func attendre(_ secondes: Double = 0.6) { RunLoop.main.run(until: Date().addingTimeInterval(secondes)) }

    func element(_ titre: String) -> SidebarItem? {
        let o = fenetre.sidebar.outline
        return (0..<o.numberOfRows).compactMap { o.item(atRow: $0) as? SidebarItem }.first { $0.node?.title == titre }
    }

    func depliable(_ titre: String) -> Bool {
        guard let i = element(titre) else { return false }
        return fenetre.sidebar.outline.isExpandable(i)
    }
}

@MainActor @Suite(.serialized) struct SpaceTests {
    @Test func barreLateraleMontreLesPagesFacon​Notion() throws {
        let t = try SpaceTemp(["Projet.md": "p", "Projet/Tâche.md": "t", "Notes/Idée.md": "i", "image.png": "x", "Accueil.md": "a"])
        #expect(t.lignes == ["[\(t.url.lastPathComponent)]", "Accueil", "Notes", "Projet"])
        let o = t.fenetre.sidebar.outline
        o.expandItem(o.item(atRow: 2))
        #expect(t.lignes.contains("  Idée"))
        #expect(t.space.expanded.contains { $0.hasSuffix("/Notes") })
    }

    @Test func triangleSeulementAvecUnEnfantVisible() throws {
        let t = try SpaceTemp([
            "Projet.md": "p", "Projet/.DS_Store": "", "Projet/Tâche.md": "t",
            "AvecImage.md": "a", "AvecImage/Tâche 2.md": "t2", "AvecImage/image.png": "x",
            "Illustree.md": "i", "Illustree/.DS_Store": "", "Illustree/image.png": "x",
            "ADeplacer.md": "d", "ADeplacer/Sous.md": "s",
            "Notes/Idée.md": "n",
            "Témoin.md": "v", "Témoin/Sous-page.md": "s",
        ])
        #expect(t.depliable("Projet"))
        #expect(t.depliable("AvecImage"))
        #expect(!t.depliable("Illustree"))
        #expect(t.depliable("ADeplacer"))
        #expect(t.depliable("Notes"))
        #expect(t.depliable("Témoin"))

        let o = t.fenetre.sidebar.outline
        o.expandItem(t.element("Projet"))
        o.expandItem(t.element("AvecImage"))
        o.expandItem(t.element("ADeplacer"))
        o.expandItem(t.element("Notes"))
        #expect(t.lignes.contains("  Tâche") && t.lignes.contains("  Tâche 2") && t.lignes.contains("  Sous") && t.lignes.contains("  Idée"))

        // Suppression de la dernière sous-page : Projet/ (qui n'avait plus que .DS_Store) est mis à la Corbeille.
        let tache = try #require(t.element("Tâche")?.node)
        t.fenetre.sidebar.trash(tache)
        #expect(!t.existe("Projet"))
        #expect(!t.lignes.contains("  Tâche"))
        #expect(!t.depliable("Projet"))

        // Dossier avec image.png : gardé sur le disque, mais la ligne n'est plus dépliable.
        let tache2 = try #require(t.element("Tâche 2")?.node)
        t.fenetre.sidebar.trash(tache2)
        #expect(t.existe("AvecImage") && t.existe("AvecImage/image.png"))
        #expect(!t.lignes.contains("  Tâche 2"))
        #expect(!t.depliable("AvecImage"))

        // Groupe devenu vide : gardé sur le disque et dans la barre, mais plus dépliable.
        let idee = try #require(t.element("Idée")?.node)
        t.fenetre.sidebar.trash(idee)
        #expect(t.existe("Notes"))
        #expect(t.lignes.contains("Notes") && !t.lignes.contains("  Idée"))
        #expect(!t.depliable("Notes"))

        // Déplacement de la dernière sous-page : ADeplacer/ vide part à la Corbeille et ADeplacer n'est plus dépliable.
        let sous = try #require(t.element("Sous")?.node)
        t.fenetre.sidebar.move(sous, into: t.url.appendingPathComponent("Notes"))
        #expect(!t.existe("ADeplacer"))
        #expect(!t.depliable("ADeplacer"))
        #expect(t.depliable("Notes"))

        #expect(t.depliable("Témoin"))
    }

    @Test func racinesDuSpaceJamaisSupprimees() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let ext = try SpaceTemp(["B.md": "b"])
        #expect(t.space.addExternal(ext.url))
        defer { t.space.removeExternal(ext.url) }
        t.fenetre.sidebar.reload()

        // Fichiers .md homonymes à côté du dossier principal et de l'emplacement externe.
        let homonymePrincipal = t.url.deletingLastPathComponent().appendingPathComponent(t.url.lastPathComponent + ".md")
        let homonymeExterne = ext.url.deletingLastPathComponent().appendingPathComponent(ext.url.lastPathComponent + ".md")
        try Data("x".utf8).write(to: homonymePrincipal)
        try Data("y".utf8).write(to: homonymeExterne)
        defer {
            try? FileManager.default.removeItem(at: homonymePrincipal)
            try? FileManager.default.removeItem(at: homonymeExterne)
        }

        let b = try #require(t.element("B")?.node)
        t.fenetre.sidebar.move(b, into: t.url)
        #expect(FileManager.default.fileExists(atPath: ext.url.path))

        let bDeplace = try #require(t.element("B")?.node)
        t.fenetre.sidebar.trash(bDeplace)
        let a = try #require(t.element("A")?.node)
        t.fenetre.sidebar.trash(a)
        #expect(FileManager.default.fileExists(atPath: t.url.path))
    }

    @Test func ouvrirEnregistrerEtNePasReecrireSansRaison() throws {
        let initial = "# A\n\n> citation\n\n<details>\n<summary>Titre</summary>\n\nContenu\n\n</details>\n"
        let t = try SpaceTemp(["A.md": initial, "B.md": "texte b"])
        let a = t.url.appendingPathComponent("A.md")
        let date = try a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        t.fenetre.open(a)
        #expect(t.fenetre.editor.text == initial)
        t.fenetre.editor.toggleAllFolds()
        t.fenetre.open(t.url.appendingPathComponent("B.md"))
        #expect(try a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == date)
        #expect(t.lire("A.md") == initial)
        t.fenetre.editor.textView.setSelectedRange(NSRange(location: 7, length: 0))
        t.fenetre.editor.textView.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        t.fenetre.open(a)
        #expect(t.lire("B.md") == "texte b!")
    }

    @Test func titreRenommeLaPageEtSesSousPages() throws {
        let t = try SpaceTemp(["Projet.md": "p", "Projet/Tâche.md": "t"])
        t.fenetre.open(t.url.appendingPathComponent("Projet.md"))
        #expect(t.fenetre.titreBarre.titre.stringValue == "Projet.md")
        #expect(t.fenetre.renameFromTitle("Chantier"))
        #expect(t.existe("Chantier.md") && t.existe("Chantier/Tâche.md") && !t.existe("Projet.md"))
        #expect(t.fenetre.session?.url.lastPathComponent == "Chantier.md")
        t.fenetre.editor.textView.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        t.fenetre.session?.save()
        #expect(t.lire("Chantier.md") == "xp" && !t.existe("Projet.md"))
        #expect(t.lignes.contains("Chantier"))
    }

    @Test func renommerLaPageOuverteSuitSesImages() throws {
        let t = try SpaceTemp(["Voyage.md": "Intro\n\n![](Voyage/a.png)\n", "Voyage/a.png": "x"])
        t.fenetre.open(t.url.appendingPathComponent("Voyage.md"))
        #expect(t.fenetre.editor.documentURL?.lastPathComponent == "Voyage.md")
        #expect(t.fenetre.editor.spaceRoots.map(\.lastPathComponent) == [t.url.lastPathComponent])
        #expect(t.fenetre.renameFromTitle("Été 2026"))
        let attendu = "Intro\n\n![](Été%202026/a.png)\n"
        #expect(t.lire("Été 2026.md") == attendu)
        #expect(t.fenetre.editor.text == attendu, "la page ouverte reprend ses liens réécrits tout de suite")
        #expect(t.fenetre.editor.documentURL?.lastPathComponent == "Été 2026.md")
        t.fenetre.editor.textView.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        t.attendre()
        #expect(t.fenetre.editor.text == "x" + attendu, "pas de conflit avec l'avis de macOS qui arrive ensuite")
        t.fenetre.session?.save()
        #expect(t.lire("Été 2026.md") == "x" + attendu)
    }

    @Test func nouvellePage() throws {
        let t = try SpaceTemp(["A.md": "a"])
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        t.fenetre.newPage(nil)
        #expect(t.existe("Untitled.md"))
        #expect(t.fenetre.session?.url.lastPathComponent == "Untitled.md")
        #expect(t.fenetre.titreBarre.titre.stringValue == "Untitled.md", "le nom est dans la barre du haut")
        #expect(t.lignes.contains("Untitled"))
    }

    @Test func nouvellePageACoteOuEnHaut() throws {
        let t = try SpaceTemp(["Projet.md": "p", "Projet/Tâche.md": "t"])
        t.fenetre.open(t.url.appendingPathComponent("Projet/Tâche.md"))
        t.fenetre.newPage(nil)
        #expect(t.existe("Projet/Untitled.md"), "d'office : à côté de la page ouverte")
        SpaceWindows.shared.newPagePlacement = .top
        defer { SpaceWindows.shared.newPagePlacement = .besideOpenPage }
        t.fenetre.newPage(nil)
        #expect(t.existe("Untitled.md"), "réglage « en haut du Space » : à la racine du dossier principal")
    }

    @Test func spacesRouvertsAuLancement() throws {
        let a = try SpaceTemp(["A.md": "a"])
        let b = try SpaceTemp(["B.md": "b"])
        let store = SpaceStore.shared
        store.openSpaceIDs = [a.space.id]
        #expect(store.spacesToOpen(always: nil).map(\.id) == [a.space.id], "d'office : les derniers ouverts")
        #expect(store.spacesToOpen(always: b.space.id).map(\.id) == [b.space.id], "toujours ce Space")
        #expect(store.spacesToOpen(always: UUID()).map(\.id) == [a.space.id], "Space retiré : les derniers ouverts")
        try FileManager.default.removeItem(at: b.url)
        #expect(store.spacesToOpen(always: b.space.id).map(\.id) == [a.space.id], "dossier absent : les derniers ouverts")
        store.openSpaceIDs = []
    }

    @Test func historique() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"])
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        t.fenetre.open(t.url.appendingPathComponent("B.md"))
        t.fenetre.goBack(nil)
        #expect(t.fenetre.editor.text == "a")
        t.fenetre.goForward(nil)
        #expect(t.fenetre.editor.text == "b")
    }

    @Test func rechargeSiModifieeAilleurs() throws {
        let t = try SpaceTemp(["A.md": "avant"])
        let a = t.url.appendingPathComponent("A.md")
        t.fenetre.open(a)
        try LibraryOperations.coordinateWriting(a) { try Data("après".utf8).write(to: $0) }
        for _ in 0..<30 where t.fenetre.editor.text != "après" { t.attendre(0.2) }
        #expect(t.fenetre.editor.text == "après")
    }

    @Test func favorisEtDeplacement() throws {
        let t = try SpaceTemp(["A.md": "a", "Dossier/": ""])
        let a = t.url.appendingPathComponent("A.md")
        try t.space.setFavorite(a, true)
        t.fenetre.sidebar.reload()
        #expect(t.lignes.first == "[Favorites]" && t.lignes.contains("★ A"))
        #expect(t.lire(".superdown/space.json")?.contains("A.md") == true)
        let n = try #require(Library.node(for: a))
        t.fenetre.sidebar.move(n, into: t.url.appendingPathComponent("Dossier"))
        #expect(t.existe("Dossier/A.md"))
        #expect(t.space.favoriteURLs.map(\.lastPathComponent) == ["A.md"])
        #expect(t.space.isFavorite(t.url.appendingPathComponent("Dossier/A.md")))
    }

    @Test func emplacementExterne() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let ext = try SpaceTemp(["Partage.md": "p"])
        #expect(t.space.addExternal(ext.url))
        #expect(!t.space.addExternal(ext.url))
        #expect(!t.space.addExternal(t.url.appendingPathComponent("sous")))
        t.fenetre.sidebar.reload()
        #expect(t.lignes.contains("[\(ext.url.lastPathComponent)]") && t.lignes.contains("Partage"))
        t.space.removeExternal(ext.url)
    }
}

@MainActor @Suite(.serialized) struct RechercheTests {
    @Test func rechercheParTitreDansToutLeSpace() throws {
        let t = try SpaceTemp(["Projet.md": "", "Projet/Tâche à faire.md": "", "Archives/Vieux projet.md": "", "Autre.md": ""])
        let ext = try SpaceTemp(["Projets partagés.md": ""])
        _ = t.space.addExternal(ext.url)
        let f = QuickFindController(space: t.space)
        f.loadTitles()
        attendreTitres(f, t)
        f.update("proj")
        #expect(f.results.map(\.title) == ["Projet", "Projets partagés", "Vieux projet"])
        f.update("tache")
        #expect(f.results.map(\.title) == ["Tâche à faire"])
        #expect(f.results.first?.place == t.url.lastPathComponent + "/Projet")
        t.space.removeExternal(ext.url)
    }

    func attendreTitres(_ f: QuickFindController, _ t: SpaceTemp) {
        let fin = Date().addingTimeInterval(5)
        while f.isLoadingTitles, Date() < fin { t.attendre(0.02) }
        #expect(!f.isLoadingTitles)
    }

    /// ⇧⌘F lisait les noms de toutes les pages du Space sur le fil principal, à l'ouverture : dans un Space de code
    /// (≈ 1,5 million d'éléments), l'app restait figée 23 s avant d'afficher la recherche (2026-12-08). La lecture se fait
    /// désormais hors du fil principal ; ce qui est tapé entre-temps est cherché à l'arrivée des titres.
    @Test func lesTitresSontLusHorsDuFilPrincipalEtLeTexteTapeEntreTempsEstCherche() throws {
        let t = try SpaceTemp(["Projet.md": "", "Autre.md": ""])
        let f = QuickFindController(space: t.space)
        f.loadTitles()
        // Rien n'a encore été lu : la lecture rend ses titres par la boucle principale, qui n'a pas encore tourné.
        #expect(f.isLoadingTitles)
        f.field.stringValue = "proj"
        f.update("proj")
        #expect(f.results.isEmpty)
        attendreTitres(f, t)
        #expect(f.results.map(\.title) == ["Projet"])
    }
}
