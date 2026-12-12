import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Les liens mis à jour au renommage et au déplacement depuis la barre latérale (Q152, 2/11), dans une vraie fenêtre
/// jamais affichée et un vrai dossier : seul le texte des liens change dans chaque fichier, une page ouverte change
/// dans l'éditeur (annulable, sans conflit), une page sans lien n'est pas réécrite.
@MainActor @Suite(.serialized) struct MiseAJourLiensSpaceTests {
    static let texteA = "# A\r\n\r\nVoir [[Cible]] et [la cible](Cible.md#titre).\r\n\r\n`[[Cible]]` reste.\r\n"
    static let texteB = "# B\n\n- Voir [ce lien](../Cible.md)\n"

    func espace() throws -> SpaceTemp {
        try SpaceTemp(["Cible.md": "# Cible\n\n## Titre\n", "A.md": Self.texteA, "dossier/B.md": Self.texteB,
                       "Seule.md": "# Seule\n", "Dossier vide/": ""])
    }

    /// Attend la fin de la mise à jour des liens.
    func attendre(_ f: SpaceWindowController) {
        let fin = Date().addingTimeInterval(5)
        while f.linkUpdater.isBusy, Date() < fin { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        #expect(!f.linkUpdater.isBusy)
    }

    func noeud(_ t: SpaceTemp, _ chemin: String) throws -> LibraryNode {
        try #require(Library.node(for: t.url.appendingPathComponent(chemin)))
    }

    func octets(_ t: SpaceTemp, _ chemin: String) -> Data? { try? Data(contentsOf: t.url.appendingPathComponent(chemin)) }

    /// Identifiant et date de modification : le fichier n'a pas été réécrit.
    func empreinte(_ t: SpaceTemp, _ chemin: String) -> String {
        let v = try? t.url.appendingPathComponent(chemin).resourceValues(forKeys: [.fileResourceIdentifierKey, .contentModificationDateKey])
        return "\(String(describing: v?.fileResourceIdentifier)) \(String(describing: v?.contentModificationDate?.timeIntervalSinceReferenceDate))"
    }

    @Test func renommerDansLaBarreMetAJourLesAutresPages() throws {
        let t = try espace()
        let f = t.fenetre
        let seule = empreinte(t, "Seule.md")
        var fini: (Int, Int)?
        f.onLinksUpdated = { fini = ($0, $1) }
        #expect(f.sidebar.rename(try noeud(t, "Cible.md"), to: "Nouvelle page"))
        attendre(f)
        #expect(t.lire("A.md") == "# A\r\n\r\nVoir [[Nouvelle page]] et [la cible](Nouvelle%20page.md#titre).\r\n\r\n`[[Cible]]` reste.\r\n",
                "seul le texte des liens change ; fins de ligne et code gardés")
        #expect(t.lire("dossier/B.md") == "# B\n\n- Voir [ce lien](../Nouvelle%20page.md)\n")
        #expect(t.lire("Nouvelle page.md") == "# Cible\n\n## Titre\n")
        #expect(empreinte(t, "Seule.md") == seule, "une page sans lien n'est pas réécrite")
        #expect(fini?.0 == 2 && fini?.1 == 0)
        #expect(!f.page.linkNotice.isHidden)
        #expect(f.page.linkNotice.label.stringValue == "Updated links in 2 pages")
    }

    @Test func marqueBOMGardee() throws {
        let t = try espace()
        let bom = Data([0xEF, 0xBB, 0xBF]) + Data("[[Cible]]\n".utf8)
        try bom.write(to: t.url.appendingPathComponent("Seule.md"))
        #expect(t.fenetre.sidebar.rename(try noeud(t, "Cible.md"), to: "Autre"))
        attendre(t.fenetre)
        #expect(octets(t, "Seule.md") == Data([0xEF, 0xBB, 0xBF]) + Data("[[Autre]]\n".utf8))
    }

