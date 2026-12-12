import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Liens entre pages dans l'éditeur (audit MD-7, Q109) : `[texte](autre.md#titre)`, gris d'une page absente, la liste
/// de choix de `[[`. Rien ne s'ouvre pour de vrai, aucune fenêtre n'est affichée ; le texte n'est jamais réécrit sans
/// raison.
@MainActor @Suite struct LiensEntrePagesEditeurTests {
    /// Un Space temporaire : `Notes/Page.md` (la page ouverte), `Notes/autre.md`, `Notes/Autre chose.md`,
    /// `Projets/Budget.md`, `Racine.md`.
    struct Space {
        let racine: URL
        var page: URL { racine.appendingPathComponent("Notes/Page.md") }

        init() throws {
            racine = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-pages-ed-\(UUID().uuidString)")
            let fm = FileManager.default
            for d in ["Notes", "Projets"] { try fm.createDirectory(at: racine.appendingPathComponent(d), withIntermediateDirectories: true) }
            for f in ["Notes/autre.md", "Notes/Autre chose.md", "Projets/Budget.md", "Racine.md"] {
                try Data("# T\n".utf8).write(to: racine.appendingPathComponent(f))
            }
        }

        func url(_ chemin: String) -> URL { racine.appendingPathComponent(chemin).standardizedFileURL }
    }

    final class Temoin {
        var pages: [URL] = []
        var titres: [(URL, String)] = []
        var alertes: [LinkAlert] = []
    }

    func editeur(_ texte: String, space: Space, caret: Int? = nil, dansLeSpace: Bool = true) -> (EditorController, Temoin, UndoManager) {
        let e = SuperDownEditorTests.editeur(texte, caret: caret ?? (texte as NSString).length)
        e.textView.setFrameSize(NSSize(width: 900, height: 600))
        e.documentURL = space.page
        if dansLeSpace { e.spaceRoots = [space.racine] }
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        let t = Temoin()
        e.openExternalURL = { _ in Issue.record("rien ne doit s'ouvrir hors de SuperDown") }
        e.onOpenPage = { t.pages.append($0.standardizedFileURL) }
        e.onOpenPageAt = { t.titres.append(($0.standardizedFileURL, $1)) }
        e.presentLinkAlert = { a, r in t.alertes.append(a); r(false) }
        return (e, t, undo)
    }

