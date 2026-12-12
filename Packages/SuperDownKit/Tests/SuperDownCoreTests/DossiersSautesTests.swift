import Foundation
import Testing
@testable import SuperDownCore

/// Q192 (2026-12-08) : les parcours d'un Space sautent les dossiers de dépendances et de compilation (`node_modules`,
/// `build`, `.build`, `*.noindex`, `vendor`, `target`, `dist`, `DerivedData`, `Pods`), par une seule règle
/// (`SpaceWalk`). Dans `~/Documents/Code` (1,49 million d'éléments), ils font 95 % des éléments et 91 % des pages, et
/// une recherche sans résultat y passait 31 s. La barre latérale, elle, les montre toujours.
@Suite struct DossiersSautesTests {
    static let sautes = ["node_modules", "build", ".build", "Cache.noindex", "vendor", "target", "dist", "DerivedData", "Pods"]

    /// Un Space avec une page « Note » à la racine, une dans un dossier ordinaire, et une page « Dep » (avec un type,
    /// un lien vers Note, une image) dans chaque dossier sauté, en profondeur.
    func space() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-sautes-\(UUID().uuidString)", isDirectory: true)
        func write(_ path: String, _ text: String) throws {
            let u = d.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: u)
        }
        try write("Note.md", "---\ntype: projet\n---\nle mot\n")
        try write("Dossier/Autre.md", "le mot [[Note]]\n")
        try write("Dossier/building/Garde.md", "le mot\n")
        for s in Self.sautes {
            try write("Dossier/\(s)/paquet/Dep \(s).md", "---\ntype: dependance\n---\nle mot [[Note]]\n")
            try write("Dossier/\(s)/paquet/logo-\(s).png", "")
        }
        return d
    }

    func noms(_ urls: [URL]) -> [String] { urls.map { $0.deletingPathExtension().lastPathComponent }.sorted() }

    @Test func laRegle() {
        for s in Self.sautes { #expect(SpaceWalk.skips(folderNamed: s), "\(s)") }
        for s in ["Notes", "building", "builds", "Build", "nodes", "dist2", "noindex", "Projets"] {
            #expect(!SpaceWalk.skips(folderNamed: s), "\(s)")
        }
    }

    @Test func lesListesDePages() throws {
        let d = try space()
        defer { try? FileManager.default.removeItem(at: d) }
        #expect(noms(Library.allPages(under: d)) == ["Autre", "Garde", "Note"])
        #expect(noms(Library.allPages(under: [d], limit: 1000, shouldStop: { false }) ?? []) == ["Autre", "Garde", "Note"])
        #expect(noms(SpaceSearch.pages(in: [d])) == ["Autre", "Garde", "Note"])
    }

    @Test func laRechercheDeLaBarreLaterale() throws {
        let d = try space()
        defer { try? FileManager.default.removeItem(at: d) }
        var trouve: [URL] = []
        SpaceSearch.search("mot", under: [d], shouldStop: { false }) { url, _ in trouve.append(url) }
        #expect(noms(trouve) == ["Autre", "Garde", "Note"])
        // Le nom d'une page dans un dossier sauté ne la fait pas trouver non plus.
        trouve = []
        SpaceSearch.search("Dep", under: [d], shouldStop: { false }) { url, _ in trouve.append(url) }
        #expect(trouve.isEmpty)
    }

    @Test func liensChoixDePageEtLiensEntrants() throws {
        let d = try space()
        defer { try? FileManager.default.removeItem(at: d) }
        #expect(WikiLinks.find("Dep node_modules", page: nil, roots: [d]) == nil)
        #expect(WikiLinks.find("Autre", page: nil, roots: [d]) != nil)
        #expect((PagePicker.list(roots: [d], page: nil, shouldStop: { false }) ?? []).map(\.name).sorted() == ["Autre", "Garde", "Note"])
        let entrants = Backlinks.find(to: d.appendingPathComponent("Note.md"), roots: [d]) ?? []
        #expect(entrants.map { $0.page.lastPathComponent } == ["Autre.md"])
    }

    /// L'hypothèse du propriétaire : la borne de parcours (`scanLimit`) atteinte dans les dépendances avant les pages.
    /// Sautées, elles ne comptent plus dans la borne.
    @Test func lesDossiersSautesNeComptentPasDansLaBorne() throws {
        let d = try space()
        defer { try? FileManager.default.removeItem(at: d) }
        let deps = d.appendingPathComponent("A/node_modules/gros")
        try FileManager.default.createDirectory(at: deps, withIntermediateDirectories: true)
        for i in 0..<300 { FileManager.default.createFile(atPath: deps.appendingPathComponent("\(i).js").path, contents: nil) }
        #expect(noms(Library.allPages(under: [d], limit: 100, shouldStop: { false }) ?? []) == ["Autre", "Garde", "Note"])
    }

    @Test func leFiltreParType() throws {
        let d = try space()
        defer { try? FileManager.default.removeItem(at: d) }
        let tous = PageTypeIndex.scan([d], filter: LibraryFilter(), type: nil)
        #expect(tous.types == ["projet"])
        // Un type choisi ne cache pas un dossier sauté : il reste affiché, comme un dossier vide.
        let projet = PageTypeIndex.scan([d], filter: LibraryFilter(showOtherFiles: true), type: "projet")
        for s in Self.sautes {
            #expect(!projet.hidden.contains(d.appendingPathComponent("Dossier/\(s)").standardizedFileURL.path), "\(s)")
        }
    }

    @Test func unChangementDansUnDossierSauteNeRelanceRien() throws {
        let d = try space()
        defer { try? FileManager.default.removeItem(at: d) }
        let root = d.standardizedFileURL.path
        for s in ["node_modules", "DerivedData", "Cache.noindex"] {
            let page = DiskChange(path: root + "/Dossier/\(s)/paquet/Dep \(s).md", isDirectory: false, addedOrRemoved: true)
            let dossier = DiskChange(path: root + "/Dossier/\(s)", isDirectory: true, addedOrRemoved: true, renamed: true)
            for choisi in [false, true] {
                #expect(PageTypeIndex.rescan(after: [page], roots: [d], filter: LibraryFilter(), typeChosen: choisi) == .none, "\(s)")
                #expect(PageTypeIndex.rescan(after: [dossier], roots: [d], filter: LibraryFilter(), typeChosen: choisi) == .none, "\(s)")
            }
        }
        // Ailleurs, rien ne change.
        let note = DiskChange(path: root + "/Dossier/Autre.md", isDirectory: false, addedOrRemoved: true)
        #expect(PageTypeIndex.rescan(after: [note], roots: [d], filter: LibraryFilter(), typeChosen: true) == .full)
    }

    @Test func lesImagesDuSpace() throws {
        let d = try space()
        defer { try? FileManager.default.removeItem(at: d) }
        #expect(ImageResolver.findWiki("logo-node_modules.png", page: nil, roots: [d]) == nil)
        try Data().write(to: d.appendingPathComponent("Dossier/building/logo.png"))
        #expect(ImageResolver.findWiki("logo.png", page: nil, roots: [d]) != nil)
        // Seuls les dossiers sont sautés : un fichier nommé « dist » se trouve.
        try Data().write(to: d.appendingPathComponent("Dossier/building/dist"))
        #expect(ImageResolver.findWiki("dist", page: nil, roots: [d]) != nil)
    }

    /// La barre latérale montre toujours ces dossiers : on ne cache rien à l'affichage.
    @Test func laBarreLateraleLesMontreToujours() throws {
        let d = try space()
        defer { try? FileManager.default.removeItem(at: d) }
        let lignes = Library.children(of: d.appendingPathComponent("Dossier")).map(\.title)
        for s in Self.sautes where !s.hasPrefix(".") { #expect(lignes.contains(s), "\(s)") }
    }
}
