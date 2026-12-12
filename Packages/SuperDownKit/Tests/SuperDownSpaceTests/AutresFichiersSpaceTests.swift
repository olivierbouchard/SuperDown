import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore

/// Les autres fichiers et les fichiers cachés dans la barre latérale d'un Space, et leur réglage par Space.
@MainActor @Suite(.serialized) struct AutresFichiersSpaceTests {
    static let fichiers = [
        "Projet.md": "p", "Projet/Tâche.md": "t", "Projet/plan.pdf": "pdf", "photo.png": "x", "Notes/Idée.md": "i",
        ".env": "secret", ".cache.md": "c",
    ]

    @Test func parDefautSeulementLesPages() throws {
        let t = try SpaceTemp(Self.fichiers)
        #expect(!t.space.showOtherFiles && !t.space.showHiddenFiles)
        #expect(t.lignes == ["[\(t.url.lastPathComponent)]", "Notes", "Projet"])
    }

    @Test func autresFichiersRangesAvecLesPages() throws {
        let t = try SpaceTemp(Self.fichiers)
        t.fenetre.setShowOtherFiles(true)
        #expect(t.lignes == ["[\(t.url.lastPathComponent)]", "Notes", "photo.png", "Projet"])
        let o = t.fenetre.sidebar.outline
        o.expandItem(t.element("Projet"))
        #expect(t.lignes.suffix(3) == ["Projet", "  plan.pdf", "  Tâche"])
        t.fenetre.setShowOtherFiles(false)
        #expect(t.lignes == ["[\(t.url.lastPathComponent)]", "Notes", "Projet", "  Tâche"])
    }

    @Test func fichiersCaches() throws {
        let t = try SpaceTemp(Self.fichiers)
        t.fenetre.setShowHiddenFiles(true)
        #expect(t.lignes == ["[\(t.url.lastPathComponent)]", ".cache", "Notes", "Projet"])
        t.fenetre.setShowOtherFiles(true)
        #expect(t.lignes == ["[\(t.url.lastPathComponent)]", ".cache", ".env", "Notes", "photo.png", "Projet"])
        #expect(t.element(".env")?.node?.isHidden == true)
        #expect(t.element("photo.png")?.node?.isHidden == false)
    }

    @Test func reglagesRetenusPourChaqueSpace() throws {
        let suite = UUID().uuidString
        let defaults = AppDefaults.temporary(name: suite)
        defer { AppDefaults.erase(suite) }
        let a = FileManager.default.temporaryDirectory.appendingPathComponent("sd-a-\(UUID().uuidString)", isDirectory: true)
        let b = FileManager.default.temporaryDirectory.appendingPathComponent("sd-b-\(UUID().uuidString)", isDirectory: true)
        for u in [a, b] { try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) }
        defer { for u in [a, b] { try? FileManager.default.removeItem(at: u) } }

        let store = SpaceStore(defaults: defaults)
        let sa = store.space(forRoot: a)
        let sb = store.space(forRoot: b)
        #expect(!sa.showOtherFiles && !sa.showHiddenFiles && !sb.showOtherFiles && !sb.showHiddenFiles)
        sa.showOtherFiles = true
        sb.showHiddenFiles = true
        store.save()

