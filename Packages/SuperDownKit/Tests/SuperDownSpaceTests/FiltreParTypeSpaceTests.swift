import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Issue #15, fonction 3 : le filtre par type en haut de la barre latérale, et la description en info-bulle.
@MainActor @Suite(.serialized) struct FiltreParTypeSpaceTests {
    static let fichiers = [
        "A.md": "---\ntype: Projet\n---\n",
        "B.md": "---\nmetadata:\n  type: Personne\n---\n",
        "Libre.md": "sans en-tête",
        "Personnes/Ada.md": "---\ntype: Personne\ndescription: Pionnière de l'informatique\n---\n",
        "Mixte/P.md": "---\ntype: Projet\n---\n",
        "Mixte/N.md": "rien",
    ]

    /// Attend la fin du parcours des types en arrière-plan.
    func attendreParcours(_ t: SpaceTemp) async {
        await t.fenetre.sidebar.typeFilter.scanned()
        #expect(!t.fenetre.sidebar.typeFilter.isScanning)
    }

    func titresDuMenu(_ t: SpaceTemp) -> [String] {
        t.fenetre.sidebar.typeFilter.menu().items.map { ($0.state == .on ? "✓ " : "") + $0.title }
    }

    func choisir(_ t: SpaceTemp, _ titre: String) async throws {
        let item = try #require(t.fenetre.sidebar.typeFilter.menu().items.first { $0.title == titre })
        item.performAction()
        await attendreParcours(t)
    }

    @Test func sansTypePasDeBouton() async throws {
        let t = try SpaceTemp(["A.md": "x", "B.md": "---\ntitle: B\n---\n"])
        await attendreParcours(t)
        #expect(t.fenetre.sidebar.typeFilter.button.isHidden)
    }

    @Test func menuDesTypesTrouves() async throws {
        let t = try SpaceTemp(Self.fichiers)
        await attendreParcours(t)
        let filtre = t.fenetre.sidebar.typeFilter
        #expect(!filtre.button.isHidden)
        #expect(filtre.button.superview != nil)
        #expect(titresDuMenu(t) == ["✓ All", "", "Personne", "Projet"])
    }

    @Test func choisirUnTypeFiltreLArborescence() async throws {
        let t = try SpaceTemp(Self.fichiers)
        await attendreParcours(t)
        let racine = "[\(t.url.lastPathComponent)]"
        #expect(t.lignes == [racine, "A", "B", "Libre", "Mixte", "Personnes"])
        try await choisir(t, "Projet")
        #expect(t.space.typeFilter == "Projet")
        #expect(titresDuMenu(t) == ["All", "", "Personne", "✓ Projet"])
        // B (Personne) et le dossier Personnes (vidé par le filtre) disparaissent ; Libre (sans type) reste.
        #expect(t.lignes == [racine, "A", "Libre", "Mixte"])
        t.fenetre.sidebar.outline.expandItem(t.element("Mixte"))
        #expect(t.lignes == [racine, "A", "Libre", "Mixte", "  N", "  P"])
        try await choisir(t, "Personne")
        #expect(t.lignes.contains("B") && t.lignes.contains("Personnes") && !t.lignes.contains("A"))
        #expect(t.lignes.contains("  N") && !t.lignes.contains("  P"))
        try await choisir(t, "All")
        #expect(t.space.typeFilter == nil)
        #expect(t.lignes == [racine, "A", "B", "Libre", "Mixte", "  N", "  P", "Personnes"])
    }

