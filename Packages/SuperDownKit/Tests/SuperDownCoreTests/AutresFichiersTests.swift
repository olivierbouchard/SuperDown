import Foundation
import Testing
@testable import SuperDownCore

/// Les autres fichiers (pas des `.md`) et les fichiers cachés dans la bibliothèque : ce que la barre latérale montre.
@Suite struct AutresFichiersTests {
    static let autres = LibraryFilter(showOtherFiles: true)
    static let caches = LibraryFilter(showHiddenFiles: true)
    static let tout = LibraryFilter(showOtherFiles: true, showHiddenFiles: true)

    func titres(_ d: DossierTemp, _ f: LibraryFilter, _ sous: String = "") -> [String] {
        Library.children(of: d.url.appendingPathComponent(sous), filter: f).map(\.title)
    }

    @Test func parDefautSeulementLesPages() throws {
        let d = try DossierTemp(["Projet.md", "photo.png", "Notes/", ".env", ".secret.md", ".cache/"])
        #expect(titres(d, LibraryFilter()) == ["Notes", "Projet"])
        #expect(Library.children(of: d.url).map(\.title) == ["Notes", "Projet"])
    }

    @Test func autresFichiersAvecLeurExtension() throws {
        let d = try DossierTemp(["Projet.md", "photo.png", "Notes/", "a 10.pdf", "a 2.md", ".env", ".secret.md"])
        let nodes = Library.children(of: d.url, filter: Self.autres)
        #expect(nodes.map(\.title) == ["a 2", "a 10.pdf", "Notes", "photo.png", "Projet"])
        let photo = try #require(nodes.first { $0.title == "photo.png" })
        #expect(photo.kind == .file && photo.file == nil && photo.url == d.url.appendingPathComponent("photo.png"))
        #expect(!photo.hasChildren && !photo.isHidden)
        #expect(nodes.first { $0.title == "Projet" }?.kind == .page)
    }

    @Test func unFichierDeXSeRangeSousLaPageX() throws {
        let d = try DossierTemp(["X.md", "X/plan.pdf", "X/Sous.md", "Y.md", "Y/schema.png", "Z.md", "Z/.DS_Store"])
        #expect(titres(d, Self.autres, "X") == ["plan.pdf", "Sous"])
        let nodes = Library.children(of: d.url, filter: Self.autres)
        // Y n'a que des autres fichiers : dépliable seulement quand ils sont montrés.
        #expect(nodes.first { $0.title == "Y" }?.hasChildren == true)
        #expect(Library.children(of: d.url).first { $0.title == "Y" }?.hasChildren == false)
        // Z n'a que .DS_Store, caché : rien à déplier sans « cachés ».
        #expect(nodes.first { $0.title == "Z" }?.hasChildren == false)
        let tout = Library.children(of: d.url, filter: Self.tout)
        #expect(tout.first { $0.title == "Z" }?.hasChildren == true)
        #expect(titres(d, Self.tout, "Z") == [".DS_Store"])
    }

    @Test func fichiersCachesSeulement() throws {
        let d = try DossierTemp(["Projet.md", "photo.png", ".env", ".secret.md", ".cache/", ".cache/x.md"])
        let nodes = Library.children(of: d.url, filter: Self.caches)
        // Les pages et dossiers cachés paraissent ; un fichier caché qui n'est pas une page demande aussi l'autre option.
        #expect(nodes.map(\.title) == [".cache", ".secret", "Projet"])
        #expect(nodes.filter(\.isHidden).map(\.title) == [".cache", ".secret"])
        #expect(nodes.first { $0.title == "Projet" }?.isHidden == false)
        #expect(nodes.first { $0.title == ".cache" }?.kind == .group)
        #expect(nodes.first { $0.title == ".secret" }?.kind == .page)
    }

    @Test func lesDeuxOptions() throws {
        let d = try DossierTemp(["Projet.md", "photo.png", ".env", ".secret.md", ".cache/"])
        let nodes = Library.children(of: d.url, filter: Self.tout)
        #expect(nodes.map(\.title) == [".cache", ".env", ".secret", "photo.png", "Projet"])
        #expect(nodes.first { $0.title == ".env" }?.kind == .file)
        #expect(nodes.first { $0.title == ".env" }?.isHidden == true)
        #expect(nodes.first { $0.title == "photo.png" }?.isHidden == false)
    }

    @Test func attributCacheDuFinder() throws {
        let d = try DossierTemp(["Visible.md", "Cachee.md", "cache.png"])
        for n in ["Cachee.md", "cache.png"] {
            var u = d.url.appendingPathComponent(n)
            var v = URLResourceValues()
            v.isHidden = true
            try u.setResourceValues(v)
        }
        #expect(titres(d, Self.autres) == ["Visible"])
        #expect(titres(d, Self.caches) == ["Cachee", "Visible"])
        let tout = Library.children(of: d.url, filter: Self.tout)
        #expect(tout.map(\.title) == ["cache.png", "Cachee", "Visible"])
        #expect(tout.filter(\.isHidden).map(\.title) == ["cache.png", "Cachee"])
    }

