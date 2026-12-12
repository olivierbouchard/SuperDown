import AppKit
import PDFKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// La mise en page retenue (Q142) dans une fenêtre de Space : relue au lancement, elle sert à l'export ; le `.md` n'est
/// ni modifié ni réécrit.
@MainActor @Suite(.serialized) struct MiseEnPageSpaceTests {
    @Test func miseEnPageRelueServieALExportSansToucherLeFichier() throws {
        let t = try SpaceTemp(["Page.md": "# Titre\r\n\r\n| A | B |\r\n|---|---|\r\n| un | deux |"])
        let f = t.url.appendingPathComponent("Page.md")
        let octets = try Data(contentsOf: f)
        let date = try f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        // Une mise en page retenue (A4 paysage), relue dans celle de toute l'app comme au lancement.
        let ancienne = NSPrintInfo.shared
        defer { NSPrintInfo.shared = ancienne }
        let choisie = NSPrintInfo()
        choisie.orientation = .landscape
        choisie.paperName = NSPrinter.PaperName("iso-a4")
        let prefs = AppDefaults.temporary()
        PageSetupMemory.save(choisie, to: prefs)
        NSPrintInfo.shared = NSPrintInfo()
        #expect(PageSetupMemory.restore(into: NSPrintInfo.shared, from: prefs))
        t.fenetre.open(f)
        let s = try #require(t.fenetre.session)
        let pdf = t.url.appendingPathComponent("Page.pdf")
        #expect(t.fenetre.exportPDF(to: pdf, showsProgress: false))
        let page = try #require(PDFDocument(url: pdf)?.page(at: 0))
        let boite = page.bounds(for: .mediaBox)
        #expect(abs(boite.width - 842) < 1 && abs(boite.height - 595) < 1)
        // Le temps d'un enregistrement automatique (1 s après une modification) : rien n'est réécrit.
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        #expect(!s.isEdited)
        #expect(try Data(contentsOf: f) == octets)
        #expect(try f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == date)
        s.close()
    }
}