    @Test func choixRetenuParSpace() async throws {
        let suite = UUID().uuidString
        let defaults = AppDefaults.temporary(name: suite)
        defer { AppDefaults.erase(suite) }
        let store = SpaceStore(defaults: defaults)
        let t = try SpaceTemp(Self.fichiers, store: store)
        await attendreParcours(t)
        try await choisir(t, "Projet")

        let rouvert = SpaceStore(defaults: defaults)
        let s = try #require(rouvert.space(id: t.space.id))
        #expect(s.typeFilter == "Projet")
        // Une nouvelle fenêtre sur ce Space s'ouvre sans attendre le parcours (jamais sur le fil principal) :
        // l'arborescence est d'abord entière, le bouton montre déjà le filtre, puis elle est filtrée à l'arrivée.
        let f = SpaceWindowController(space: s, theme: EditorTheme())
        _ = f.sidebar.view
        #expect(f.sidebar.typeFilter.isScanning)
        #expect(!f.sidebar.typeFilter.button.isHidden)
        #expect(t.lignesDe(f) == ["[\(t.url.lastPathComponent)]", "A", "B", "Libre", "Mixte", "Personnes"])
        await f.sidebar.typeFilter.scanned()
        #expect(t.lignesDe(f) == ["[\(t.url.lastPathComponent)]", "A", "Libre", "Mixte"])
    }

    @Test func changementsFaitsHorsDeLApp() async throws {
        let t = try SpaceTemp(Self.fichiers)
        await attendreParcours(t)
        try await choisir(t, "Projet")
        // Un autre programme donne un type à la page Libre : elle disparaît après la relecture du disque.
        try Data("---\ntype: Personne\n---\n".utf8).write(to: t.url.appendingPathComponent("Libre.md"))
        t.fenetre.sidebar.diskChanged()
        await attendreParcours(t)
        #expect(!t.lignes.contains("Libre"))
        // Un nouveau type apparaît dans le menu.
        try Data("---\ntype: Lieu\n---\n".utf8).write(to: t.url.appendingPathComponent("Paris.md"))
        t.fenetre.sidebar.diskChanged()
        await attendreParcours(t)
        #expect(titresDuMenu(t) == ["All", "", "Lieu", "Personne", "✓ Projet"])
        // Plus aucune page du type choisi : retour à « All ».
        for c in ["A.md", "Mixte/P.md"] { try FileManager.default.removeItem(at: t.url.appendingPathComponent(c)) }
        t.fenetre.sidebar.diskChanged()
        await attendreParcours(t)
        #expect(t.space.typeFilter == nil)
        #expect(titresDuMenu(t) == ["✓ All", "", "Lieu", "Personne"])
        #expect(t.lignes.contains("Libre") && t.lignes.contains("B"))
    }

    @Test func autreSpaceSansTypeCacheLeBouton() async throws {
        let t = try SpaceTemp(Self.fichiers)
        await attendreParcours(t)
        try await choisir(t, "Projet")
        let autre = try SpaceTemp(["Seule.md": "x"])
        t.fenetre.sidebar.setSpace(autre.space)
        // Rien du Space quitté n'est gardé, même avant la fin du parcours du nouveau.
        #expect(t.fenetre.sidebar.typeFilter.index == PageTypeIndex())
        #expect(t.fenetre.sidebar.typeFilter.button.isHidden)
        await attendreParcours(t)
        #expect(t.fenetre.sidebar.typeFilter.button.isHidden)
        #expect(t.lignes == ["[\(autre.url.lastPathComponent)]", "Seule"])
        // De retour : le filtre du premier Space est toujours là (après son parcours).
        t.fenetre.sidebar.setSpace(t.space)
        await attendreParcours(t)
        #expect(t.lignes == ["[\(t.url.lastPathComponent)]", "A", "Libre", "Mixte"])
    }

    @Test func afficherLesAutresFichiersRelitLeFiltre() async throws {
        let t = try SpaceTemp(["Images/photo.png": "x", "Images/Q.md": "---\ntype: Personne\n---\n", "A.md": "---\ntype: Projet\n---\n"])
        await attendreParcours(t)
        try await choisir(t, "Projet")
        #expect(!t.lignes.contains("Images"), "seulement une page d'un autre type : caché")
        // View › Show Other Files : l'image, sans type, est montrée ; le dossier revient.
        t.fenetre.setShowOtherFiles(true)
        await attendreParcours(t)
        #expect(t.lignes.contains("Images"))
    }

