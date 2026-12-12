import AppKit
import Testing
import WebKit
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// La visionneuse de diagrammes Mermaid (Q216) : un fichier `.mmd` d'un Space se dessine à la place de la page, la
/// fenêtre « Diagram » montre le bloc d'une page, WebKit s'en va dès qu'on n'en a plus besoin. Rien n'est affiché à
/// l'écran (fenêtres jamais montrées).
@MainActor @Suite(.serialized) struct VisionneuseMermaidTests {
    static let organigramme = "flowchart TD\n  A[Ouvrir la page] --> B{Bloc mermaid ?}\n  B -- Oui --> C[Visionneuse]"

    /// Attend sans bloquer le fil principal (WebKit y répond : une boucle `RunLoop` imbriquée ne le laisse pas faire).
    func attendre(_ secondes: Double = 20, _ condition: () -> Bool) async throws {
        let fin = Date().addingTimeInterval(secondes)
        while !condition(), Date() < fin { try await Task.sleep(for: .milliseconds(20)) }
    }

    /// Le résultat d'un script dans la page.
    func evaluer(_ web: WKWebView, _ js: String) async -> Any? {
        try? await web.evaluateJavaScript(js)
    }

    @Test func dessineLOrganigramme() async throws {
        let v = MermaidView(frame: NSRect(x: 0, y: 0, width: 700, height: 500))
        var resultat: Bool?
        v.onRendered = { resultat = $0 }
        v.show(source: Self.organigramme)
        try await attendre { resultat != nil }
        #expect(resultat == true)
        let web = try #require(v.webView)
        #expect(await evaluer(web, "document.querySelectorAll('#diagram svg').length") as? Int == 1)
        let texte = await evaluer(web, "document.querySelector('#diagram svg').textContent") as? String ?? ""
        #expect(texte.contains("Ouvrir la page") && texte.contains("Visionneuse"))
        v.release()
        #expect(v.webView == nil)
        #expect(v.subviews.isEmpty)
    }

    @Test func erreurDeSyntaxeMontreeEnTexte() async throws {
        let v = MermaidView(frame: NSRect(x: 0, y: 0, width: 700, height: 500))
        var resultat: Bool?
        v.onRendered = { resultat = $0 }
        v.show(source: "flowchart TD\n  A --> --> ((")
        try await attendre { resultat != nil }
        #expect(resultat == false)
        let web = try #require(v.webView)
        let erreur = await evaluer(web, "document.getElementById('error').textContent") as? String ?? ""
        #expect(!erreur.isEmpty)
        #expect(await evaluer(web, "document.querySelectorAll('#diagram svg').length") as? Int == 0)
        v.release()
    }

    @Test func aucunScriptNiHTMLVenuDuTexte() async throws {
        let v = MermaidView(frame: NSRect(x: 0, y: 0, width: 700, height: 500))
        var resultat: Bool?
        v.onRendered = { resultat = $0 }
        v.show(source: "flowchart TD\n  A[\"<img src=x onerror=window.pirate=1>\"] --> B[\"<b>gras</b>\"]\n  click A href \"https://example.com\"")
        try await attendre { resultat != nil }
        let web = try #require(v.webView)
        #expect(await evaluer(web, "String(window.pirate)") as? String == "undefined")
        // Mermaid (strict) retire les scripts et les attributs d'événement ; un lien `click` reste, mais aucune
        // navigation n'est permise (`MermaidNavigation`) et la page ne charge rien du dehors (CSP).
        let evenements = "Array.from(document.querySelectorAll('#diagram *')).some(e => Array.from(e.attributes).some(a => a.name.toLowerCase().startsWith('on')))"
        #expect(await evaluer(web, evenements) as? Bool == false)
        #expect(await evaluer(web, "document.querySelectorAll('#diagram script').length") as? Int == 0)
        let csp = await evaluer(web, "document.querySelector('meta[http-equiv=\"Content-Security-Policy\"]').content") as? String ?? ""
        #expect(csp.contains("default-src 'none'") && csp.contains("img-src data:"))
        v.release()
    }

    @Test func aucuneNavigation() {
        #expect(MermaidNavigation.allows(URL(string: "about:blank"), type: .other))
        #expect(MermaidNavigation.allows(nil, type: .other))
        #expect(!MermaidNavigation.allows(URL(string: "https://example.com"), type: .linkActivated))
        #expect(!MermaidNavigation.allows(URL(string: "https://example.com"), type: .other))
        #expect(!MermaidNavigation.allows(URL(string: "file:///etc/hosts"), type: .other))
    }

