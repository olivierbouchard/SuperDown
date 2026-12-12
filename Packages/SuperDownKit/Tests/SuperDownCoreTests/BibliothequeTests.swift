import Foundation
import Testing
@testable import SuperDownCore

/// Un dossier temporaire rempli de chemins (`a.md`, `b/`, `b/c.md`…), effacé à la fin.
final class DossierTemp {
    let url: URL
    init(_ chemins: [String]) throws {
        // Jamais la vraie Corbeille pendant les tests.
        LibraryOperations.trashAction = { try FileManager.default.removeItem(at: $0) }
        url = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-\(UUID().uuidString)", isDirectory: true)
        for c in chemins {
            let u = url.appendingPathComponent(c)
            if c.hasSuffix("/") {
                try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            } else {
                try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("# \(c)".utf8).write(to: u)
            }
        }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
    func existe(_ c: String) -> Bool { FileManager.default.fileExists(atPath: url.appendingPathComponent(c).path) }
    func titres(_ sous: String = "") -> [String] { Library.children(of: url.appendingPathComponent(sous)).map(\.title) }
}

@Suite struct BibliothequeTests {
    @Test func pagesEtSousPagesFusionnees() throws {
        let d = try DossierTemp(["Projet.md", "Projet/Tâche.md", "Notes/", "Notes/Idée.md", "image.png", ".superdown/space.json", "Zèbre.md", "a 10.md", "a 2.md"])
        let nodes = Library.children(of: d.url)
        #expect(nodes.map(\.title) == ["a 2", "a 10", "Notes", "Projet", "Zèbre"])
        let projet = try #require(nodes.first { $0.title == "Projet" })
        #expect(projet.kind == .page && projet.hasChildren)
        #expect(nodes.first { $0.title == "Notes" }?.kind == .group)
        #expect(nodes.first { $0.title == "Zèbre" }?.hasChildren == false)
        #expect(Library.children(of: projet.folder).map(\.title) == ["Tâche"])
    }

    @Test func nomsDePages() throws {
        #expect(PageNames.validated("  Mon titre ") == "Mon titre")
        #expect(PageNames.validated("") == nil && PageNames.validated("a/b") == nil && PageNames.validated(".cache") == nil)
        let d = try DossierTemp(["Untitled.md", "Untitled 2/"])
        #expect(PageNames.available("Untitled", in: d.url) == "Untitled 3")
        #expect(PageNames.available("Autre", in: d.url) == "Autre")
    }

    @Test func creerUnePageEtUneSousPage() throws {
        let d = try DossierTemp([])
        let a = try LibraryOperations.createPage(in: d.url)
        #expect(a.lastPathComponent == "Untitled.md")
        let b = try LibraryOperations.createPage(in: d.url)
        #expect(b.lastPathComponent == "Untitled 2.md")
        let page = try #require(Library.children(of: d.url).first)
        try LibraryOperations.createSubpage(of: page)
        #expect(d.existe("Untitled/Untitled.md"))
        #expect(Library.children(of: d.url).first?.hasChildren == true)
    }

    @Test func renommerEmporteLesSousPages() throws {
        let d = try DossierTemp(["Projet.md", "Projet/Tâche.md", "Autre.md"])
        let projet = try #require(Library.children(of: d.url).first { $0.title == "Projet" })
        let r = try LibraryOperations.rename(projet, to: "Chantier")
        #expect(r.title == "Chantier" && d.existe("Chantier.md") && d.existe("Chantier/Tâche.md") && !d.existe("Projet.md"))
        #expect(throws: LibraryError.nameTaken) { try LibraryOperations.rename(r, to: "Autre") }
        #expect(throws: LibraryError.invalidName) { try LibraryOperations.rename(r, to: "a/b") }
        let casse = try LibraryOperations.rename(r, to: "chantier")
        #expect(casse.title == "chantier" && d.titres().contains("chantier"))
    }

