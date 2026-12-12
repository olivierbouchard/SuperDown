import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Q216 dans l'éditeur : un bloc ```mermaid montre « View Diagram » à côté de « Copy » ; le clic donne le texte du
/// diagramme (sans les clôtures) à la fenêtre « Diagram » de l'app. Le bloc reste du code et le fichier ne change pas.
@MainActor @Suite(.serialized) struct BoutonDiagrammeEditeurTests {
    static let texte = "# Diagramme\n\n```mermaid\nflowchart TD\n  A --> B\n```\n\n```swift\nlet x = 1\n```\n"
    let base = LangageBlocDeCodeEditeurTests()

    func position(_ e: EditorController, _ s: String) -> Int { (e.text as NSString).range(of: s).location }

    @Test func boutonSurUnBlocMermaidSeulement() throws {
        let e = editeur(Self.texte)
        var recus: [String] = []
        e.onViewDiagram = { recus.append($0) }
        let w = try base.heberger(e)
        defer { w.contentView = nil }
        e.textView.setSelectedRange(NSRange(location: position(e, "flowchart"), length: 0))
        #expect(!e.codeDiagramButton.isHidden)
        #expect(e.codeDiagramButton.title == "View Diagram" || e.codeDiagramButton.title == "Voir le diagramme")
        // À gauche de « Copy », sur la même ligne, sans la chevaucher.
        #expect(e.codeDiagramButton.frame.maxX <= e.codeCopyButton.frame.minX)
        #expect(e.codeDiagramButton.frame.minY == e.codeCopyButton.frame.minY)
        e.codeDiagramButton.performClick(nil)
        #expect(recus == ["flowchart TD\n  A --> B"])
        #expect(e.text == Self.texte)
        // Un autre langage : pas de bouton.
        e.textView.setSelectedRange(NSRange(location: position(e, "let x"), length: 0))
        #expect(e.codeDiagramButton.isHidden)
        #expect(!e.codeCopyButton.isHidden)
        // Hors des blocs : rien.
        e.textView.setSelectedRange(NSRange(location: 2, length: 0))
        #expect(e.codeDiagramButton.isHidden)
    }

    @Test func pasDeBoutonSansFenetreDiagram() throws {
        let e = editeur(Self.texte)
        let w = try base.heberger(e)
        defer { w.contentView = nil }
        e.textView.setSelectedRange(NSRange(location: position(e, "flowchart"), length: 0))
        #expect(e.codeDiagramButton.isHidden)
        #expect(!e.codeCopyButton.isHidden)
    }

    @Test func aussiEnLectureSeule() throws {
        let e = editeur(Self.texte)
        e.onViewDiagram = { _ in }
        e.textView.isEditable = false
        let w = try base.heberger(e)
        defer { w.contentView = nil }
        e.textView.setSelectedRange(NSRange(location: position(e, "flowchart"), length: 0))
        #expect(!e.codeDiagramButton.isHidden)
    }
}
