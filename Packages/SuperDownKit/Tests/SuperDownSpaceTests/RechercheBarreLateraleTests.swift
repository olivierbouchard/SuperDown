import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// La recherche dans tout le Space depuis le champ de la barre latérale (issue #15) : les résultats remplacent
/// l'arborescence pendant la recherche, puis elle revient telle qu'elle était.
@MainActor @Suite(.serialized) struct RechercheBarreLateraleTests {
    /// Les lignes de la liste des résultats : une page (« (nom) » si seul son nom correspond), « numéro: extrait » pour
    /// une ligne trouvée, « (texte) » pour une note.
    func resultats(_ t: SpaceTemp) -> [String] {
        t.fenetre.sidebar.search.rows.map {
            switch $0 {
            case .page(_, let title, let byNameOnly): title + (byNameOnly ? " (nom)" : "")
            case .hit(_, let h): "\(h.line): \(h.excerpt)"
            case .note(let n): "(\(n))"
            }
        }
    }

    /// Tape `texte` dans le champ et attend la fin de la recherche.
    func chercher(_ t: SpaceTemp, _ texte: String) {
        let s = t.fenetre.sidebar.search
        s.field.stringValue = texte
        s.fieldChanged(s.field)
        s.searchNow()
        let fin = Date().addingTimeInterval(5)
        while !s.finished, Date() < fin { t.attendre(0.02) }
    }

    func touche(_ t: SpaceTemp, _ selecteur: Selector) {
        let s = t.fenetre.sidebar.search
        _ = s.control(s.field, textView: NSTextView(), doCommandBy: selecteur)
    }