    func attendre(_ condition: () -> Bool) {
        let fin = Date().addingTimeInterval(3)
        while !condition(), Date() < fin { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    func taper(_ e: EditorController, _ s: String) {
        for c in s { e.textView.insertText(String(c), replacementRange: e.textView.selectedRange()) }
    }

    func touche(_ e: EditorController, _ selector: Selector) -> Bool {
        e.textView(e.textView, doCommandBy: selector)
    }

    func couleur(_ e: EditorController, _ i: Int) -> NSColor? {
        e.textView.textStorage?.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor
    }

    // MARK: Liens relatifs

    @Test func lienRelatifOuvreLaPageDuSpace() throws {
        let s = try Space()
        let (e, t, _) = editeur("x", space: s)
        e.openLink("autre.md")
        e.openLink("../Projets/Budget.md")
        e.openLink("Autre%20chose.md")
        e.openLink("Autre chose.md")
        #expect(t.pages == [s.url("Notes/autre.md"), s.url("Projets/Budget.md"), s.url("Notes/Autre chose.md"), s.url("Notes/Autre chose.md")])
        #expect(t.alertes.isEmpty && t.titres.isEmpty)
    }

    @Test func lienAvecTitreOuvreLaPageAuTitre() throws {
        let s = try Space()
        let (e, t, _) = editeur("x", space: s)
        e.openLink("../Racine.md#Mon%20titre")
        #expect(t.titres.count == 1)
        #expect(t.titres.first?.0 == s.url("Racine.md") && t.titres.first?.1 == "Mon titre")
        #expect(t.pages.isEmpty)
        // Sans `onOpenPageAt` (une page ouverte seule, une autre fenêtre) : la page, en haut.
        e.onOpenPageAt = nil
        e.openLink("../Racine.md#x")
        #expect(t.pages == [s.url("Racine.md")])
    }

    @Test func sortieDuSpaceDemandeEtNOuvrePasCommePage() throws {
        let s = try Space()
        let dehors = s.racine.deletingLastPathComponent().appendingPathComponent("dehors-\(UUID().uuidString).md")
        try Data("x".utf8).write(to: dehors)
        defer { try? FileManager.default.removeItem(at: dehors) }
        let (e, t, _) = editeur("x", space: s)
        e.openLink("../../" + dehors.lastPathComponent)
        #expect(t.pages.isEmpty && t.titres.isEmpty)
        #expect(t.alertes.first?.kind == .confirm, "hors du Space : la règle existante (demander)")
    }

    @Test func ancreSeuleMontreLeTitreDeLaPage() throws {
        let s = try Space()
        let texte = "[plus bas](#deuxieme-partie)\n\n# Première\n\nTexte\n\n## Deuxième partie\n\nFin\n"
        let (e, t, _) = editeur(texte, space: s, caret: 0)
        e.openLink("#deuxieme-partie")
        #expect(e.textView.selectedRange().location == 0, "ancre GitHub : les accents comptent, `deuxieme` ne vise rien")
        e.openLink("#deuxième-partie")
        let titre = (texte as NSString).range(of: "Deuxième partie").location
        #expect(e.textView.selectedRange() == NSRange(location: titre, length: 0))
        e.textView.setSelectedRange(NSRange(location: 0, length: 0))
        e.openLink("#Deuxième partie")
        #expect(e.textView.selectedRange() == NSRange(location: titre, length: 0))
        let ailleurs = (texte as NSString).range(of: "Fin").location + 1
        e.textView.setSelectedRange(NSRange(location: ailleurs, length: 0))
        e.openLink("#absent")
        #expect(e.textView.selectedRange().location == ailleurs, "titre absent : rien ne bouge")
        #expect(t.pages.isEmpty && t.alertes.isEmpty)
        #expect(e.text == texte)
    }

    @Test func pageAbsenteEnGrisCommeUnLienWikiAbsent() throws {
        let s = try Space()
        let texte = "[a](autre.md) [b](absente.md) [c](https://example.com/x.md) [d](../../dehors.md) [e](rapport.pdf) [f](<Autre chose.md>)"
        let (e, _, _) = editeur(texte, space: s, caret: 0)
        attendre { !e.pageLinkChecking && e.pageLinkStatus.missing.count == 3 }
        let ns = texte as NSString
        func lettre(_ l: String) -> Int { ns.range(of: "[\(l)]").location + 1 }
        #expect(couleur(e, lettre("b")) == Styler.missingWikiLinkColor)
        #expect((e.textView.textStorage?.attribute(.underlineStyle, at: lettre("b"), effectiveRange: nil) as? Int ?? 0) == 0)
        for l in ["a", "c", "d", "e", "f"] {
            #expect(couleur(e, lettre(l)) != Styler.missingWikiLinkColor, "\(l)")
            #expect(e.textView.textStorage?.attribute(.underlineStyle, at: lettre(l), effectiveRange: nil) as? Int == NSUnderlineStyle.single.rawValue, "\(l)")
        }
        #expect(e.pageLinkStatus.checks == 1, "un seul passage sur le disque pour tous les liens")
        #expect(e.text == texte, "rien n'est écrit")
    }

    @Test func horsDUnSpaceAucunGrisNiLecture() throws {
        let s = try Space()
        let (e, _, _) = editeur("[b](absente.md)", space: s, caret: 0, dansLeSpace: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        #expect(couleur(e, 1) != Styler.missingWikiLinkColor)
        #expect(e.pageLinkStatus.checks == 0)
    }

    @Test func pageCreeeVueAuChangementDePage() throws {
        let s = try Space()
        let (e, _, _) = editeur("[b](nouvelle.md)", space: s, caret: 0)
        attendre { e.pageLinkStatus.missing["nouvelle.md"] == true }
        #expect(couleur(e, 1) == Styler.missingWikiLinkColor)
        try Data("x".utf8).write(to: s.racine.appendingPathComponent("Notes/nouvelle.md"))
        e.spaceRoots = []
        e.spaceRoots = [s.racine]
        #expect(couleur(e, 1) != Styler.missingWikiLinkColor, "oublié : affiché comme un lien en attendant")
        attendre { e.pageLinkStatus.missing["nouvelle.md"] != nil }
        #expect(e.pageLinkStatus.missing["nouvelle.md"] == false)
    }

    // MARK: Liste de `[[`

    @Test func deuxCrochetsOuvrentLaListeDesPages() throws {
        let s = try Space()
        let (e, _, _) = editeur("Voir ", space: s)
        taper(e, "[")
        #expect(e.pagePicker == nil)
        taper(e, "[")
        let liste = try #require(e.pagePicker)
        #expect(liste.location == 5)
        attendre { liste.all != nil }
        #expect(liste.items.map(\.name) == ["autre", "Autre chose", "Budget", "Racine"])
        #expect(liste.items.first { $0.name == "Budget" }?.folder == "Projets")
        #expect(!liste.panel.isVisible, "rien ne s'affiche à l'écran")
    }

    @Test func laFrappeFiltreEtEntreeEcritLeLien() throws {
        let s = try Space()
        let (e, _, undo) = editeur("Voir ", space: s)
        taper(e, "[[")
        let liste = try #require(e.pagePicker)
        attendre { liste.all != nil }
        taper(e, "aut")
        #expect(liste.items.map(\.name) == ["autre", "Autre chose"])
        #expect(touche(e, #selector(NSResponder.moveDown(_:))))
        #expect(liste.selectedItem?.name == "Autre chose")
        #expect(touche(e, #selector(NSResponder.insertNewline(_:))))
        #expect(e.text == "Voir [[Autre chose]]")
        #expect(e.pagePicker == nil)
        #expect(e.analysis.spans.contains { $0.style == .wikiLink("Autre chose") })
        undo.undo()
        #expect(e.text == "Voir [[aut", "un ⌘Z rend le texte tapé")
        undo.redo()
        taper(e, " ensuite")
        #expect(e.text == "Voir [[Autre chose]] ensuite", "la frappe continue après le lien")
    }

    @Test func tabEcritAussi() throws {
        let s = try Space()
        let (e, _, _) = editeur("Voir  fin", space: s, caret: 5)
        taper(e, "[[")
        let liste = try #require(e.pagePicker)
        attendre { liste.all != nil }
        taper(e, "bud")
        #expect(touche(e, #selector(NSResponder.insertTab(_:))))
        #expect(e.text == "Voir [[Budget]] fin")
        #expect(e.pagePicker == nil)
    }

    @Test func echapFermeEtLaisseLeTexteTape() throws {
        let s = try Space()
        let (e, _, _) = editeur("Voir ", space: s)
        taper(e, "[[bu")
        #expect(e.pagePicker != nil)
        #expect(touche(e, #selector(NSResponder.cancelOperation(_:))))
        #expect(e.pagePicker == nil)
        #expect(e.text == "Voir [[bu")
        taper(e, "d")
        #expect(e.pagePicker == nil, "ne se rouvre pas d'elle-même")
    }

    @Test func laListeSeFermeQuandLeLienEstFiniOuQuitte() throws {
        let s = try Space()
        let (e, _, _) = editeur("Voir ", space: s)
        taper(e, "[[a]")
        #expect(e.pagePicker == nil, "`]` tapé : lien fini à la main")
        let (e2, _, _) = editeur("Voir ", space: s)
        taper(e2, "[[a")
        e2.textView.setSelectedRange(NSRange(location: 2, length: 0))
        #expect(e2.pagePicker == nil, "curseur sorti du lien")
        let (e3, _, _) = editeur("Voir ", space: s)
        taper(e3, "[[")
        let liste = try #require(e3.pagePicker)
        attendre { liste.all != nil }
        taper(e3, "zzz")
        #expect(e3.pagePicker == nil, "3 caractères sans résultat : fermée")
        #expect(e3.text == "Voir [[zzz")
    }

    @Test func pasDeListeHorsDUnSpaceNiDansLeCodeNiCollee() throws {
        let s = try Space()
        let (e, _, _) = editeur("Voir ", space: s, dansLeSpace: false)
        taper(e, "[[")
        #expect(e.pagePicker == nil, "page ouverte seule : pas de pages à proposer")
        let (e2, _, _) = editeur("`a` x", space: s, caret: 2)
        taper(e2, "[[")
        #expect(e2.pagePicker == nil, "dans du code")
        let (e3, _, _) = editeur("Voir ", space: s)
        e3.textView.insertText("[[", replacementRange: e3.textView.selectedRange())
        #expect(e3.pagePicker == nil, "collé d'un coup : pas de liste")
        let (e4, _, _) = editeur("Voir !", space: s)
        taper(e4, "[[")
        #expect(e4.pagePicker == nil, "image `![[…]]`")
    }

    @Test func listeArreteeEtLibereeALaFermeture() throws {
        let s = try Space()
        let (e, _, _) = editeur("Voir ", space: s)
        taper(e, "[[")
        weak var liste = e.pagePicker
        #expect(liste != nil)
        e.closePagePicker()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        #expect(liste == nil, "rien n'est gardé une fois la liste fermée")
    }

    // MARK: Rendu

    @Test func rendusHorsEcran() throws {
        guard let dossier = ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS_LIENS"] else { return }
        let root = URL(fileURLWithPath: dossier, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let s = try Space()
        for f in ["Notes/Réunion du lundi.md", "Projets/Réunion budget.md", "Archives/2025/Réunion annuelle.md"] {
            let u = s.racine.appendingPathComponent(f)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: u)
        }
        for sombre in [false, true] {
            let texte = "# Compte rendu\n\nVoir [la page absente](absente.md), [l'autre page](autre.md) et "
            let (e, _, _) = editeur(texte, space: s)
            e.textView.setFrameSize(NSSize(width: 640, height: 300))
            taper(e, "[[réu")
            let liste = try #require(e.pagePicker)
            attendre { liste.all != nil && !e.pageLinkChecking }
            taper(e, "n")
            attendre { !e.pageLinkChecking }
            // La place du `[[`, prise dans la mise en page (sans fenêtre), avant de donner une apparence à la vue.
            let fin = e.textView.selectedRange()
            e.textView.setSelectedRange(NSRange(location: liste.location, length: 0))
            let crochets = e.caretRect()
            e.textView.setSelectedRange(fin)
            let vue = e.textView
            vue.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
            vue.layoutSubtreeIfNeeded()
            let page = try #require(vue.bitmapImageRepForCachingDisplay(in: vue.visibleRect))
            vue.cacheDisplay(in: vue.visibleRect, to: page)
            let l = liste.list
            l.appearance = vue.appearance
            let image = NSImage(size: vue.visibleRect.size)
            image.lockFocusFlipped(true)
            vue.appearance!.performAsCurrentDrawingAppearance { NSColor.textBackgroundColor.setFill() }
            vue.visibleRect.fill()
            page.draw(in: NSRect(origin: .zero, size: vue.visibleRect.size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            // La liste sous le `[[` (fond du panneau : le fond des menus n'est pas dessiné hors écran).
            let cadre = NSRect(x: crochets.minX - 8, y: crochets.maxY + 6, width: l.frame.width, height: l.frame.height)
            let fond = NSBezierPath(roundedRect: cadre, xRadius: 8, yRadius: 8)
            vue.appearance!.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                fond.fill()
                NSColor.separatorColor.setStroke()
                fond.stroke()
            }
            let rep = try #require(l.bitmapImageRepForCachingDisplay(in: l.bounds))
            l.cacheDisplay(in: l.bounds, to: rep)
            rep.draw(in: cadre, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            image.unlockFocus()
            let tiff = try #require(image.tiffRepresentation)
            let data = try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
            try data.write(to: root.appendingPathComponent("liste-\(sombre ? "sombre" : "clair").png"))
            e.closePagePicker()
        }
    }
}