    @Test func deplacerEtRefusVersSoiMeme() throws {
        let d = try DossierTemp(["Projet.md", "Projet/Tâche.md", "Archives/", "Archives/Projet.md"])
        let projet = try #require(Library.children(of: d.url).first { $0.title == "Projet" })
        #expect(throws: LibraryError.intoItself) { try LibraryOperations.move(projet, into: projet.folder) }
        let m = try LibraryOperations.move(projet, into: d.url.appendingPathComponent("Archives"))
        #expect(m.title == "Projet 2" && d.existe("Archives/Projet 2.md") && d.existe("Archives/Projet 2/Tâche.md"))
        #expect(!d.existe("Projet.md") && !d.existe("Projet"))
    }

    @Test func dupliquerEtCorbeille() throws {
        let d = try DossierTemp(["Projet.md", "Projet/Tâche.md"])
        let projet = try #require(Library.children(of: d.url).first)
        let c = try LibraryOperations.duplicate(projet)
        #expect(c.title == "Projet copy" && d.existe("Projet copy.md") && d.existe("Projet copy/Tâche.md"))
        try LibraryOperations.trash(c)
        #expect(!d.existe("Projet copy.md") && !d.existe("Projet copy"))
        #expect(d.existe("Projet.md"))
    }

    @Test func reglagesDuSpace() throws {
        let d = try DossierTemp(["Notes/a.md"])
        #expect(SpaceConfig.load(root: d.url).name == d.url.lastPathComponent)
        var c = SpaceConfig(name: "Perso", favorites: ["Notes/a.md"])
        try c.save(root: d.url)
        #expect(SpaceConfig.load(root: d.url) == c)
        c.favorites = []
        #expect(SpaceConfig.relativePath(of: d.url.appendingPathComponent("Notes/a.md"), root: d.url) == "Notes/a.md")
        #expect(SpaceConfig.relativePath(of: URL(fileURLWithPath: "/tmp/x.md"), root: d.url) == nil)
        #expect(Library.children(of: d.url).map(\.title) == ["Notes"]) // .superdown reste caché
    }

    /// Assistant, étape 2 : un nouveau dossier « SuperDown » avec une page de départ, sans jamais rien réécrire.
    @Test func dossierDeDepart() throws {
        let d = try DossierTemp([])
        let (dossier, page) = try LibraryOperations.createStarterFolder(in: d.url, named: "SuperDown",
                                                                          pageTitle: "Getting Started", text: "Bienvenue")
        #expect(dossier.lastPathComponent == "SuperDown")
        #expect(page == dossier.appendingPathComponent("Getting Started.md"))
        #expect(try String(contentsOf: page, encoding: .utf8) == "Bienvenue")
        // Déjà là (assistant rouvert) : le même dossier, la page gardée telle quelle.
        try Data("modifiée".utf8).write(to: page)
        let (encore, meme) = try LibraryOperations.createStarterFolder(in: d.url, named: "SuperDown",
                                                                         pageTitle: "Getting Started", text: "Bienvenue")
        #expect(encore == dossier && meme == page)
        #expect(try String(contentsOf: page, encoding: .utf8) == "modifiée")
        #expect(d.titres("SuperDown") == ["Getting Started"])
    }