    @Test func pageOuverteChangeeDansLEditeurAnnulableSansConflit() throws {
        let t = try espace()
        let f = t.fenetre
        var conflit = false
        f.askAboutConflict = { _, _ in conflit = true }
        f.open(t.url.appendingPathComponent("A.md"))
        let s = try #require(f.session)
        s.autosaves = false
        f.editor.textView.setSelectedRange(NSRange(location: 4, length: 0))
        #expect(f.sidebar.rename(try noeud(t, "Cible.md"), to: "Nouvelle"))
        attendre(f)
        let attendu = "# A\r\n\r\nVoir [[Nouvelle]] et [la cible](Nouvelle.md#titre).\r\n\r\n`[[Cible]]` reste.\r\n"
        #expect(f.editor.text == attendu)
        #expect(octets(t, "A.md") == Data(Self.texteA.utf8), "la page ouverte n'est pas écrite par la mise à jour")
        #expect(s.isEdited && !s.hasConflict && !conflit)
        #expect(f.editor.textView.selectedRange() == NSRange(location: 4, length: 0), "le curseur ne bouge pas")
        #expect(f.page.linkNotice.label.stringValue == "Updated links in 2 pages")
        // Un seul pas d'annulation.
        #expect(f.editor.textView.undoManager?.undoActionName == "Update Links")
        f.editor.textView.undoManager?.undo()
        #expect(f.editor.text == Self.texteA)
        f.editor.textView.undoManager?.redo()
        #expect(f.editor.text == attendu)
        #expect(s.save() == .saved)
        #expect(t.lire("A.md") == attendu)
        s.close()
    }

    @Test func pageOuverteDeplaceeSesLiensSortantsSuivent() throws {
        let t = try espace()
        let f = t.fenetre
        f.open(t.url.appendingPathComponent("A.md"))
        let s = try #require(f.session)
        s.autosaves = false
        f.sidebar.move(try noeud(t, "A.md"), into: t.url.appendingPathComponent("dossier"))
        attendre(f)
        #expect(s.url.lastPathComponent == "A.md" && s.url.deletingLastPathComponent().lastPathComponent == "dossier")
        #expect(f.editor.text == "# A\r\n\r\nVoir [[Cible]] et [la cible](../Cible.md#titre).\r\n\r\n`[[Cible]]` reste.\r\n")
        #expect(octets(t, "dossier/A.md") == Data(Self.texteA.utf8))
        #expect(!s.hasConflict)
        s.close()
    }

