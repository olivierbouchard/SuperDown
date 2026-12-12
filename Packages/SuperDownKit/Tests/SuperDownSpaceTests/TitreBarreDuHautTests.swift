import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Le titre du fichier n'est plus dans la page, seulement dans la barre du haut (à côté de ‹ ›), où il se modifie par
/// un double-clic (décisions du propriétaire Q67 à Q69, 2026-11-10).
@MainActor @Suite struct TitreBarreDuHautTests {
    private func fenetre(_ t: SpaceTemp, page: String? = nil) -> (SpaceWindows, SpaceWindowController) {
        let f = SpaceWindows()
        f.bringToFront = { _ in }
        let c = f.open(t.space, page: page.map { t.url.appendingPathComponent($0) })
        // Affichée hors écran : la barre d'outils (et le titre) n'est construite dans la fenêtre qu'à son premier dessin.
        c.window?.setFrame(NSRect(x: 0, y: 0, width: 1100, height: 760), display: true)
        c.window?.layoutIfNeeded()
        c.window?.displayIfNeeded()
        return (f, c)
    }

    private func doubleClic(_ v: NSView) {
        let e = NSEvent.mouseEvent(with: .leftMouseDown, location: v.convert(NSPoint(x: 5, y: 5), to: nil), modifierFlags: [],
                                   timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 2, pressure: 1)!
        v.mouseDown(with: e)
    }

    /// Les champs de texte dans une vue (et ses sous-vues).
    private func champs(_ v: NSView) -> [NSTextField] {
        ((v as? NSTextField).map { [$0] } ?? []) + v.subviews.flatMap(champs)
    }

    private func touche(_ champ: NSTextField, _ selecteur: Selector) {
        let editeur = champ.currentEditor() as? NSTextView ?? NSTextView()
        _ = champ.delegate?.control?(champ, textView: editeur, doCommandBy: selecteur)
    }

    // MARK: La page

    /// Plus de titre dans la page : le texte commence sous une bande de 32 pt, où « Add icon » et « Add cover »
    /// apparaissent au survol (Q68) ; l'icône et la couverture restent au-dessus.
    @Test func plusDeTitreDansLaPage() throws {
        let t = try SpaceTemp(["Accueil.md": "# Bienvenue\n\nTexte."])
        let (f, c) = fenetre(t, page: "Accueil.md")
        defer { f.closed(c) }
        let tv = c.editor.textView
        #expect(!tv.subviews.contains { $0.accessibilityIdentifier() == "PageTitle" }, "le titre est encore dans la page")
        #expect(!tv.subviews.contains { ($0 as? NSTextField)?.stringValue == "Accueil" })
        #expect(tv.verticalInset == PageHeaderView.bandHeight && PageHeaderView.bandHeight == 32)
        let h = c.page.headerView
        #expect(h.frame.height == 32, "la zone de survol est la bande")
        for b in [h.addIconButton, h.addCoverButton] {
            #expect(!b.isHidden && b.frame.minY >= 0 && b.frame.maxY <= 32, "\(b.title) dans la bande : \(b.frame)")
        }
        #expect(t.lire("Accueil.md") == "# Bienvenue\n\nTexte.", "le fichier n'est pas réécrit")
    }