    @Test func sombreSiLaVueEstSombre() async throws {
        let v = MermaidView(frame: NSRect(x: 0, y: 0, width: 700, height: 500))
        v.appearance = NSAppearance(named: .darkAqua)
        var resultat: Bool?
        v.onRendered = { resultat = $0 }
        v.show(source: Self.organigramme)
        try await attendre { resultat != nil }
        let web = try #require(v.webView)
        #expect(await evaluer(web, "getComputedStyle(document.body).backgroundColor") as? String == "rgb(30, 30, 30)")
        v.release()
    }

    // MARK: Dans la fenêtre d'un Space

    static func espace() throws -> SpaceTemp {
        SpaceWindows.shared.enabledViewers = Set(ViewerFamily.allCases)
        let t = try SpaceTemp(["A.md": "Texte de A", "flux.mmd": organigramme, "photo.png": "x"])
        t.fenetre.setShowOtherFiles(true)
        return t
    }

    @Test func fichierMmdDansLaVisionneusePuisLibere() throws {
        let t = try Self.espace()
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        t.fenetre.sidebar.activate(try #require(t.element("flux.mmd")), newTab: false)
        let v = try #require(t.fenetre.page.fileViewer)
        let d = try #require(v.diagramView)
        #expect(v.previewView == nil && v.infoView == nil)
        #expect(d.source == Self.organigramme)
        #expect(d.webView != nil)
        #expect(t.fenetre.editor.scrollView.isHidden)
        // Un autre fichier : la visionneuse s'en va.
        t.fenetre.sidebar.activate(try #require(t.element("photo.png")), newTab: false)
        #expect(v.diagramView == nil)
        #expect(d.webView == nil)
        // Retour au diagramme puis à une page : tout est libéré.
        t.fenetre.sidebar.activate(try #require(t.element("flux.mmd")), newTab: false)
        let d2 = try #require(v.diagramView)
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        #expect(d2.webView == nil)
    }

    @Test func caseDecocheePageSimple() throws {
        let t = try Self.espace()
        SpaceWindows.shared.enabledViewers = Set(ViewerFamily.allCases).subtracting([.diagrams])
        defer { SpaceWindows.shared.enabledViewers = Set(ViewerFamily.allCases) }
        t.fenetre.sidebar.activate(try #require(t.element("flux.mmd")), newTab: false)
        let v = try #require(t.fenetre.page.fileViewer)
        #expect(v.diagramView == nil && v.infoView != nil)
    }

    @Test func fichierTropGrosOuIllisiblePageSimple() throws {
        let t = try Self.espace()
        let gros = t.url.appendingPathComponent("gros.mmd")
        try Data(repeating: 0x41, count: 1_048_577).write(to: gros)
        let v = FileViewerView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        v.show(gros, choice: .diagram)
        #expect(v.diagramView == nil && v.infoView != nil)
        let binaire = t.url.appendingPathComponent("binaire.mmd")
        try Data([0xFF, 0xFE, 0xC3]).write(to: binaire)
        v.show(binaire, choice: .diagram)
        #expect(v.diagramView == nil && v.infoView != nil)
        v.release()
    }

    // MARK: Fenêtre « Diagram » des blocs

    @Test func fenetreDiagramReutiliseePuisFermee() throws {
        let f = MermaidWindow.shared
        f.show(source: Self.organigramme, front: false)
        let w = try #require(f.window)
        #expect(!w.isVisible)
        #expect(w.title == "Diagram" || w.title == "Diagramme")
        f.show(source: "graph LR; X-->Y", front: false)
        #expect(f.window === w)
        #expect(f.view?.source == "graph LR; X-->Y")
        let v = try #require(f.view)
        w.close()
        #expect(v.webView == nil)
        #expect(f.window == nil && f.view == nil)
    }
}

/// Le bouton « View Diagram » est branché dans les fenêtres de Space, de documents et des versions d'une page.
@MainActor @Suite(.serialized) struct BoutonDiagrammeBrancheTests {
    @Test func brancheDansUnSpace() throws {
        let t = try SpaceTemp(["A.md": "```mermaid\ngraph TD; A-->B\n```\n"])
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        let ouvrir = try #require(t.fenetre.editor.onViewDiagram)
        ouvrir("graph TD; A-->B")
        let f = MermaidWindow.shared
        let w = try #require(f.window)
        #expect(!w.isVisible, "jamais montrée pendant les tests")
        #expect(f.view?.source == "graph TD; A-->B")
        w.close()
    }
}