    @Test func unPaquetEstUnAutreFichier() throws {
        let d = try DossierTemp(["Notes.md", "Outil.app/Contents/Info.plist", "Dossier/a.md"])
        #expect(titres(d, LibraryFilter()) == ["Dossier", "Notes"])
        let nodes = Library.children(of: d.url, filter: Self.autres)
        #expect(nodes.map(\.title) == ["Dossier", "Notes", "Outil.app"])
        #expect(nodes.first { $0.title == "Outil.app" }?.kind == .file)
    }

    @Test func pageEtFichierDeMemeNom() throws {
        let d = try DossierTemp(["X.md", "X.pdf", "X"])
        let nodes = Library.children(of: d.url, filter: Self.autres)
        // Page X, puis le fichier « X » (sans extension), puis « X.pdf » : un ordre toujours le même.
        #expect(nodes.map(\.title) == ["X", "X", "X.pdf"])
        #expect(nodes.map(\.kind) == [.page, .file, .file])
    }

    @Test func nodePourUnFichier() throws {
        let d = try DossierTemp(["photo.png", "Page.md"])
        let u = d.url.appendingPathComponent("photo.png")
        #expect(Library.node(for: u) == nil)
        let n = try #require(Library.node(for: u, filter: Self.autres))
        #expect(n.kind == .file && n.title == "photo.png" && n.url == u)
    }
}

@Suite struct AutresFichiersOperationsTests {
    static let autres = LibraryFilter(showOtherFiles: true)

    func noeud(_ d: DossierTemp, _ chemin: String) throws -> LibraryNode {
        try #require(Library.node(for: d.url.appendingPathComponent(chemin), filter: AutresFichiersTests.autres))
    }

    @Test func renommerUnFichierGardeLeNomComplet() throws {
        let d = try DossierTemp(["photo.png", "autre.png", "Page.md"])
        let n = try noeud(d, "photo.png")
        let r = try LibraryOperations.rename(n, to: "vacances.png")
        #expect(r.kind == .file && r.title == "vacances.png")
        #expect(d.existe("vacances.png") && !d.existe("photo.png"))
        #expect(throws: LibraryError.nameTaken) { try LibraryOperations.rename(r, to: "autre.png") }
        #expect(throws: LibraryError.invalidName) { try LibraryOperations.rename(r, to: "a/b.png") }
        // Un fichier caché garde son point.
        let h = try LibraryOperations.rename(r, to: ".vacances.png")
        #expect(h.title == ".vacances.png" && d.existe(".vacances.png"))
    }

    @Test func renommerSeulementLaCasse() throws {
        let d = try DossierTemp(["photo.png"])
        let r = try LibraryOperations.rename(try noeud(d, "photo.png"), to: "Photo.png")
        #expect(r.title == "Photo.png")
        #expect(try FileManager.default.contentsOfDirectory(atPath: d.url.path) == ["Photo.png"])
    }

    @Test func deplacerUnFichierEtSonNomPris() throws {
        let d = try DossierTemp(["X.md", "X/plan.pdf", "Autre/", "Autre/plan.pdf"])
        let n = try noeud(d, "X/plan.pdf")
        let m = try LibraryOperations.move(n, into: d.url.appendingPathComponent("Autre"))
        #expect(m.title == "plan 2.pdf")
        #expect(d.existe("Autre/plan.pdf") && d.existe("Autre/plan 2.pdf") && !d.existe("X/plan.pdf"))
        // X/ n'a plus rien : le dossier de sous-pages part à la Corbeille.
        #expect(!d.existe("X"))
        // Même dossier : rien ne bouge.
        let same = try LibraryOperations.move(try noeud(d, "Autre/plan.pdf"), into: d.url.appendingPathComponent("Autre"))
        #expect(same.title == "plan.pdf" && d.existe("Autre/plan.pdf"))
    }

    @Test func dupliquerUnFichier() throws {
        let d = try DossierTemp(["photo.png"])
        let c = try LibraryOperations.duplicate(try noeud(d, "photo.png"))
        #expect(c.kind == .file && c.title == "photo copy.png")
        let c2 = try LibraryOperations.duplicate(try noeud(d, "photo.png"))
        #expect(c2.title == "photo copy 2.png")
        #expect(d.existe("photo.png") && d.existe("photo copy.png") && d.existe("photo copy 2.png"))
    }

    @Test func fichierALaCorbeille() throws {
        let d = try DossierTemp(["X.md", "X/plan.pdf", "photo.png"])
        try LibraryOperations.trash(try noeud(d, "photo.png"))
        #expect(!d.existe("photo.png") && d.existe("X.md"))
        try LibraryOperations.trash(try noeud(d, "X/plan.pdf"), keeping: [d.url])
        #expect(!d.existe("X/plan.pdf") && !d.existe("X") && d.existe("X.md"))
    }
}
