import AppKit
import PDFKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// File › Print… et Export as PDF… dans une fenêtre de Space (Q109) : le PDF est écrit, le `.md` jamais.
@MainActor @Suite(.serialized) struct ImpressionSpaceTests {
    @Test func exporterEnPDFNeTouchePasAuFichier() throws {
        // Fin de ligne Windows et pas de fin de ligne finale : rien ne doit être « normalisé ».
        let t = try SpaceTemp(["Page.md": "# Titre\r\n\r\nDu **gras** et une liste :\r\n\r\n- un\r\n- deux"])
        let f = t.url.appendingPathComponent("Page.md")
        let octets = try Data(contentsOf: f)
        let date = try f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        t.fenetre.open(f)
        let s = try #require(t.fenetre.session)
        let pdf = t.url.appendingPathComponent("Page.pdf")
        #expect(t.fenetre.exportPDF(to: pdf, showsProgress: false))
        let doc = try #require(PDFDocument(url: pdf))
        #expect(doc.pageCount == 1)
        let texte = try #require(doc.string)
        #expect(texte.contains("Titre") && texte.contains("gras") && texte.contains("deux"))
        #expect(!texte.contains("**") && !texte.contains("# ") && !texte.contains("- un"))
        // Le temps d'un enregistrement automatique (1 s après une modification) : rien n'est réécrit.
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        #expect(!s.isEdited)
        #expect(try Data(contentsOf: f) == octets)
        #expect(try f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == date)
        s.close()
    }

    @Test func menusActifsSeulementAvecUnePage() throws {
        let t = try SpaceTemp(["Page.md": "Texte", "Doc.pdf": "%PDF-1.4"])
        let imprimer = NSMenuItem(title: "Print…", action: #selector(SpaceWindowController.printDocument(_:)), keyEquivalent: "p")
        let exporter = NSMenuItem(title: "Export as PDF…", action: #selector(SpaceWindowController.saveDocumentToPDF(_:)), keyEquivalent: "")
        let miseEnPage = NSMenuItem(title: "Page Setup…", action: #selector(SpaceWindowController.runPageLayout(_:)), keyEquivalent: "")
        t.fenetre.open(t.url.appendingPathComponent("Page.md"))
        #expect(t.fenetre.session != nil)
        #expect(t.fenetre.validateMenuItem(imprimer))
        #expect(t.fenetre.validateMenuItem(exporter))
        #expect(t.fenetre.validateMenuItem(miseEnPage))
        // Un autre fichier montré par sa visionneuse (pas de page) : rien à imprimer.
        t.fenetre.showFile(t.url.appendingPathComponent("Doc.pdf"))
        #expect(t.fenetre.session == nil)
        #expect(!t.fenetre.validateMenuItem(imprimer))
        #expect(!t.fenetre.validateMenuItem(exporter))
    }
}