    @Test func depliableSeulementAvecUnEnfantVisible() throws {
        let d = try DossierTemp([
            "Projet.md", "Projet/.DS_Store", "Projet/Tâche.md",
            "AvecImage.md", "AvecImage/Tâche.md", "AvecImage/image.png",
            "AvecCache.md", "AvecCache/Tâche.md", "AvecCache/.gitkeep",
            "Illustree.md", "Illustree/.DS_Store", "Illustree/image.png",
            "ADeplacer.md", "ADeplacer/.DS_Store", "ADeplacer/Sous.md",
            "Notes/Idée.md",
            "Témoin.md", "Témoin/Sous-page.md",
        ])
        func noeud(_ titre: String) throws -> LibraryNode {
            try #require(Library.children(of: d.url).first { $0.title == titre })
        }
        #expect(try noeud("Projet").hasChildren)
        #expect(try noeud("AvecImage").hasChildren)
        #expect(try noeud("AvecCache").hasChildren)
        #expect(try !noeud("Illustree").hasChildren)
        #expect(Library.node(for: d.url.appendingPathComponent("Illustree.md"))?.hasChildren == false)
        #expect(Library.node(for: d.url.appendingPathComponent("Illustree"))?.hasChildren == false)
        #expect(try noeud("ADeplacer").hasChildren)
        #expect(try noeud("Notes").hasChildren)
        #expect(try noeud("Témoin").hasChildren)

        // Suppression de la dernière sous-page (ne reste que .DS_Store) : le dossier Projet/ part à la Corbeille.
        let tache = try #require(Library.children(of: noeud("Projet").folder).first)
        try LibraryOperations.trash(tache)
        #expect(!d.existe("Projet"))
        #expect(try !noeud("Projet").hasChildren)
        #expect(Library.node(for: d.url.appendingPathComponent("Projet.md"))?.hasChildren == false)

        // Dossier contenant image.png ou un fichier caché autre que .DS_Store : gardé, mais plus dépliable.
        let tacheImage = try #require(Library.children(of: noeud("AvecImage").folder).first)
        try LibraryOperations.trash(tacheImage)
        #expect(d.existe("AvecImage") && d.existe("AvecImage/image.png"))
        #expect(try !noeud("AvecImage").hasChildren)
        #expect(Library.node(for: d.url.appendingPathComponent("AvecImage.md"))?.hasChildren == false)
        #expect(Library.node(for: d.url.appendingPathComponent("AvecImage"))?.hasChildren == false)

        let tacheCache = try #require(Library.children(of: noeud("AvecCache").folder).first)
        try LibraryOperations.trash(tacheCache)
        #expect(d.existe("AvecCache") && d.existe("AvecCache/.gitkeep"))
        #expect(try !noeud("AvecCache").hasChildren)

        // Groupe devenu vide : le dossier Notes/ est gardé, mais plus dépliable.
        let idee = try #require(Library.children(of: noeud("Notes").folder).first)
        try LibraryOperations.trash(idee)
        #expect(d.existe("Notes"))
        let notes = try noeud("Notes")
        #expect(notes.kind == .group && !notes.hasChildren)
        #expect(Library.node(for: d.url.appendingPathComponent("Notes"))?.hasChildren == false)

        // Déplacement de la dernière sous-page : le dossier source ADeplacer/ part à la Corbeille.
        let sous = try #require(Library.children(of: noeud("ADeplacer").folder).first)
        try LibraryOperations.move(sous, into: d.url.appendingPathComponent("Notes"))
        #expect(!d.existe("ADeplacer"))
        #expect(d.existe("Notes/Sous.md"))
        #expect(try !noeud("ADeplacer").hasChildren)
        #expect(try noeud("Notes").hasChildren)

        #expect(try noeud("Témoin").hasChildren)
    }

    @Test func racineProtegeeMemeAvecFichierHomonymeACote() throws {
        let d = try DossierTemp([
            "R.md", "R/A.md",
            "R2.md", "R2/B.md",
            "Ailleurs/",
        ])
        let r = d.url.appendingPathComponent("R", isDirectory: true)
        let a = try #require(Library.children(of: r).first)
        try LibraryOperations.trash(a, keeping: [r])
        #expect(d.existe("R"))

        let r2 = d.url.appendingPathComponent("R2", isDirectory: true)
        let b = try #require(Library.children(of: r2).first)
        try LibraryOperations.move(b, into: d.url.appendingPathComponent("Ailleurs"), keeping: [r2])
        #expect(d.existe("R2"))
        #expect(d.existe("Ailleurs/B.md"))
    }
}