    @Test func glisserDeposerDansUnDossier() throws {
        let t = try espace()
        let o = t.fenetre.sidebar.outline
        let ds = try #require(o.dataSource as? SidebarController)
        let cible = try #require(t.element("Cible"))
        let dossier = try #require(t.element("dossier"))
        let pb = NSPasteboard.withUniqueName()
        pb.writeObjects([try #require(ds.outlineView(o, pasteboardWriterForItem: cible))])
        #expect(ds.outlineView(o, acceptDrop: FakeDraggingInfo(source: o, pasteboard: pb), item: dossier, childIndex: NSOutlineViewDropOnItemIndex))
        attendre(t.fenetre)
        #expect(t.existe("dossier/Cible.md"))
        #expect(t.lire("A.md") == "# A\r\n\r\nVoir [[Cible]] et [la cible](dossier/Cible.md#titre).\r\n\r\n`[[Cible]]` reste.\r\n")
        #expect(t.lire("dossier/B.md") == "# B\n\n- Voir [ce lien](Cible.md)\n")
    }

    @Test func dossierRenomme() throws {
        let t = try SpaceTemp(["Projets/P.md": "[r](../R.md)\n", "R.md": "[p](Projets/P.md) [[Projets/P]] [[P]]\n"])
        let avant = empreinte(t, "Projets/P.md")
        #expect(t.fenetre.sidebar.rename(try noeud(t, "Projets"), to: "Travaux"))
        attendre(t.fenetre)
        #expect(t.lire("R.md") == "[p](Travaux/P.md) [[Travaux/P]] [[P]]\n")
        #expect(empreinte(t, "Travaux/P.md") == avant, "ses liens mènent toujours au même endroit : pas réécrite")
    }

    @Test func casseSeule() throws {
        let t = try SpaceTemp(["cible.md": "x", "A.md": "[[cible]] [t](cible.md)\n"])
        #expect(t.fenetre.sidebar.rename(try noeud(t, "cible.md"), to: "Cible"))
        attendre(t.fenetre)
        #expect(t.lire("A.md") == "[[Cible]] [t](Cible.md)\n")
    }

    @Test func renommerPuisRevenirRendLesFichiersDOrigine() throws {
        let t = try espace()
        let avant = ["A.md", "dossier/B.md", "Seule.md"].map { octets(t, $0) }
        #expect(t.fenetre.sidebar.rename(try noeud(t, "Cible.md"), to: "Autre nom"))
        #expect(t.fenetre.sidebar.rename(try noeud(t, "Autre nom.md"), to: "Cible"))
        attendre(t.fenetre)
        #expect(["A.md", "dossier/B.md", "Seule.md"].map { octets(t, $0) } == avant, "identiques octet pour octet")
    }

    @Test func reglageCoupeRienNeChange() throws {
        let t = try espace()
        let w = SpaceWindows()
        w.updatesLinks = false
        t.fenetre.manager = w
        #expect(t.fenetre.sidebar.rename(try noeud(t, "Cible.md"), to: "Autre"))
        #expect(!t.fenetre.linkUpdater.isBusy)
        attendre(t.fenetre)
        #expect(t.lire("A.md") == Self.texteA)
        #expect(t.fenetre.page.linkNotice.isHidden)
    }

    /// Attend la fin des recherches du gris des liens de l'éditeur.
    func attendreGris(_ f: SpaceWindowController) {
        let fin = Date().addingTimeInterval(5)
        while f.editor.wikiLinkSearching || f.editor.pageLinkChecking, Date() < fin { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    @Test func leGrisDesLiensEstRegardeDeNouveau() throws {
        for actif in [true, false] {
            let t = try espace()
            let f = t.fenetre
            let w = SpaceWindows()
            w.updatesLinks = actif
            f.manager = w
            f.open(t.url.appendingPathComponent("A.md"))
            f.session?.autosaves = false
            attendreGris(f)
            #expect(!f.editor.wikiLinkMissing("Cible") && !f.editor.pageLinkMissing("Cible.md#titre"))
            #expect(f.sidebar.rename(try noeud(t, "Cible.md"), to: "Autre"))
            attendre(f)
            _ = f.editor.wikiLinkMissing(actif ? "Autre" : "Cible")
            _ = f.editor.pageLinkMissing(actif ? "Autre.md#titre" : "Cible.md#titre")
            attendreGris(f)
            if actif {
                #expect(!f.editor.wikiLinkMissing("Autre") && !f.editor.pageLinkMissing("Autre.md#titre"), "les nouveaux liens mènent à la page")
                // Un lien sans page (gris) mène à une page dès qu'une page prend ce nom, sans changer de texte.
                f.editor.textView.setSelectedRange(NSRange(location: (f.editor.text as NSString).length, length: 0))
                f.editor.textView.insertText("Puis [[Futur]].", replacementRange: f.editor.textView.selectedRange())
                _ = f.editor.wikiLinkMissing("Futur")
                attendreGris(f)
                #expect(f.editor.wikiLinkMissing("Futur"))
                #expect(f.sidebar.rename(try noeud(t, "Seule.md"), to: "Futur"))
                attendre(f)
                _ = f.editor.wikiLinkMissing("Futur")
                attendreGris(f)
                #expect(!f.editor.wikiLinkMissing("Futur"), "plus gris")
            } else {
                #expect(f.editor.wikiLinkMissing("Cible") && f.editor.pageLinkMissing("Cible.md#titre"), "l'ancien nom n'a plus de page : gris")
            }
            f.session?.close()
        }
    }

    @Test func fichierChangeEntreLectureEtEcritureNonEcrase() throws {
        let t = try espace()
        let node = try noeud(t, "Cible.md")
        let new = try LibraryOperations.rename(node, to: "Autre")
        let ctx = try #require(LinkUpdates.prepare(roots: [t.url], moves: PageMoves(from: node, to: new)))
        let a = t.url.appendingPathComponent("A.md")
        let r = LinkUpdater.rewrite(a, ctx, beforeWriting: { try? Data("ailleurs\n".utf8).write(to: a) })
        #expect(r == .failed)
        #expect(t.lire("A.md") == "ailleurs\n", "la version d'ailleurs est gardée")
        #expect(LinkUpdater.rewrite(t.url.appendingPathComponent("dossier/B.md"), ctx) == .written)
        #expect(LinkUpdater.rewrite(t.url.appendingPathComponent("Seule.md"), ctx) == .unchanged)
    }

    @Test func pageVerrouilleeJamaisEcrite() throws {
        let t = try espace()
        let a = t.url.appendingPathComponent("A.md")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: a.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: a.path) }
        #expect(t.fenetre.sidebar.rename(try noeud(t, "Cible.md"), to: "Autre"))
        attendre(t.fenetre)
        #expect(t.lire("A.md") == Self.texteA)
        #expect(t.lire("dossier/B.md") == "# B\n\n- Voir [ce lien](../Autre.md)\n")
        #expect(t.fenetre.page.linkNotice.label.stringValue == "Updated links in 1 page · Couldn’t update links in 1 page")
    }

    @Test func sansLienPasDAvis() throws {
        let t = try espace()
        #expect(t.fenetre.sidebar.rename(try noeud(t, "Seule.md"), to: "Toujours seule"))
        attendre(t.fenetre)
        #expect(t.fenetre.page.linkNotice.isHidden)
        #expect(t.lire("A.md") == Self.texteA)
    }

    @Test func messagesDeLAvis() {
        #expect(LinkUpdateNotice.message(updated: 0, failed: 0) == nil)
        #expect(LinkUpdateNotice.message(updated: 1, failed: 0) == "Updated links in 1 page")
        #expect(LinkUpdateNotice.message(updated: 3, failed: 0) == "Updated links in 3 pages")
        #expect(LinkUpdateNotice.message(updated: 0, failed: 2) == "Couldn’t update links in 2 pages")
    }

    /// Rendus hors écran, clair et sombre : `SUPERDOWN_RENDUS_LIENS_RENOMMAGE=<dossier> swift test --filter rendus`.
    @Test func rendusHorsEcran() throws {
        guard let dossier = ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS_LIENS_RENOMMAGE"] else { return }
        let root = URL(fileURLWithPath: dossier, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let t = try SpaceTemp([
            "Projet Atlas.md": "# Projet Atlas\n\nLe projet qui relie les autres notes.\n\n## Objectifs\n\n- Rassembler les comptes rendus\n- Suivre le budget\n",
            "Réunions/Réunion du lundi.md": "# Réunion du lundi\n\n- Point sur [[Projet Atlas]] : le planning tient.\n",
            "Budget.md": "# Budget\n\nLes dépenses de [l'Atlas](Projet%20Atlas.md#objectifs) sont en baisse.\n",
            "Notes.md": "# Notes\n\nVoir [[Projet Atlas|le projet]].\n",
        ])
        for sombre in [false, true] {
            let f = t.fenetre
            f.window?.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
            f.window?.setFrame(NSRect(x: 0, y: 0, width: 1000, height: 640), display: false)
            let ancien = sombre ? "Atlas" : "Projet Atlas"
            f.open(t.url.appendingPathComponent("Budget.md"))
            #expect(f.sidebar.rename(try noeud(t, ancien + ".md"), to: sombre ? "Projet Atlas" : "Atlas"))
            attendre(f)
            #expect(!f.page.linkNotice.isHidden)
            let vue = f.page.view
            for _ in 0..<3 {
                f.window?.layoutIfNeeded(); f.window?.displayIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            let rep = try #require(vue.bitmapImageRepForCachingDisplay(in: vue.bounds))
            vue.cacheDisplay(in: vue.bounds, to: rep)
            let data = try #require(rep.representation(using: .png, properties: [:]))
            try data.write(to: root.appendingPathComponent("avis-liens-\(sombre ? "sombre" : "clair").png"))
            f.session?.close()
            f.showEmpty()
            f.page.linkNotice.hide()
        }
    }
}