    @Test func descriptionEnInfoBulle() async throws {
        // Plan : la forme du Space d'essai de l'issue #15 (description sous `metadata:`).
        let plan = "---\nname: Plan\nmetadata:\n  type: Projet\n  description: Page de plan et de suivi du projet.\n---\n"
        let t = try SpaceTemp(Self.fichiers.merging(["Plan.md": plan]) { a, _ in a })
        await attendreParcours(t)
        let o = t.fenetre.sidebar.outline
        o.expandItem(t.element("Personnes"))
        func bulle(_ titre: String) throws -> String {
            let row = o.row(forItem: try #require(t.element(titre)))
            let cell = try #require(o.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell)
            return cell.view(cell, stringForToolTip: 0, point: .zero, userData: nil)
        }
        #expect(try bulle("Ada") == "Pionnière de l'informatique")
        #expect(try bulle("Plan") == "Page de plan et de suivi du projet.", "description sous metadata:")
        #expect(try bulle("A") == "", "sans description : pas d'info-bulle")
        #expect(try bulle("Personnes") == "", "un dossier n'en a pas")
        // Lue au moment du survol : un changement du fichier est vu sans relire la barre.
        try Data("---\ndescription: Autre texte\n---\n".utf8).write(to: t.url.appendingPathComponent("A.md"))
        #expect(try bulle("A") == "Autre texte")
    }

    // MARK: 0.8.0 : un seul parcours à la fois

    @Test func rafaleDEvenementsUnSeulParcours() async throws {
        let t = try SpaceTemp(Self.fichiers)
        await attendreParcours(t)
        let filtre = t.fenetre.sidebar.typeFilter
        let avant = filtre.scansStarted
        // 40 événements « on ne sait pas quoi » d'affilée : un seul parcours.
        for _ in 0..<40 { t.fenetre.sidebar.diskChanged() }
        #expect(filtre.isScanning)
        await attendreParcours(t)
        #expect(filtre.scansStarted - avant == 1)
        #expect(filtre.fullScans == 2, "l'ouverture, puis la rafale")
    }

    @Test func changementsSansEffetSurLesTypesPasDeParcours() async throws {
        let t = try SpaceTemp(Self.fichiers.merging(["Code/a.swift": "x"]) { a, _ in a })
        await attendreParcours(t)
        let filtre = t.fenetre.sidebar.typeFilter
        let avant = filtre.fullScans
        func chemin(_ c: String) -> String { t.url.appendingPathComponent(c).path }
        // Du code modifié, un dossier caché, une page sans type nouveau : rien n'est parcouru.
        try Data("y".utf8).write(to: t.url.appendingPathComponent("Code/a.swift"))
        try Data("rien de neuf".utf8).write(to: t.url.appendingPathComponent("Libre.md"))
        t.fenetre.sidebar.diskChanged([DiskChange(path: chemin("Code/a.swift"), isDirectory: false, addedOrRemoved: false),
                                       DiskChange(path: chemin(".git/index"), isDirectory: false, addedOrRemoved: true),
                                       DiskChange(path: chemin("Libre.md"), isDirectory: false, addedOrRemoved: false)])
        await attendreParcours(t)
        #expect(filtre.fullScans == avant, "seule Libre.md a été relue")
        #expect(titresDuMenu(t) == ["✓ All", "", "Personne", "Projet"])
        // Une page avec un type nouveau : parcours complet, le type apparaît.
        try Data("---\ntype: Lieu\n---\n".utf8).write(to: t.url.appendingPathComponent("Paris.md"))
        t.fenetre.sidebar.diskChanged([DiskChange(path: chemin("Paris.md"), isDirectory: false, addedOrRemoved: true)])
        await attendreParcours(t)
        #expect(filtre.fullScans == avant + 1)
        #expect(titresDuMenu(t) == ["✓ All", "", "Lieu", "Personne", "Projet"])
    }

    @Test func fermerLaFenetreArreteLeParcours() async throws {
        let t = try SpaceTemp(Self.fichiers)
        await attendreParcours(t)
        t.fenetre.sidebar.diskChanged()
        #expect(t.fenetre.sidebar.typeFilter.isScanning)
        t.fenetre.sidebar.close()
        #expect(!t.fenetre.sidebar.typeFilter.isScanning, "la demande en attente est oubliée")
    }

    @Test func evenementsDeFSEventsLus() {
        let chemins = ["/a/P.md", "/a/D", "/a/x"] as CFArray
        let flags: [FSEventStreamEventFlags] = [
            FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsFile | kFSEventStreamEventFlagItemModified),
            FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir | kFSEventStreamEventFlagItemRenamed),
            FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs),
        ]
        let lus = flags.withUnsafeBufferPointer {
            SidebarController.changes(count: 3, paths: Unmanaged.passUnretained(chemins).toOpaque(), flags: $0.baseAddress!)
        }
        #expect(lus == [DiskChange(path: "/a/P.md", isDirectory: false, addedOrRemoved: false),
                        DiskChange(path: "/a/D", isDirectory: true, addedOrRemoved: true, renamed: true),
                        DiskChange(path: "/a/x", isDirectory: false, addedOrRemoved: false, rescanAll: true)])
    }

    @Test func choisirUnTypeNeParcourtPasSurLeFilPrincipal() async throws {
        let t = try SpaceTemp(Self.fichiers)
        await attendreParcours(t)
        let racine = "[\(t.url.lastPathComponent)]"
        let item = try #require(t.fenetre.sidebar.typeFilter.menu().items.first { $0.title == "Projet" })
        item.performAction()
        // Le choix rend la main tout de suite : l'arborescence reste entière pendant le parcours, puis est filtrée.
        #expect(t.fenetre.sidebar.typeFilter.isScanning)
        #expect(t.lignes == [racine, "A", "B", "Libre", "Mixte", "Personnes"])
        await attendreParcours(t)
        #expect(t.lignes == [racine, "A", "Libre", "Mixte"])
        // Passer à un autre type : pas de lignes cachées selon l'ancien type pendant le parcours.
        let autre = try #require(t.fenetre.sidebar.typeFilter.menu().items.first { $0.title == "Personne" })
        autre.performAction()
        #expect(t.lignes == [racine, "A", "B", "Libre", "Mixte", "Personnes"])
        await attendreParcours(t)
        #expect(t.lignes.contains("B") && t.lignes.contains("Personnes") && !t.lignes.contains("A"))
    }

    @Test func spaceTropGrandPourFiltrer() async throws {
        let t = try SpaceTemp(Self.fichiers)
        await attendreParcours(t)
        try await choisir(t, "Projet")
        let racine = "[\(t.url.lastPathComponent)]"
        #expect(t.lignes == [racine, "A", "Libre", "Mixte"])
        // Parcours coupé à la limite : une note dans le menu, rien n'est caché, le type choisi est gardé.
        SidebarTypeFilter.scanLimit = 3
        defer { SidebarTypeFilter.scanLimit = PageTypeIndex.scanLimit }
        t.fenetre.sidebar.diskChanged()
        await attendreParcours(t)
        #expect(t.fenetre.sidebar.typeFilter.index.truncated)
        let note = try #require(t.fenetre.sidebar.typeFilter.menu().items.last)
        #expect(note.title == "Space too large to filter" && !note.isEnabled)
        #expect(t.space.typeFilter == "Projet")
        #expect(t.lignes == [racine, "A", "B", "Libre", "Mixte", "Personnes"])
        // Un parcours complet : la note disparaît, le filtre revient.
        SidebarTypeFilter.scanLimit = PageTypeIndex.scanLimit
        t.fenetre.sidebar.diskChanged()
        await attendreParcours(t)
        #expect(!t.fenetre.sidebar.typeFilter.menu().items.contains { $0.title == "Space too large to filter" })
        #expect(t.lignes == [racine, "A", "Libre", "Mixte"])
    }
}
