import AppKit
import PDFKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// La section « Linked from (n) » sous la page ouverte d'un Space (Q143), dans une vraie fenêtre jamais affichée :
/// calculée hors du fil principal à l'ouverture et au retour au premier plan, cachée sans lien entrant, jamais dans
/// le texte (ni enregistrée, ni imprimée, ni sélectionnée).
@MainActor @Suite(.serialized) struct LiensEntrantsSpaceTests {
    static let texteCible = "# Cible\r\n\r\nLe texte de la cible.\r\n"
    static let texteA = "# A\n\nUne ligne témoin vers [[Cible|la cible]] ici.\n"
    static let texteB = "# B\n\n- Voir [ce lien](../Cible.md#cible)\n"

    func espace() throws -> SpaceTemp {
        try SpaceTemp(["Cible.md": Self.texteCible, "A.md": Self.texteA, "dossier/B.md": Self.texteB, "Seule.md": "# Seule\n"])
    }

    /// Attend la fin du calcul des liens entrants.
    func attendre(_ f: SpaceWindowController) {
        let fin = Date().addingTimeInterval(5)
        while f.page.backlinks.isBusy, Date() < fin { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        f.window?.layoutIfNeeded()
    }

    func ouvrir(_ t: SpaceTemp, _ chemin: String) -> SpaceWindowController {
        let f = t.fenetre
        f.window?.setFrame(NSRect(x: 0, y: 0, width: 1000, height: 700), display: false)
        f.open(t.url.appendingPathComponent(chemin))
        attendre(f)
        return f
    }

    @Test func laSectionListeLesPagesQuiPointentVersLaPage() throws {
        let t = try espace()
        let f = ouvrir(t, "Cible.md")
        let b = f.page.backlinks
        #expect(b.links.map { $0.page.lastPathComponent } == ["A.md", "B.md"])
        #expect(!b.view.isHidden)
        #expect(b.view.title.stringValue == "Linked from (2)")
        #expect(b.view.rows.map(\.name.stringValue) == ["A", "B"])
        #expect(b.view.rows.map(\.folder.stringValue) == ["", "dossier"])
        #expect(b.view.rows.map(\.excerpt.stringValue) == ["Une ligne témoin vers la cible ici.", "Voir ce lien"])
        // Sous le texte, dans le défilement, sans le recouvrir ; la vue de texte s'allonge d'autant.
        let tv = f.editor.textView
        #expect(b.view.superview === tv)
        let finDuTexte = tv.textContainerOrigin.y + (tv.textLayoutManager?.usageBoundsForTextContainer.maxY ?? 0)
        #expect(b.view.frame.minY >= finDuTexte)
        #expect(tv.frame.height >= b.view.frame.maxY)
        #expect(tv.bottomAccessoryHeight == b.view.frame.height)
        #expect(tv.textContainerOrigin.y == tv.verticalInset, "le haut du texte ne bouge pas")
        f.session?.close()
    }

    @Test func lesNomsNeSontPasTronques() throws {
        let v = BacklinksView(frame: NSRect(x: 0, y: 0, width: 640, height: 300))
        let racine = URL(fileURLWithPath: "/espace")
        v.show(["Bilan annuel", "Budget", "Réunion du lundi"].map {
            Backlink(page: racine.appendingPathComponent("Réunions/\($0).md"), range: NSRange(), line: 0, excerpt: "x")
        }, roots: [racine])
        v.frame.size.height = v.contentHeight
        v.layoutSubtreeIfNeeded()
        for r in v.rows {
            #expect(r.name.frame.width >= ceil(r.name.attributedStringValue.size().width), "nom entier : \(r.name.stringValue)")
            #expect(r.folder.frame.minX >= r.name.frame.maxX, "le dossier après le nom")
            #expect(r.folder.stringValue == "Réunions")
        }
    }

    @Test func sansLienEntrantRienNEstMontre() throws {
        let t = try espace()
        let f = ouvrir(t, "Seule.md")
        #expect(f.page.backlinks.links.isEmpty)
        #expect(f.page.backlinks.view.isHidden)
        #expect(f.editor.textView.bottomAccessoryHeight == 0)
        f.session?.close()
    }

    @Test func changerDePageOublieLaListeAussitot() throws {
        let t = try espace()
        let f = ouvrir(t, "Cible.md")
        #expect(!f.page.backlinks.view.isHidden)
        f.open(t.url.appendingPathComponent("Seule.md"))
        #expect(f.page.backlinks.view.isHidden, "pas la liste de la page d'avant, même un instant")
        attendre(f)
        #expect(f.page.backlinks.view.isHidden)
        f.showEmpty()
        #expect(f.page.backlinks.view.isHidden)
        #expect(f.editor.textView.bottomAccessoryHeight == 0)
    }

    @Test func unClicOuvreLaPageALaLigneDuLien() throws {
        let t = try espace()
        let f = ouvrir(t, "Cible.md")
        let rang = try #require(f.page.backlinks.view.rows.last)
        rang.activate()
        let b = t.url.appendingPathComponent("dossier/B.md").standardizedFileURL
        #expect(f.session?.url.standardizedFileURL == b)
        #expect(f.editor.textView.selectedRange() == (Self.texteB as NSString).range(of: "ce lien"))
        attendre(f)
        #expect(f.page.backlinks.view.isHidden, "B n'a pas de lien entrant")
        f.session?.close()
    }

    @Test func recalculeAuRetourAuPremierPlanPasAChaqueFrappe() throws {
        let t = try espace()
        let f = ouvrir(t, "Cible.md")
        let avant = f.page.backlinks.started
        f.editor.textView.setSelectedRange(NSRange(location: 2, length: 0))
        f.editor.textView.insertText("x", replacementRange: f.editor.textView.selectedRange())
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        #expect(f.page.backlinks.started == avant, "rien à la frappe")
        try Data("[[cible]]\n".utf8).write(to: t.url.appendingPathComponent("C.md"))
        f.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: f.window))
        attendre(f)
        #expect(f.page.backlinks.started == avant + 1)
        #expect(f.page.backlinks.links.map { $0.page.lastPathComponent } == ["A.md", "B.md", "C.md"])
        #expect(f.page.backlinks.view.title.stringValue == "Linked from (3)")
        f.session?.close()
    }

    @Test func laPageOuverteEtEnregistreeResteIdentiqueOctetPourOctet() throws {
        let t = try espace()
        let cible = t.url.appendingPathComponent("Cible.md")
        let avant = try Data(contentsOf: cible)
        let date = try FileManager.default.attributesOfItem(atPath: cible.path)[.modificationDate] as? Date
        let f = ouvrir(t, "Cible.md")
        #expect(!f.page.backlinks.view.isHidden)
        #expect(f.editor.textView.string == Self.texteCible, "la section n'est pas dans le texte")
        f.editor.textView.selectAll(nil)
        let choisi = (f.editor.textView.string as NSString).substring(with: f.editor.textView.selectedRange())
        #expect(!choisi.contains("Linked from") && !choisi.contains("témoin"), "pas sélectionnable avec le texte")
        f.session?.save()
        f.session?.close()
        #expect(try Data(contentsOf: cible) == avant, "identique octet pour octet")
        #expect(try FileManager.default.attributesOfItem(atPath: cible.path)[.modificationDate] as? Date == date, "pas même réécrit")
    }

    @Test func lImpressionNeMontrePasLaSection() throws {
        let t = try espace()
        let f = ouvrir(t, "Cible.md")
        #expect(!f.page.backlinks.view.isHidden)
        let pdf = t.url.appendingPathComponent("Cible.pdf")
        #expect(f.exportPDF(to: pdf, showsProgress: false))
        let texte = try #require(PDFDocument(url: pdf)?.string)
        #expect(texte.contains("Le texte de la cible"))
        #expect(!texte.contains("Linked from") && !texte.contains("témoin") && !texte.contains("dossier"))
        f.session?.close()
    }
    @Test func pageLongueLaSectionVientApresLaDerniereLigne() throws {
        let long = "# Cible\n\n" + (1...150).map { "Ligne \($0) du texte de la cible." }.joined(separator: "\n\n") + "\n"
        let t = try SpaceTemp(["Cible.md": long, "A.md": Self.texteA])
        let f = ouvrir(t, "Cible.md")
        let tv = f.editor.textView
        let v = f.page.backlinks.view
        #expect(!v.isHidden)
        // Le bas du document : la section est sous la dernière ligne, et la vue de texte s'est allongée pour elle.
        tv.scrollToEndOfDocument(nil)
        f.window?.layoutIfNeeded()
        let fin = tv.textContainerOrigin.y + (tv.textLayoutManager?.usageBoundsForTextContainer.maxY ?? 0)
        #expect(fin > 2000, "page longue : \(fin)")
        #expect(v.frame.minY >= fin - 0.5 && v.frame.minY <= fin + 0.5, "juste sous le texte : \(v.frame.minY) / \(fin)")
        #expect(tv.frame.height >= v.frame.maxY + tv.verticalInset - 0.5, "place gardée : \(tv.frame.height) / \(v.frame.maxY)")
        #expect(tv.textContainerOrigin.y == tv.verticalInset)
        f.session?.close()
    }

    /// Rendus hors écran, clair et sombre : `SUPERDOWN_RENDUS_LIENS_ENTRANTS=<dossier> swift test --filter rendus`.
    @Test func rendusHorsEcran() throws {
        guard let dossier = ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS_LIENS_ENTRANTS"] else { return }
        let root = URL(fileURLWithPath: dossier, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let t = try SpaceTemp([
            "Projet Atlas.md": "# Projet Atlas\n\nLe projet qui relie les autres notes.\n\n## Objectifs\n\n- Rassembler les comptes rendus\n- Suivre le budget\n",
            "Réunions/Réunion du lundi.md": "# Réunion du lundi\n\n- Point d'avancement sur [[Projet Atlas]] : le planning tient.\n",
            "Réunions/2026/Bilan annuel.md": "# Bilan\n\nUne très longue ligne qui parle de beaucoup de choses avant d'arriver enfin au lien vers [le projet](../../Projet%20Atlas.md#objectifs), puis qui continue encore longtemps après pour montrer que l'extrait est coupé proprement.\n",
            "Budget.md": "# Budget\n\n> Les dépenses de [[projet atlas|l'Atlas]] sont **en baisse**.\n",
        ])
        for sombre in [false, true] {
            let f = t.fenetre
            f.window?.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
            f.window?.setFrame(NSRect(x: 0, y: 0, width: 1000, height: 640), display: false)
            f.open(t.url.appendingPathComponent("Projet Atlas.md"))
            attendre(f)
            #expect(f.page.backlinks.links.count == 3)
            let scroll = f.editor.scrollView
            for _ in 0..<3 {
                f.window?.layoutIfNeeded(); f.window?.displayIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            let rep = try #require(scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds))
            scroll.cacheDisplay(in: scroll.bounds, to: rep)
            let data = try #require(rep.representation(using: .png, properties: [:]))
            try data.write(to: root.appendingPathComponent("liens-entrants-\(sombre ? "sombre" : "clair").png"))
            f.session?.close()
            f.showEmpty()
        }
    }
}
