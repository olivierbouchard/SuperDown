import Foundation
import Testing
@testable import SuperDownCore

/// Diagrammes Mermaid par une visionneuse (Q216) : les fichiers `.mmd` / `.mermaid` ont leur famille de visionneuse
/// (« Diagrams »), la page HTML de la visionneuse porte le texte du diagramme sans qu'il puisse en sortir, et un bloc
/// de code `mermaid` se reconnaît.
@Suite struct MermaidTests {
    @Test func familleDesDiagrammes() {
        for nom in ["flux.mmd", "flux.mermaid", "FLUX.MMD", "Dossier/a b.Mermaid"] {
            #expect(ViewerFamily.family(of: URL(fileURLWithPath: "/tmp/" + nom)) == .diagrams, "\(nom)")
        }
        #expect(ViewerFamily.family(of: URL(fileURLWithPath: "/tmp/page.md")) != .diagrams)
        #expect(ViewerFamily.allCases.contains(.diagrams))
    }

    @Test func choixDeLaVisionneuse() {
        let url = URL(fileURLWithPath: "/tmp/flux.mmd")
        #expect(ViewerChoice.choice(for: url, enabled: Set(ViewerFamily.allCases)) == .diagram)
        #expect(ViewerChoice.choice(for: url, enabled: [.images, .pdf, .text]) == .simplePage)
        #expect(!ViewerFamily.isPale(url: url, enabled: [.diagrams]))
        // Les autres familles gardent Quick Look.
        #expect(ViewerChoice.choice(for: URL(fileURLWithPath: "/tmp/a.png"), enabled: Set(ViewerFamily.allCases)) == .quickLook)
    }

    @Test func pageHTMLPorteLeTexteSansQuIlEnSorte() throws {
        let source = "flowchart TD\n  A[\"</script><script>alert(1)</script>\"] --> B & C\n  %% é ü 漢字 <!-- <script>"
        let html = MermaidPage.html(source: source, dark: false)
        // Le texte n'est jamais du HTML : aucune fermeture de script ni balise venue du diagramme.
        #expect(!html.contains("</script><script>alert(1)"))
        #expect(!html.contains("<script>alert"))
        // Pas même un `<!--` ou un `<script` brut, qui dérègle la lecture du contenu d'un script par le navigateur.
        #expect(!html.contains("<!--"))
        #expect(html.components(separatedBy: "<script").count == 3, "seulement les deux scripts de la page")
        // Il est rendu intact par le JSON lu dans la page.
        let debut = try #require(html.range(of: "<script type=\"application/json\" id=\"source\">"))
        let fin = try #require(html.range(of: "</script>", range: debut.upperBound..<html.endIndex))
        let json = String(html[debut.upperBound..<fin.lowerBound])
        let lu = try JSONDecoder().decode(String.self, from: Data(json.utf8))
        #expect(lu == source)
        // Sécurité de Mermaid au plus strict, pas de démarrage automatique.
        #expect(html.contains("securityLevel: 'strict'"))
        #expect(html.contains("startOnLoad: false"))
    }

    @Test func themeClairOuSombre() {
        #expect(MermaidPage.html(source: "graph TD; A-->B", dark: false).contains("theme: 'default'"))
        #expect(MermaidPage.html(source: "graph TD; A-->B", dark: true).contains("theme: 'dark'"))
    }

    @Test func blocDeCodeMermaid() throws {
        let a = analyse("Avant\n\n```mermaid\ngraph TD\n  A --> B\n```\n\n```swift\nlet x = 1\n```\n\n```Mermaid title\nx\n```")
        let m = try #require(CodeFence.at(line: 2, in: a))
        #expect(m.isMermaid)
        #expect(m.content(in: a) == "graph TD\n  A --> B")
        let s = try #require(CodeFence.at(line: 7, in: a))
        #expect(!s.isMermaid)
        let majuscule = try #require(CodeFence.at(line: 11, in: a))
        #expect(majuscule.isMermaid)
    }
}
