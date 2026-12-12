import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// SEC-1 (Q99) et SEC-2 (Q100) dans l'éditeur : ⌘-clic suit `LinkPolicy` (rien ne s'ouvre pour de vrai : l'ouverture
/// et les alertes sont remplacées) ; les images du web attendent le réglage. Le texte n'est jamais réécrit.
@MainActor @Suite struct SecuriteLiensEditeurTests {
    /// Un Space temporaire : `Page.md` (la page ouverte), `autre.md`, `rapport.pdf` et `lancer.command`.
    struct Space {
        let racine: URL
        var page: URL { racine.appendingPathComponent("Page.md") }

        init() throws {
            racine = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-liens-ed-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: racine, withIntermediateDirectories: true)
            for nom in ["autre.md", "rapport.pdf", "lancer.command"] {
                try Data("x\n".utf8).write(to: racine.appendingPathComponent(nom))
            }
        }
    }

    /// Un éditeur dont les ouvertures et les alertes sont notées au lieu d'avoir lieu.
    final class Temoin {
        var ouvertes: [URL] = []
        var pages: [URL] = []
        var alertes: [LinkAlert] = []
        var reponse = false
    }

    func editeur(_ texte: String, space: Space, dansLeSpace: Bool = true) -> (EditorController, Temoin) {
        let e = SuperDownEditorTests.editeur(texte)
        e.textView.setFrameSize(NSSize(width: 900, height: 600))
        e.documentURL = space.page
        if dansLeSpace { e.spaceRoots = [space.racine] }
        let t = Temoin()
        e.openExternalURL = { t.ouvertes.append($0) }
        e.onOpenPage = { t.pages.append($0.standardizedFileURL) }
        e.presentLinkAlert = { alerte, reponse in
            t.alertes.append(alerte)
            reponse(t.reponse)
        }
        return (e, t)
    }

    @Test func webOuvertSansDemander() throws {
        let (e, t) = editeur("x", space: try Space())
        e.openLink("https://example.com/a")
        e.openLink("mailto:a@example.com")
        #expect(t.ouvertes == [URL(string: "https://example.com/a")!, URL(string: "mailto:a@example.com")!])
        #expect(t.alertes.isEmpty)
    }

    @Test func pageDuSpaceOuverteDansLeSpace() throws {
        let s = try Space()
        let (e, t) = editeur("x", space: s)
        e.openLink("autre.md")
        #expect(t.pages == [s.racine.appendingPathComponent("autre.md").standardizedFileURL])
        #expect(t.ouvertes.isEmpty && t.alertes.isEmpty)
    }

    @Test func autreFichierDemandeAvecLAdresseEntiere() throws {
        let s = try Space()
        let (e, t) = editeur("x", space: s)
        e.openLink("rapport.pdf")
        let alerte = try #require(t.alertes.first)
        #expect(alerte.kind == .confirm)
        #expect(alerte.address == s.racine.appendingPathComponent("rapport.pdf").standardizedFileURL.path)
        #expect(t.ouvertes.isEmpty, "refusé dans l'alerte : rien ne s'ouvre")
        t.reponse = true
        e.openLink("smb://serveur.example/partage")
        #expect(t.alertes.last?.address == "smb://serveur.example/partage")
        #expect(t.ouvertes == [URL(string: "smb://serveur.example/partage")!], "accepté : ouvert")
    }

    @Test func scriptRefuseMemeSiLOnRepondOui() throws {
        let s = try Space()
        let (e, t) = editeur("x", space: s)
        t.reponse = true
        e.openLink("lancer.command")
        e.openLink("file:///System/Applications/Calculator.app")
        #expect(t.alertes.map(\.kind) == [.refuse, .refuse])
        #expect(t.alertes.last?.address == "/System/Applications/Calculator.app")
        #expect(t.ouvertes.isEmpty && t.pages.isEmpty)
    }

    @Test func pageSeuleUnMdVoisinDemande() throws {
        let s = try Space()
        let (e, t) = editeur("x", space: s, dansLeSpace: false)
        e.openLink("autre.md")
        #expect(t.pages.isEmpty)
        #expect(t.alertes.map(\.kind) == [.confirm])
    }

    @Test func clicCommandeSurUnLienPasseParLaRegle() throws {
        let s = try Space()
        let texte = "Voir [le script](lancer.command) et [le site](https://example.com/)"
        let (e, t) = editeur(texte, space: s)
        let fenetre = e.dansUneFenetre()
        func clic(_ i: Int) {
            let ecran = e.textView.firstRect(forCharacterRange: NSRange(location: i, length: 1), actualRange: nil)
            let p = e.textView.convert(milieu(fenetre.convertFromScreen(ecran)), from: nil)
            // Hors d'un lien, le clic irait à NSTextView, qui attend le relâchement de la souris : le test resterait bloqué.
            guard e.textView.link(at: p) != nil else {
                Issue.record("pas de lien sous le caractère \(i)")
                return
            }
            let ev = NSEvent.mouseEvent(with: .leftMouseDown, location: e.textView.convert(p, to: nil),
                                        modifierFlags: .command, timestamp: 0,
                                        windowNumber: fenetre.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            e.textView.mouseDown(with: ev)
        }
        t.reponse = true
        clic(9)
        #expect(t.alertes.map(\.kind) == [.refuse])
        clic(37)
        #expect(t.ouvertes == [URL(string: "https://example.com/")!])
        #expect(e.text == texte)
    }

    @Test func textesDesAlertes() {
        let demande = LinkAlert(.confirm, URL(string: "smb://serveur.example/partage")!)
        #expect(demande.address == "smb://serveur.example/partage")
        #expect(demande.message == "Open this link?")
        let refus = LinkAlert(.refuse, URL(fileURLWithPath: "/tmp/x.command"))
        #expect(refus.address == "/tmp/x.command")
        #expect(refus.message == "SuperDown doesn’t open apps or scripts")
    }

    // MARK: Images du web (SEC-2)

    /// `.invalid` ne se résout jamais : aucune requête ne sort, même si le chargement était demandé.
    static let imageWeb = "![](https://example.invalid/pixel.png)"

    @Test func imageDuWebHorsDUnSpaceNonChargee() throws {
        let s = try Space()
        let (e, _) = editeur(Self.imageWeb, space: s, dansLeSpace: false)
        #expect(e.imageDisplay(line: 0)?.state == .blocked)
        e.spaceRoots = [s.racine]
        #expect(e.imageDisplay(line: 0)?.state == .loading, "dans un Space : chargée d'office")
        #expect(e.text == Self.imageWeb)
    }

    @Test func reglageToujoursEtJamais() throws {
        let s = try Space()
        let (e, _) = editeur(Self.imageWeb, space: s, dansLeSpace: false)
        e.theme.remoteImages = .always
        #expect(e.imageDisplay(line: 0)?.state == .loading)
        e.spaceRoots = [s.racine]
        e.theme.remoteImages = .never
        #expect(e.imageDisplay(line: 0)?.state == .blocked)
        #expect(e.affichage(0)?.state == .blocked, "la ligne est remise en forme quand le réglage change")
    }

    @Test func couvertureDuWebSuitLeReglage() throws {
        let s = try Space()
        let texte = "---\ncover: https://example.invalid/c.png\n---\n\nTexte\n"
        let (e, _) = editeur(texte, space: s, dansLeSpace: false)
        #expect(e.pageCoverLocation == nil)
        e.spaceRoots = [s.racine]
        #expect(e.pageCoverLocation == .remote(URL(string: "https://example.invalid/c.png")!))
    }
}
