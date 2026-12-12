import Foundation
import Testing
@testable import SuperDownCore

/// Q205 (2026-12-08) : un dossier au nom sauté (Q192) qui a une page du même nom à côté (`build.md` et `build/`) est le
/// dossier des sous-pages de cette page : il n'est pas sauté, ses sous-pages se trouvent partout.
@Suite struct SousPagesDossierSauteTests {
    func space() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-souspages-\(UUID().uuidString)", isDirectory: true)
        func write(_ path: String, _ text: String) throws {
            let u = d.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: u)
        }
        try write("Projets/build.md", "le mot\n")
        try write("Projets/build/Etape.md", "---\ntype: etape\n---\nle mot\n")
        try write("Projets/build/schema.png", "")
        try write("Projets/dist.markdown", "le mot\n")
        try write("Projets/dist/Sous.md", "le mot\n")
        // Sans page du même nom : toujours sauté.
        try write("Code/build/Dep.md", "---\ntype: dependance\n---\nle mot\n")
        try write("Code/build/logo.png", "")
        return d
    }

    func noms(_ urls: [URL]) -> [String] { urls.map { $0.deletingPathExtension().lastPathComponent }.sorted() }
    let attendus = ["Etape", "Sous", "build", "dist"]

    @Test func laRegle() throws {
        let d = try space()
        defer { try? FileManager.default.removeItem(at: d) }
        #expect(!SpaceWalk.skips(folderAt: d.appendingPathComponent("Projets/build")))
        #expect(!SpaceWalk.skips(folderAt: d.appendingPathComponent("Projets/dist")))
        #expect(SpaceWalk.skips(folderAt: d.appendingPathComponent("Code/build")))
        #expect(!SpaceWalk.skips(folderAt: d.appendingPathComponent("Projets")))
    }

    @Test func lesListesEtLaRecherche() throws {
        let d = try space()
        defer { try? FileManager.default.removeItem(at: d) }
        #expect(noms(Library.allPages(under: d)) == attendus)
        #expect(noms(Library.allPages(under: [d], limit: 1000, shouldStop: { false }) ?? []) == attendus)
        #expect(noms(SpaceSearch.pages(in: [d])) == attendus)
        var trouve: [URL] = []
        SpaceSearch.search("mot", under: [d], shouldStop: { false }) { url, _ in trouve.append(url) }
        #expect(noms(trouve) == attendus)
        #expect(WikiLinks.find("Etape", page: nil, roots: [d]) != nil)
        #expect(WikiLinks.find("Dep", page: nil, roots: [d]) == nil)
    }

    @Test func leFiltreParTypeEtLesImages() throws {
        let d = try space()
        defer { try? FileManager.default.removeItem(at: d) }
        #expect(PageTypeIndex.scan([d], filter: LibraryFilter(), type: nil).types == ["etape"])
        #expect(ImageResolver.findWiki("schema.png", page: nil, roots: [d]) != nil)
        #expect(ImageResolver.findWiki("logo.png", page: nil, roots: [d]) == nil)
    }

    @Test func unChangementDansLesSousPagesCompte() throws {
        let d = try space()
        defer { try? FileManager.default.removeItem(at: d) }
        let root = d.standardizedFileURL.path
        let sous = DiskChange(path: root + "/Projets/build/Etape.md", isDirectory: false, addedOrRemoved: true)
        #expect(PageTypeIndex.rescan(after: [sous], roots: [d], filter: LibraryFilter(), typeChosen: true) == .full)
        let dep = DiskChange(path: root + "/Code/build/Dep.md", isDirectory: false, addedOrRemoved: true)
        #expect(PageTypeIndex.rescan(after: [dep], roots: [d], filter: LibraryFilter(), typeChosen: true) == .none)
    }
}
