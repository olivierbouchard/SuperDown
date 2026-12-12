import Foundation
import Testing
@testable import SuperDownCore

@Suite struct FichiersTexteEtCodeCoreTests {
    @Test func fichiersTexteEtCodeToujoursVisibles() throws {
        let d = try DossierTemp(["Projet.md", "app.py", "notes.txt", "main.swift", "index.html", "photo.png", "doc.pdf"])
        // Même avec showOtherFiles éteint : les pages, .txt et fichiers de code sont visibles
        let sansAutres = LibraryFilter(showOtherFiles: false)
        let titresSansAutres = Library.children(of: d.url, filter: sansAutres).map(\.title)
        #expect(titresSansAutres.contains("app.py"))
        #expect(titresSansAutres.contains("notes.txt"))
        #expect(titresSansAutres.contains("main.swift"))
        #expect(titresSansAutres.contains("index.html"))
        #expect(titresSansAutres.contains("Projet")) // .md sans extension
        #expect(!titresSansAutres.contains("photo.png"))
        #expect(!titresSansAutres.contains("doc.pdf"))

        // Avec showOtherFiles activé : tout est visible
        let avecAutres = LibraryFilter(showOtherFiles: true)
        let titresAvecAutres = Library.children(of: d.url, filter: avecAutres).map(\.title)
        #expect(titresAvecAutres.contains("photo.png"))
        #expect(titresAvecAutres.contains("doc.pdf"))
    }

    @Test func notesMdEtNotesTxtCoteACoteSontDeuxLignesDistinctes() throws {
        let d = try DossierTemp(["notes.md", "notes.txt"])
        let nodes = Library.children(of: d.url, filter: LibraryFilter())
        #expect(nodes.count == 2)
        let pageMd = try #require(nodes.first { $0.title == "notes" })
        #expect(pageMd.kind == .page)
        #expect(pageMd.file?.lastPathComponent == "notes.md")

        let fichierTxt = try #require(nodes.first { $0.title == "notes.txt" })
        #expect(fichierTxt.kind == .file)
        #expect(fichierTxt.url.lastPathComponent == "notes.txt")
    }

    @Test func dossierACoteDeFichierCodeResteUnDossierOrdinaire() throws {
        let d = try DossierTemp(["app.py", "app/sub.py"])
        let nodes = Library.children(of: d.url, filter: LibraryFilter())
        let appPy = try #require(nodes.first { $0.title == "app.py" })
        #expect(appPy.kind == .file)
        #expect(!appPy.hasChildren)

        let appGroup = try #require(nodes.first { $0.title == "app" })
        #expect(appGroup.kind == .group)
        #expect(appGroup.hasChildren)
    }

    @Test func visionneusesExcluentTexteEtCodeSupportesMaisGardentLesAutres() {
        // Les fichiers supportés ont un DocumentKind (ouverts dans l'éditeur)
        #expect(DocumentKind(url: URL(fileURLWithPath: "/tmp/app.py")) != nil)
        #expect(DocumentKind(url: URL(fileURLWithPath: "/tmp/notes.txt")) != nil)
        #expect(DocumentKind(url: URL(fileURLWithPath: "/tmp/test.swift")) != nil)
        #expect(DocumentKind(url: URL(fileURLWithPath: "/tmp/script.sh")) != nil)

        // Les autres fichiers texte hors liste n'ont pas de DocumentKind et gardent leur ViewerFamily
        #expect(DocumentKind(url: URL(fileURLWithPath: "/tmp/log.log")) == nil)
        #expect(ViewerFamily.family(of: URL(fileURLWithPath: "/tmp/log.log")) == .text)
        #expect(ViewerFamily.family(of: URL(fileURLWithPath: "/tmp/doc.rtf")) == .office)
        #expect(ViewerFamily.family(of: URL(fileURLWithPath: "/tmp/photo.png")) == .images)
    }

    @Test func renommageGardeAncienneExtensionSiNouvelleSansExtension() throws {
        let d = try DossierTemp(["app.py"])
        let node = try #require(Library.children(of: d.url, filter: LibraryFilter()).first { $0.title == "app.py" })
        
        // Renommer sans extension : garde .py
        let renome = try LibraryOperations.rename(node, to: "script")
        #expect(renome.title == "script.py")
        #expect(FileManager.default.fileExists(atPath: d.url.appendingPathComponent("script.py").path))
        #expect(!FileManager.default.fileExists(atPath: d.url.appendingPathComponent("app.py").path))

        // Renommer avec extension : prend la nouvelle extension
        let renome2 = try LibraryOperations.rename(renome, to: "autre.txt")
        #expect(renome2.title == "autre.txt")
        #expect(FileManager.default.fileExists(atPath: d.url.appendingPathComponent("autre.txt").path))
    }
}