    /// Avec icône et couverture : elles restent au-dessus, le texte commence sous elles.
    @Test func iconeEtCouvertureAuDessus() throws {
        let t = try SpaceTemp(["A.md": "---\nicon: 🚀\n---\n# A", "B.md": "---\ncover: x.png\n---\n# B"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        let h = c.page.headerView
        #expect(c.editor.textView.verticalInset == h.textY)
        #expect(h.iconButton.frame.maxY <= h.textY)
        c.open(t.url.appendingPathComponent("B.md"))
        #expect(c.editor.textView.verticalInset == h.textY)
        #expect(PageHeaderView.coverHeight <= h.textY)
    }

    /// ⌘N : la page s'appelle « Untitled » (pas de renommage automatique, Q67) et le curseur va dans son texte.
    @Test func nouvellePageCurseurDansLeTexte() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        c.newPage(nil)
        #expect(c.session?.url.lastPathComponent == "Untitled.md")
        #expect(c.window?.firstResponder === c.editor.textView)
        #expect(c.editor.textView.selectedRange() == NSRange(location: 0, length: 0))
        #expect(c.titreBarre.titre.stringValue == "Untitled.md")
    }

    // MARK: La barre du haut

    /// Au repos, le titre ressemble au titre de macOS (caché) : même police, même sous-titre du Space.
    @Test func titreAuRepos() throws {
        let t = try SpaceTemp(["Accueil.md": "a", "app.py": "x"])
        let (f, c) = fenetre(t, page: "Accueil.md")
        defer { f.closed(c) }
        let w = try #require(c.window)
        #expect(w.titleVisibility == .hidden)
        #expect(w.title == "Accueil.md" && w.subtitle == t.space.name, "le titre de la fenêtre reste (menu Window, Mission Control)")
        let barre = try #require(w.toolbar)
        #expect(c.toolbarDefaultItemIdentifiers(barre).map(\.rawValue) == ["PageTitle", "RawMarkdown"])
        let item = try #require(c.toolbar(barre, itemForItemIdentifier: .init("PageTitle"), willBeInsertedIntoToolbar: true))
        // Un élément ordinaire sans la pastille du système : le titre a la sienne, séparée de ‹ › (2026-11-12).
        #expect(!item.isNavigational && !item.isBordered && item.view === c.titreBarre)
        // Le nom seul dans la pastille (Q72) ; le Space reste le sous-titre de la fenêtre (menu Window).
        let titre = c.titreBarre.titre
        #expect(titre.stringValue == "Accueil.md", "avec .md (Q197)")
        #expect(champs(c.titreBarre.pastille) == [titre], "un seul texte dans la pastille")
        #expect(titre.font == .systemFont(ofSize: 13, weight: .bold) && titre.textColor == .labelColor)
        #expect(!titre.isEditable && !titre.isBordered && !titre.drawsBackground)
        // Un autre fichier : son nom, avec l'extension.
        c.open(t.url.appendingPathComponent("app.py"))
        #expect(titre.stringValue == "app.py")
        // Plus de page : le nom du Space.
        c.showEmpty()
        #expect(titre.stringValue == t.space.name)
    }

    /// Double-clic : le titre se modifie ; Entrée renomme le fichier .md (et son dossier de sous-pages), sans rien
    /// réécrire dedans.
    @Test func doubleClicPuisEntreeRenomme() throws {
        let t = try SpaceTemp(["Projet.md": "# Projet\n", "Projet/Tâche.md": "t"])
        let (f, c) = fenetre(t, page: "Projet.md")
        defer { f.closed(c) }
        let titre = c.titreBarre.titre
        #expect(!titre.isEditable)
        doubleClic(c.titreBarre.pastille)
        #expect(titre.isEditable)
        #expect(c.window?.firstResponder === titre.currentEditor())
        #expect(titre.currentEditor()?.selectedRange == NSRange(location: 0, length: 6), "le nom sans .md est choisi (Q197)")
        titre.stringValue = "Plan"
        touche(titre, #selector(NSResponder.insertNewline(_:)))
        #expect(!titre.isEditable)
        #expect(t.existe("Plan.md") && !t.existe("Projet.md"))
        #expect(t.existe("Plan/Tâche.md") && !t.existe("Projet"), "le dossier des sous-pages suit")
        #expect(t.lire("Plan.md") == "# Projet\n", "contenu intact")
        #expect(c.session?.url.lastPathComponent == "Plan.md")
        #expect(titre.stringValue == "Plan.md" && c.window?.title == "Plan.md")
        #expect(c.sidebar.currentPage?.lastPathComponent == "Plan.md")
        #expect(c.window?.firstResponder === c.editor.textView, "le clavier revient à la page")
    }

    /// Le texte tapé et pas encore enregistré part avec la page renommée, ses liens d'images réécrits : la page est
    /// enregistrée avant le renommage (comme l'ancien titre dans la page).
    @Test func texteNonEnregistreGardeAuRenommage() throws {
        let t = try SpaceTemp(["Voyage.md": "Intro\n\n![](Voyage/a.png)\n", "Voyage/a.png": "x"])
        let (f, c) = fenetre(t, page: "Voyage.md")
        defer { f.closed(c) }
        c.editor.textView.setSelectedRange(NSRange(location: 0, length: 0))
        c.editor.textView.insertText("Tapé. ", replacementRange: NSRange(location: 0, length: 0))
        #expect(c.renameFromTitle("Été"))
        #expect(t.lire("Été.md") == "Tapé. Intro\n\n![](Été/a.png)\n", "dans le fichier tout de suite")
    }

    /// Échap annule : rien n'est renommé, le titre revient.
    @Test func echapAnnule() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        let titre = c.titreBarre.titre
        doubleClic(c.titreBarre.pastille)
        titre.stringValue = "Autre"
        touche(titre, #selector(NSResponder.cancelOperation(_:)))
        #expect(!titre.isEditable && titre.stringValue == "A.md")
        #expect(t.existe("A.md") && !t.existe("Autre.md"))
    }

    /// Mêmes règles que la barre latérale : un nom déjà pris est refusé (bip), le titre revient, rien ne bouge.
    @Test func nomRefuseCommeDansLaBarre() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        let titre = c.titreBarre.titre
        doubleClic(c.titreBarre.pastille)
        titre.stringValue = "B"
        touche(titre, #selector(NSResponder.insertNewline(_:)))
        #expect(t.lire("A.md") == "a" && t.lire("B.md") == "b")
        #expect(titre.stringValue == "A.md" && !titre.isEditable)
        #expect(c.session?.url.lastPathComponent == "A.md")
    }

    /// Un autre fichier : seul le nom est choisi, l'extension reste (comme dans la barre latérale).
    @Test func autreFichierExtensionGardee() throws {
        let t = try SpaceTemp(["app.py": "x"])
        let (f, c) = fenetre(t, page: "app.py")
        defer { f.closed(c) }
        let titre = c.titreBarre.titre
        doubleClic(c.titreBarre.pastille)
        #expect(titre.currentEditor()?.selectedRange == NSRange(location: 0, length: 3))
        titre.stringValue = "outil.py"
        touche(titre, #selector(NSResponder.insertNewline(_:)))
        #expect(t.existe("outil.py") && !t.existe("app.py") && t.lire("outil.py") == "x")
    }

    /// Un simple clic ne modifie rien ; sans page ouverte, le double-clic ne fait rien.
    @Test func simpleClicEtSansPage() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let (f, c) = fenetre(t)
        defer { f.closed(c) }
        let titre = c.titreBarre.titre
        c.showEmpty()
        doubleClic(c.titreBarre.pastille)
        #expect(!titre.isEditable)
        c.open(t.url.appendingPathComponent("A.md"))
        let e = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        c.titreBarre.pastille.mouseDown(with: e)
        #expect(!titre.isEditable, "un simple clic déplace la fenêtre (à l'écran), il ne modifie pas")
        // Au repos, la pastille entière reçoit les clics (le champ ne prend pas le double-clic pour lui).
        let milieu = NSPoint(x: c.titreBarre.pastille.bounds.midX, y: c.titreBarre.pastille.bounds.midY)
        #expect(c.titreBarre.pastille.hitTest(c.titreBarre.pastille.convert(milieu, to: c.titreBarre.pastille.superview)) === c.titreBarre.pastille)
    }
}
