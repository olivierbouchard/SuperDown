import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Liens entre pages dans une vraie fenêtre de Space, jamais affichée (audit MD-7, Q109) : ⌘-clic sur
/// `[texte](autre.md#titre)` ouvre la page au titre ; le fichier n'est jamais réécrit sans raison.
@MainActor @Suite(.serialized) struct LiensEntrePagesSpaceTests {
    static let texteA = "# A\n\nVoir [B](<sous dossier/B.md#deuxième-titre>), [absente](absente.md), [[B]] et [web](https://example.com).\r\n\n```\n[[pas une liste\n```\n"
    static let texteB = "# B\n\nUn\n\n## Deuxième titre\n\nFin\n"

    func espace() throws -> SpaceTemp {
        try SpaceTemp(["A.md": Self.texteA, "sous dossier/B.md": Self.texteB])
    }

    @Test func lienRelatifAvecTitreOuvreLaPageAuTitre() throws {
        let t = try espace()
        let f = t.fenetre
        f.open(t.url.appendingPathComponent("A.md"))
        f.editor.openLink("sous%20dossier/B.md#deuxième-titre")
        let b = t.url.appendingPathComponent("sous dossier/B.md").standardizedFileURL
        #expect(f.session?.url.standardizedFileURL == b)
        let titre = (Self.texteB as NSString).range(of: "Deuxième titre").location
        #expect(f.editor.textView.selectedRange() == NSRange(location: titre, length: 0))
        // Même page, autre titre : on y défile sans rouvrir.
        f.editor.openLink("B.md#b")
        #expect(f.session?.url.standardizedFileURL == b)
        #expect(f.editor.textView.selectedRange() == NSRange(location: 2, length: 0))
        f.session?.close()
    }

    @Test func pageOuverteEtEnregistreeSansChangementResteIdentique() throws {
        let t = try espace()
        let a = t.url.appendingPathComponent("A.md")
        let avant = try Data(contentsOf: a)
        let date = try FileManager.default.attributesOfItem(atPath: a.path)[.modificationDate] as? Date
        let f = t.fenetre
        f.open(a)
        let fin = Date().addingTimeInterval(3)
        while (f.editor.pageLinkChecking || f.editor.pageLinkStatus.missing.isEmpty), Date() < fin {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        #expect(f.editor.pageLinkStatus.missing["absente.md"] == true, "le gris a bien été posé")
        f.session?.save()
        f.session?.close()
        #expect(try Data(contentsOf: a) == avant, "identique octet pour octet")
        #expect(try FileManager.default.attributesOfItem(atPath: a.path)[.modificationDate] as? Date == date, "pas même réécrit")
    }

    @Test func choisirUnePageNeChangeQueCePassage() throws {
        let t = try espace()
        let a = t.url.appendingPathComponent("A.md")
        let f = t.fenetre
        f.open(a)
        let e = f.editor
        let fin = (Self.texteA as NSString).range(of: "example.com).").upperBound
        e.textView.setSelectedRange(NSRange(location: fin, length: 0))
        for c in " [[b" { e.textView.insertText(String(c), replacementRange: e.textView.selectedRange()) }
        let liste = try #require(e.pagePicker)
        let limite = Date().addingTimeInterval(3)
        while liste.all == nil, Date() < limite { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        #expect(liste.items.first?.name == "B")
        #expect(liste.items.first?.folder == "sous dossier")
        #expect(e.textView(e.textView, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        f.session?.save()
        f.session?.close()
        let attendu = (Self.texteA as NSString).replacingCharacters(in: NSRange(location: fin, length: 0), with: " [[B]]")
        #expect(t.lire("A.md") == attendu, "seul le lien est ajouté, la fin de ligne \\r\\n et le reste intacts")
    }
}
