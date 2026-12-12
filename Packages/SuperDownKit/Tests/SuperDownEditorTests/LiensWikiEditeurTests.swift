import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Les liens `[[nom]]` dans l'éditeur (issue #15) : lien vers une page trouvée, gris sans page, ⌘-clic qui ouvre la
/// page, texte jamais réécrit.
@MainActor @Suite struct LiensWikiEditeurTests {
    /// Un Space temporaire : `Page.md` (la page ouverte), `a.md` et `notes/memo-1.md` (`name: memo`).
    struct Space {
        let racine: URL
        var page: URL { racine.appendingPathComponent("Page.md") }
        var a: URL { racine.appendingPathComponent("a.md") }
        var memo: URL { racine.appendingPathComponent("notes/memo-1.md") }

        init() throws {
            racine = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-wiki-ed-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: racine.appendingPathComponent("notes"), withIntermediateDirectories: true)
            try Data("# A\n".utf8).write(to: a)
            try Data("---\nname: memo\n---\n\nTexte\n".utf8).write(to: memo)
        }

        func editeur(_ texte: String) -> EditorController {
            let e = SuperDownEditorTests.editeur(texte)
            e.textView.setFrameSize(NSSize(width: 900, height: 600))
            e.documentURL = page
            e.spaceRoots = [racine]
            return e
        }
    }

    func attendre(_ condition: () -> Bool) {
        let fin = Date().addingTimeInterval(3)
        while !condition(), Date() < fin { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    func couleur(_ e: EditorController, _ i: Int) -> NSColor? {
        e.textView.textStorage?.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor
    }

    @Test func pageTrouveeEnLienPageAbsenteEnGris() throws {
        let s = try Space()
        let texte = "[[a]] [[memo]] [[rien]]"
        let e = s.editeur(texte)
        attendre { e.wikiLinkFound.count == 3 }
        let storage = try #require(e.textView.textStorage)
        #expect(storage.attribute(.superDownWikiLink, at: 2, effectiveRange: nil) as? String == "a")
        #expect(couleur(e, 2) != Styler.missingWikiLinkColor)
        #expect(couleur(e, 8) != Styler.missingWikiLinkColor, "trouvée par son name:")
        #expect(couleur(e, 17) == Styler.missingWikiLinkColor)
        #expect(storage.attribute(.underlineStyle, at: 17, effectiveRange: nil) as? Int ?? 0 == 0, "pas souligné : rien à ouvrir")
        #expect(couleur(e, 0) == .clear, "crochets cachés")
        #expect(e.text == texte)
    }

    @Test func horsDUnSpaceToutEnGris() {
        let e = editeur("[[a]]")
        #expect(couleur(e, 2) == Styler.missingWikiLinkColor)
    }

    @Test func clicCommandeOuvreLaPage() throws {
        let s = try Space()
        let e = s.editeur("Voir [[a]] et [[memo|le mémo]] et [[rien]]")
        let fenetre = e.dansUneFenetre()
        _ = fenetre
        var ouvertes: [URL] = []
        e.onOpenPage = { ouvertes.append($0.standardizedFileURL) }
        func clic(_ i: Int) {
            let ecran = e.textView.firstRect(forCharacterRange: NSRange(location: i, length: 1), actualRange: nil)
            let p = e.textView.convert(milieu(fenetre.convertFromScreen(ecran)), from: nil)
            // Hors d'un lien, le clic irait à NSTextView, qui attend le relâchement de la souris : le test resterait bloqué.
            guard e.textView.wikiLink(at: p) != nil else {
                Issue.record("pas de lien [[…]] sous le caractère \(i)")
                return
            }
            let ev = NSEvent.mouseEvent(with: .leftMouseDown, location: e.textView.convert(p, to: nil),
                                        modifierFlags: .command, timestamp: 0,
                                        windowNumber: fenetre.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            e.textView.mouseDown(with: ev)
        }
        clic(7)
        attendre { ouvertes.count == 1 }
        #expect(ouvertes == [s.a.standardizedFileURL])
        clic(22)
        attendre { ouvertes.count == 2 }
        #expect(ouvertes.last == s.memo.standardizedFileURL)
        clic(36)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        #expect(ouvertes.count == 2, "lien absent : le clic ne fait rien")
        #expect(e.text == "Voir [[a]] et [[memo|le mémo]] et [[rien]]")
    }

    @Test func pageCreeeApresCoupTrouveeAuClic() throws {
        let s = try Space()
        let e = s.editeur("[[tard]]")
        attendre { e.wikiLinkFound.count == 1 }
        #expect(couleur(e, 2) == Styler.missingWikiLinkColor)
        let tard = s.racine.appendingPathComponent("tard.md")
        try Data().write(to: tard)
        var ouverte: URL?
        e.onOpenPage = { ouverte = $0 }
        e.openWikiLink("tard")
        attendre { ouverte != nil }
        #expect(ouverte?.standardizedFileURL == tard.standardizedFileURL, "résolu au clic, pas depuis le cache")
        #expect(couleur(e, 2) != Styler.missingWikiLinkColor, "le gris suit")
    }

    @Test func ouvrirNeModifieRien() throws {
        let s = try Space()
        let avant = try [s.a, s.memo].map { try Data(contentsOf: $0) }
        let corpus = [
            "[[a]]", "Voir [[a]] et [[memo|x]]\r\n\r\n- [[rien#t]]\r\n", "> [[a]] `[[code]]` ![[img.png]]",
            "**[[memo]]** [lien](u) [[ a ]]", "[[a]]\n\n```\n[[a]]\n```\n",
        ]
        for texte in corpus {
            let e = s.editeur(texte)
            attendre { !e.wikiLinkSearching }
            _ = e.snapshotPNG()
            #expect(e.text == texte)
        }
        #expect(try [s.a, s.memo].map { try Data(contentsOf: $0) } == avant)
    }

    @Test func nomsTapesUneSeuleLectureDuSpace() throws {
        let s = try Space()
        let e = s.editeur("texte")
        attendre { !e.wikiLinkSearching }
        let avant = e.wikiLinkListings
        // Dix noms nouveaux, un par tour de la boucle (comme en tapant la cible d'un lien) : pas dix lectures du Space.
        for i in 0..<10 {
            _ = e.wikiLinkMissing("nom\(i)")
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        attendre { !e.wikiLinkSearching }
        #expect(e.wikiLinkListings - avant <= 2)
        #expect(e.wikiLinkFound.count == 10)
    }

    @Test func changerDePageArreteLaRecherche() throws {
        let s = try Space()
        let e = s.editeur("texte")
        _ = e.wikiLinkMissing("a")
        #expect(e.wikiLinkSearching)
        e.documentURL = s.racine.appendingPathComponent("Autre.md")
        #expect(!e.wikiLinkSearching, "la recherche de l'ancienne page est oubliée")
    }
}