        let rouvert = SpaceStore(defaults: defaults)
        let ra = try #require(rouvert.space(id: sa.id))
        let rb = try #require(rouvert.space(id: sb.id))
        #expect(ra.showOtherFiles && !ra.showHiddenFiles)
        #expect(!rb.showOtherFiles && rb.showHiddenFiles)
        // Rien n'est écrit dans le dossier de l'utilisateur.
        #expect(!FileManager.default.fileExists(atPath: a.appendingPathComponent(".superdown").path))
        #expect(!FileManager.default.fileExists(atPath: b.appendingPathComponent(".superdown").path))
    }

    @Test func ancienEnregistrementSansLesOptions() throws {
        let suite = UUID().uuidString
        let defaults = AppDefaults.temporary(name: suite)
        defer { AppDefaults.erase(suite) }
        let id = UUID()
        let json = "[{\"id\":\"\(id.uuidString)\",\"root\":{\"path\":\"/tmp\"},\"externals\":[],\"expanded\":[]}]"
        defaults.set(Data(json.utf8), forKey: "SuperDownSpaces")
        let s = try #require(SpaceStore(defaults: defaults).space(id: id))
        #expect(!s.showOtherFiles && !s.showHiddenFiles)
    }

    @Test func menuViewCocheEtRetenu() throws {
        let t = try SpaceTemp(Self.fichiers)
        let autres = NSMenuItem(title: "Show Other Files", action: #selector(SpaceWindowController.toggleShowOtherFiles(_:)), keyEquivalent: "")
        let caches = NSMenuItem(title: "Show Hidden Files", action: #selector(SpaceWindowController.toggleShowHiddenFiles(_:)), keyEquivalent: "")
        #expect(t.fenetre.validateMenuItem(autres) && autres.state == .off)
        #expect(t.fenetre.validateMenuItem(caches) && caches.state == .off)
        t.fenetre.toggleShowOtherFiles(nil)
        #expect(t.space.showOtherFiles && !t.space.showHiddenFiles)
        _ = t.fenetre.validateMenuItem(autres)
        #expect(autres.state == .on)
        #expect(t.lignes.contains("photo.png"))
        t.fenetre.toggleShowHiddenFiles(nil)
        _ = t.fenetre.validateMenuItem(caches)
        #expect(caches.state == .on && t.space.showHiddenFiles)
        #expect(t.lignes.contains(".env"))
        t.fenetre.toggleShowOtherFiles(nil)
        #expect(!t.space.showOtherFiles && !t.lignes.contains("photo.png"))
    }

    @Test func clicSurUnAutreFichierNOuvreRien() throws {
        let t = try SpaceTemp(Self.fichiers)
        t.fenetre.setShowOtherFiles(true)
        var ouvert: [URL] = []
        t.fenetre.sidebar.onOpen = { url, _ in ouvert.append(url) }
        let photo = try #require(t.element("photo.png"))
        t.fenetre.sidebar.activate(photo, newTab: false)
        t.fenetre.sidebar.activate(photo, newTab: true)
        #expect(ouvert.isEmpty && t.fenetre.session == nil)
        let o = t.fenetre.sidebar.outline
        #expect(o.selectedRow == o.row(forItem: photo))
        #expect(photo.pageURL == nil)
        // Un clic sur une page ouvre toujours la page.
        t.fenetre.sidebar.activate(try #require(t.element("Projet")), newTab: false)
        #expect(ouvert == [t.url.appendingPathComponent("Projet.md")])
    }

    @Test func laSelectionResteSurLeFichierApresUneRelecture() throws {
        let t = try SpaceTemp(Self.fichiers)
        t.fenetre.setShowOtherFiles(true)
        let photo = try #require(t.element("photo.png"))
        t.fenetre.sidebar.activate(photo, newTab: false)
        t.fenetre.sidebar.reload()
        let o = t.fenetre.sidebar.outline
        #expect((o.item(atRow: o.selectedRow) as? SidebarItem)?.node?.title == "photo.png")
        // Une page ouverte reprend la sélection.
        t.fenetre.open(t.url.appendingPathComponent("Projet.md"))
        #expect((o.item(atRow: o.selectedRow) as? SidebarItem)?.node?.title == "Projet")
    }

    @Test func menuContextuelDUnAutreFichier() throws {
        let t = try SpaceTemp(Self.fichiers)
        t.fenetre.setShowOtherFiles(true)
        let photo = try #require(t.element("photo.png"))
        let menu = NSMenu()
        t.fenetre.sidebar.fill(menu, for: photo)
        let titres = menu.items.map(\.title)
        #expect(titres.contains("Show in Finder") && titres.contains("Rename") && titres.contains("Move To…"))
        #expect(titres.contains("Duplicate") && titres.contains("Open With") && titres.contains("Move to Trash"))
        #expect(!titres.contains("Add Subpage") && !titres.contains("Add to Favorites") && !titres.contains("Delete"))
        // Les pages gardent leur menu.
        let page = NSMenu()
        t.fenetre.sidebar.fill(page, for: try #require(t.element("Projet")))
        #expect(page.items.map(\.title).contains("Delete") && page.items.map(\.title).contains("Add Subpage"))
        #expect(!page.items.map(\.title).contains("Open With"))
    }

    @Test func gestesSurUnAutreFichier() throws {
        let t = try SpaceTemp(Self.fichiers)
        t.fenetre.setShowOtherFiles(true)
        let sidebar = t.fenetre.sidebar
        // Déposer : ni sur un fichier, ni dans un dossier qui n'existe pas ; une page reçoit dans son dossier.
        #expect(sidebar.dropFolder(t.element("photo.png")) == nil)
        #expect(sidebar.dropFolder(t.element("Projet")) == t.url.appendingPathComponent("Projet", isDirectory: true))
        // Glisser dans un groupe, comme une page.
        let photo = try #require(t.element("photo.png")?.node)
        sidebar.move(photo, into: t.url.appendingPathComponent("Notes"))
        #expect(t.existe("Notes/photo.png") && !t.existe("photo.png"))
        // Corbeille.
        let plan = try #require({ () -> LibraryNode? in
            sidebar.outline.expandItem(t.element("Projet"))
            return t.element("plan.pdf")?.node
        }())
        sidebar.trash(plan)
        #expect(!t.existe("Projet/plan.pdf") && t.existe("Projet/Tâche.md"))
        #expect(!t.lignes.contains("  plan.pdf"))
    }

    @Test func renommerUnAutreFichierDansLaBarre() throws {
        let t = try SpaceTemp(Self.fichiers)
        t.fenetre.setShowOtherFiles(true)
        let sidebar = t.fenetre.sidebar
        let photo = try #require(t.element("photo.png"))
        let row = sidebar.outline.row(forItem: photo)
        let cell = try #require(sidebar.outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell)
        let field = try #require(cell.textField)
        #expect(field.isEditable && field.stringValue == "photo.png")
        field.stringValue = "vacances.png"
        sidebar.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
        #expect(t.existe("vacances.png") && !t.existe("photo.png"))
        #expect(t.lignes.contains("vacances.png"))
    }

    @Test func valeurEffectiveFonctionPure() {
        // Choix du Space s'il existe, sinon Settings.
        #expect(Space.effective(choice: nil, defaultSetting: false) == false)
        #expect(Space.effective(choice: nil, defaultSetting: true) == true)
        #expect(Space.effective(choice: true, defaultSetting: false) == true)
        #expect(Space.effective(choice: true, defaultSetting: true) == true)
        #expect(Space.effective(choice: false, defaultSetting: false) == false)
        #expect(Space.effective(choice: false, defaultSetting: true) == false)

        #expect(LibraryFilter.effective(choice: nil, defaultSetting: false) == false)
        #expect(LibraryFilter.effective(choice: nil, defaultSetting: true) == true)
        #expect(LibraryFilter.effective(choice: true, defaultSetting: false) == true)
        #expect(LibraryFilter.effective(choice: true, defaultSetting: true) == true)
        #expect(LibraryFilter.effective(choice: false, defaultSetting: false) == false)
        #expect(LibraryFilter.effective(choice: false, defaultSetting: true) == false)
    }

    @Test func spaceSansChoixSuitSettings() throws {
        let suite = UUID().uuidString
        let defaults = AppDefaults.temporary(name: suite)
        defer { AppDefaults.erase(suite) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sd-space-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SpaceStore(defaults: defaults)
        let space = store.space(forRoot: dir)
        #expect(space.customShowOtherFiles == nil && space.customShowHiddenFiles == nil)
        #expect(!space.showOtherFiles && !space.showHiddenFiles)

        store.defaultShowOtherFiles = true
        store.defaultShowHiddenFiles = true
        #expect(space.showOtherFiles && space.showHiddenFiles)
        #expect(space.libraryFilter.showOtherFiles && space.libraryFilter.showHiddenFiles)

        store.defaultShowOtherFiles = false
        #expect(!space.showOtherFiles && space.showHiddenFiles)
    }

    @Test func choixDuSpaceLemporteSurSettings() throws {
        let suite = UUID().uuidString
        let defaults = AppDefaults.temporary(name: suite)
        defer { AppDefaults.erase(suite) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sd-space-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SpaceStore(defaults: defaults)
        let space = store.space(forRoot: dir)
        store.defaultShowOtherFiles = true

        // Le menu View règle ce Space sur false : ce choix doit l'emporter sur le réglage par défaut (true).
        space.showOtherFiles = false
        #expect(space.customShowOtherFiles == false)
        #expect(space.showOtherFiles == false)

        store.defaultShowOtherFiles = false
        #expect(space.showOtherFiles == false)

        store.defaultShowOtherFiles = true
        #expect(space.showOtherFiles == false)
    }

    @Test func persistanceChoixEtAbsenceDeChoix() throws {
        let suite = UUID().uuidString
        let defaults = AppDefaults.temporary(name: suite)
        defer { AppDefaults.erase(suite) }
        let a = FileManager.default.temporaryDirectory.appendingPathComponent("sd-a-\(UUID().uuidString)", isDirectory: true)
        let b = FileManager.default.temporaryDirectory.appendingPathComponent("sd-b-\(UUID().uuidString)", isDirectory: true)
        let c = FileManager.default.temporaryDirectory.appendingPathComponent("sd-c-\(UUID().uuidString)", isDirectory: true)
        for u in [a, b, c] { try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) }
        defer { for u in [a, b, c] { try? FileManager.default.removeItem(at: u) } }

        let store = SpaceStore(defaults: defaults)
        let sa = store.space(forRoot: a)
        let sb = store.space(forRoot: b)
        let sc = store.space(forRoot: c)
        sb.showOtherFiles = true
        sc.showOtherFiles = false
        store.save()

        let data = try #require(defaults.data(forKey: "SuperDownSpaces"))
        let records = try #require(try? JSONDecoder().decode([SpaceStore.Record].self, from: data))
        let raRec = try #require(records.first { $0.id == sa.id })
        let rbRec = try #require(records.first { $0.id == sb.id })
        let rcRec = try #require(records.first { $0.id == sc.id })
        #expect(raRec.showOtherFiles == nil)
        #expect(rbRec.showOtherFiles == true)
        #expect(rcRec.showOtherFiles == false)

        let store2 = SpaceStore(defaults: defaults)
        let ra2 = try #require(store2.space(id: sa.id))
        let rb2 = try #require(store2.space(id: sb.id))
        let rc2 = try #require(store2.space(id: sc.id))
        #expect(ra2.customShowOtherFiles == nil)
        #expect(rb2.customShowOtherFiles == true)
        #expect(rc2.customShowOtherFiles == false)

        store2.defaultShowOtherFiles = true
        #expect(ra2.showOtherFiles == true)
        #expect(rb2.showOtherFiles == true)
        #expect(rc2.showOtherFiles == false)
    }

    @Test func fenetreOuverteSuitLeChangementDeReglageParDefaut() throws {
        let t = try SpaceTemp(Self.fichiers)
        #expect(!t.lignes.contains("photo.png"))
        #expect(t.space.customShowOtherFiles == nil)

        func lignes(de c: SpaceWindowController) -> [String] { t.lignesDe(c) }

        // La fenêtre du test rejoint le registre commun sans s'afficher (rien sur l'écran des tests).
        let c = t.fenetre
        SpaceWindows.shared.register(c)
        defer {
            SpaceWindows.shared.closed(c)
            SpaceStore.shared.defaultShowOtherFiles = false
        }

        SpaceStore.shared.defaultShowOtherFiles = true
        #expect(c.space.showOtherFiles == true)
        #expect(lignes(de: c).contains("photo.png"))

        SpaceStore.shared.defaultShowOtherFiles = false
        #expect(c.space.showOtherFiles == false)
        #expect(!lignes(de: c).contains("photo.png"))
    }
}