    @Test func lesResultatsRemplacentLArborescencePuisElleRevientTelleQuElleEtait() throws {
        let t = try SpaceTemp(["Projet.md": "p", "Projet/Tâche.md": "Une tâche\nAcheter du chocolat\n", "Autre.md": "Chocolat noir\n",
                               "Vide.md": "rien\n"])
        let o = t.fenetre.sidebar.outline
        o.expandItem(t.element("Projet"))
        t.fenetre.open(t.url.appendingPathComponent("Projet/Tâche.md"))
        let avant = t.lignes
        let choisie = o.selectedRow
        #expect(avant.contains("  Tâche") && choisie >= 0)

        chercher(t, "chocolat")
        let s = t.fenetre.sidebar.search
        #expect(o.enclosingScrollView?.isHidden == true)
        #expect(s.resultsView.isHidden == false)
        #expect(resultats(t) == ["Autre", "1: Chocolat noir", "Tâche", "2: Acheter du chocolat"])
        // L'arborescence n'est pas touchée pendant la recherche.
        #expect(t.lignes == avant)

        // Échap : le champ se vide, l'arborescence revient avec ses dossiers dépliés et sa sélection.
        touche(t, #selector(NSResponder.cancelOperation(_:)))
        #expect(s.field.stringValue.isEmpty)
        #expect(s.rows.isEmpty)
        #expect(s.resultsView.isHidden)
        #expect(o.enclosingScrollView?.isHidden == false)
        #expect(t.lignes == avant)
        #expect(o.selectedRow == choisie)

        // Champ vidé à la main : pareil.
        chercher(t, "chocolat")
        chercher(t, "  ")
        #expect(s.resultsView.isHidden && o.enclosingScrollView?.isHidden == false && s.rows.isEmpty)
    }

    @Test func entreeOuvreLaPageALaLigneTrouvee() throws {
        let t = try SpaceTemp(["Notes.md": "Ligne un\nDeux\nLe chocolat ici\nEt du CHOCOLAT là\n", "Autre.md": "a\n"])
        t.fenetre.open(t.url.appendingPathComponent("Autre.md"))
        chercher(t, "chocolat")
        let s = t.fenetre.sidebar.search
        #expect(resultats(t) == ["Notes", "3: Le chocolat ici", "4: Et du CHOCOLAT là"])
        // La première ligne trouvée est choisie ; Entrée l'ouvre, le mot trouvé sélectionné.
        touche(t, #selector(NSResponder.insertNewline(_:)))
        #expect(t.fenetre.session?.url.lastPathComponent == "Notes.md")
        #expect(t.fenetre.editor.textView.selectedRange() == NSRange(location: 17, length: 8))
        // Les résultats restent : ↓ puis Entrée va à la ligne suivante de la page déjà ouverte.
        #expect(!s.resultsView.isHidden)
        touche(t, #selector(NSResponder.moveDown(_:)))
        touche(t, #selector(NSResponder.insertNewline(_:)))
        #expect(t.fenetre.editor.textView.selectedRange() == NSRange(location: 36, length: 8))
        // La page n'a pas été réécrite.
        #expect(t.lire("Notes.md") == "Ligne un\nDeux\nLe chocolat ici\nEt du CHOCOLAT là\n")
    }

    @Test func lesFlechesNeChoisissentQueDesLignesTrouvees() throws {
        let t = try SpaceTemp(["A.md": "mot\n", "B.md": "x\nmot\n"])
        chercher(t, "mot")
        let s = t.fenetre.sidebar.search
        #expect(resultats(t) == ["A", "1: mot", "B", "2: mot"])
        #expect(s.table.selectedRow == 1)
        touche(t, #selector(NSResponder.moveDown(_:)))
        #expect(s.table.selectedRow == 3)
        touche(t, #selector(NSResponder.moveDown(_:)))
        #expect(s.table.selectedRow == 3)
        touche(t, #selector(NSResponder.moveUp(_:)))
        #expect(s.table.selectedRow == 1)
        #expect(!s.tableView(s.table, shouldSelectRow: 0))
    }

    @Test func aucunResultatEtLimiteSontDits() throws {
        let t = try SpaceTemp(["A.md": "abc\n"])
        chercher(t, "introuvable")
        #expect(resultats(t) == ["(No results)"])
        #expect(!t.fenetre.sidebar.search.tableView(t.fenetre.sidebar.search.table, shouldSelectRow: 0))
    }

    /// Une recherche remplacée par une autre ne rend plus rien : ses lignes ne se mêlent pas aux nouvelles.
    @Test func lesResultatsDUneRechercheRemplaceeSontIgnores() throws {
        let t = try SpaceTemp(["A.md": "alpha\n", "B.md": "beta\n"])
        chercher(t, "beta")
        let s = t.fenetre.sidebar.search
        let ancienne = s.generation - 1
        s.add(generation: ancienne, url: t.url.appendingPathComponent("A.md"), hits: SpaceSearch.hits(in: "alpha", query: "alpha"))
        s.finish(generation: ancienne, truncated: true)
        #expect(resultats(t) == ["B", "1: beta"])
    }

    @Test func changerDeSpaceTermineLaRecherche() throws {
        let t = try SpaceTemp(["A.md": "mot\n"])
        let autre = try SpaceTemp(["B.md": "mot\n"])
        chercher(t, "mot")
        t.fenetre.sidebar.setSpace(autre.space)
        let s = t.fenetre.sidebar.search
        #expect(s.field.stringValue.isEmpty && s.rows.isEmpty && s.resultsView.isHidden)
        #expect(t.fenetre.sidebar.outline.enclosingScrollView?.isHidden == false)
    }

    /// Une page trouvée seulement par son nom s'affiche sans ligne dessous ; les flèches la choisissent et Entrée l'ouvre.
    /// Un clic sur le nom d'une page ouvre la page en haut.
    @Test func unePageTrouveeParSonNomSAfficheSansLigneEtSOuvre() throws {
        let t = try SpaceTemp(["Chocolat noir.md": "rien\n", "Recette.md": "Titre\ndu chocolat\n", "Autre.md": "a\n"])
        t.fenetre.open(t.url.appendingPathComponent("Autre.md"))
        chercher(t, "chocolat")
        let s = t.fenetre.sidebar.search
        #expect(resultats(t) == ["Chocolat noir (nom)", "Recette", "2: du chocolat"])
        #expect(s.table.selectedRow == 0)
        #expect(!s.tableView(s.table, shouldSelectRow: 1))
        touche(t, #selector(NSResponder.insertNewline(_:)))
        #expect(t.fenetre.session?.url.lastPathComponent == "Chocolat noir.md")
        #expect(t.fenetre.editor.textView.selectedRange() == NSRange(location: 0, length: 0))
        touche(t, #selector(NSResponder.moveDown(_:)))
        #expect(s.table.selectedRow == 2)
        touche(t, #selector(NSResponder.moveUp(_:)))
        #expect(s.table.selectedRow == 0)

        s.open(row: 1, newTab: false)
        #expect(t.fenetre.session?.url.lastPathComponent == "Recette.md")
        #expect(t.fenetre.editor.textView.selectedRange() == NSRange(location: 0, length: 0))
    }

    /// ⇧⌥⌘F (« Search in Space ») : le curseur va dans le champ (la carte latérale est toujours ouverte).
    @Test func chercherDansLeSpaceMetLeCurseurDansLeChamp() throws {
        let t = try SpaceTemp(["A.md": "a\n"])
        t.fenetre.searchInSpace(nil)
        #expect(t.fenetre.sidebar.search.field.currentEditor() != nil)
        #expect(t.fenetre.validateMenuItem(NSMenuItem(title: "", action: #selector(SpaceWindowController.searchInSpace(_:)), keyEquivalent: "")))
    }

    /// L'extrait laisse toujours voir le mot trouvé, quelle que soit la largeur de la colonne (défaut vu à l'écran : dans
    /// une barre de 450 px, « Mot commun recherche : flocon. » montrait « Mot commun recherche : », la ligne passait à
    /// la ligne et la suite était cachée).
    @Test func lExtraitLaisseVoirLeMotDansUneColonneEtroite() throws {
        let longue = "Une très longue ligne de texte qui parle de beaucoup de choses avant le mot flocon et encore après lui"
        let hit = try #require(SpaceSearch.hits(in: longue as NSString, query: "flocon").first)
        let courte = try #require(SpaceSearch.hits(in: "Mot commun recherche : flocon.", query: "flocon").first)
        let emojis = try #require(SpaceSearch.hits(in: (String(repeating: "👍🏽", count: 12) + "flocon") as NSString, query: "flocon").first)
        for (h, largeur) in [(hit, 140.0), (hit, 220.0), (hit, 400.0), (courte, 120.0), (courte, 400.0), (emojis, 120.0), (emojis, 150.0)] {
            let cellule = SearchHitCell(hit: h)
            cellule.frame = NSRect(x: 0, y: 0, width: largeur, height: 22)
            cellule.layoutSubtreeIfNeeded()
            let texte = cellule.label.attributedStringValue
            let visible = cellule.label.bounds.width - SearchHitCell.textInset
            // Une seule ligne, coupée à la fin.
            #expect(cellule.label.usesSingleLineMode && cellule.label.cell?.lineBreakMode == .byTruncatingTail)
            let style = texte.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
            #expect(style?.lineBreakMode == .byTruncatingTail)
            // Le mot trouvé est en entier dans l'extrait affiché, en gras, et tient dans la largeur.
            let mot = cellule.shownHighlight
            #expect((texte.string as NSString).substring(with: mot) == "flocon", "\(largeur)")
            let jusquAuMot = texte.attributedSubstring(from: NSRange(location: 0, length: NSMaxRange(mot))).size().width
            #expect(jusquAuMot <= visible, "\(largeur) : \(texte.string)")
        }
        // Assez de place : tout l'extrait, sans « … ».
        let large = SearchHitCell(hit: courte)
        large.frame = NSRect(x: 0, y: 0, width: 400, height: 22)
        large.layoutSubtreeIfNeeded()
        #expect(large.label.attributedStringValue.string == "\(courte.line)  Mot commun recherche : flocon.")
    }

    /// La liste des résultats ne prend jamais le focus (défaut vu à l'écran : après un clic sur un résultat, la liste
    /// reprenait le focus à la fin du clic, le mot trouvé restait sélectionné en gris dans la page et Échap, arrivé à la
    /// liste, ne faisait rien). Le clavier reste au champ ou va à la page. (Que le focus aille bien à la page ne se voit
    /// qu'à l'écran : une fenêtre jamais affichée ne le donne pas à la zone de texte. Prouvé sur le second Mac.)
    @Test func laListeDesResultatsNePrendPasLeFocus() throws {
        let t = try SpaceTemp(["Notes.md": "Ligne\nLe chocolat ici\n"])
        let fenetre = try #require(t.fenetre.window)
        chercher(t, "chocolat")
        let s = t.fenetre.sidebar.search
        _ = fenetre.makeFirstResponder(s.table)
        #expect(fenetre.firstResponder !== s.table)
        // Un résultat ouvert (comme d'un clic) : le mot est sélectionné dans la page, et la liste refuse toujours le focus.
        s.open(row: 1, newTab: false)
        #expect(t.fenetre.editor.textView.selectedRange() == NSRange(location: 9, length: 8))
        _ = fenetre.makeFirstResponder(s.table)
        #expect(fenetre.firstResponder !== s.table)
    }

    /// Échap dans la page ferme aussi la recherche de la barre (Q17), seulement quand la page n'a rien d'autre à annuler
    /// (menu « / », glisser ⋮⋮, bulle, frappe composée) : l'arborescence revient, rien d'autre ne change dans la page.
    @Test func echapDansLaPageFermeLaRechercheSiLaPageNARienAAnnuler() throws {
        let t = try SpaceTemp(["Notes.md": "Ligne\nLe chocolat ici\n\n"])
        let s = t.fenetre.sidebar.search
        let o = t.fenetre.sidebar.outline
        chercher(t, "chocolat")
        s.open(row: 1, newTab: false)
        let e = t.fenetre.editor
        let echap = #selector(NSResponder.cancelOperation(_:))

        // Menu « / » ouvert : Échap ne ferme que le menu.
        e.textView.setSelectedRange(NSRange(location: 22, length: 0))
        for c in ["/", "h"] { e.textView.insertText(c, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        #expect(e.slash != nil)
        e.textView.doCommand(by: echap)
        #expect(e.slash == nil)
        #expect(s.isActive && !s.resultsView.isHidden)

        // Frappe composée en cours (accent mort) : Échap est à elle.
        e.textView.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: e.textView.selectedRange())
        #expect(!e.textView(e.textView, doCommandBy: echap))
        #expect(s.isActive)
        e.textView.unmarkText()

        // Plus rien à annuler : Échap ferme la recherche, l'arborescence revient, la page garde sa sélection.
        let texte = e.text
        let selection = e.textView.selectedRange()
        #expect(e.textView(e.textView, doCommandBy: echap))
        #expect(!s.isActive && s.rows.isEmpty && s.resultsView.isHidden && s.field.stringValue.isEmpty)
        #expect(o.enclosingScrollView?.isHidden == false)
        #expect(e.text == texte && e.textView.selectedRange() == selection)
        // Sans recherche : Échap reste à l'éditeur (comportement d'avant).
        #expect(!e.textView(e.textView, doCommandBy: echap))
    }
    /// Constat du propriétaire (2026-12-08, Q191) : dans son Space `~/Documents/Code` (des centaines de milliers de
    /// fichiers de dépendances et de compilation), « aucun résultat ». La recherche listait tout le Space avant de lire
    /// une page : la liste restait vide pendant tout le parcours (27 s mesurées sur ce Space). Une page trouvée
    /// s'affiche désormais pendant que le parcours continue.
    @Test func unePageTrouveeSAfficheAvantLaFinDuParcoursDUnGrosSpace() throws {
        let t = try SpaceTemp(["0 Notes.md": "le mot cherché\n", "z.md": "un autre mot\n"])
        let fm = FileManager.default
        for d in 0..<40 {
            let dossier = t.url.appendingPathComponent("Archives/paquet\(d)/lib")
            try fm.createDirectory(at: dossier, withIntermediateDirectories: true)
            for f in 0..<500 { fm.createFile(atPath: dossier.appendingPathComponent("f\(f).js").path, contents: nil) }
        }
        let s = t.fenetre.sidebar.search
        s.field.stringValue = "mot"
        s.fieldChanged(s.field)
        s.searchNow()
        var vuAvantLaFin = false
        let fin = Date().addingTimeInterval(30)
        while !s.finished, Date() < fin {
            t.attendre(0.005)
            if !s.finished, s.rows.contains(where: { if case .hit = $0 { true } else { false } }) { vuAvantLaFin = true }
        }
        #expect(vuAvantLaFin)
        #expect(resultats(t) == ["0 Notes", "1: le mot cherché", "z", "1: un autre mot"])
    }
}
