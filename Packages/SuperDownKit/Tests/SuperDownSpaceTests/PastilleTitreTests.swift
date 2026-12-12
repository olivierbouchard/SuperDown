import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Le titre de la barre du haut dans sa propre pastille de verre, séparée de celle de ‹ ›, au-dessus de la colonne de
/// l'éditeur (le fichier), et plus tronqué pour un nom normal (demande du propriétaire, 2026-11-12).
@MainActor @Suite(.serialized) struct PastilleTitreTests {
    /// Une fenêtre de Space dessinée hors écran (la barre d'outils n'est construite qu'au premier dessin), avec ses
    /// propres préférences (la largeur de la carte latérale y est retenue).
    private func fenetre(_ t: SpaceTemp, page: String, largeur: CGFloat = 1100) -> SpaceWindowController {
        let c = SpaceWindowController(space: t.space, theme: EditorTheme(), preferences: AppDefaults.temporary())
        c.open(t.url.appendingPathComponent(page))
        dessine(c, largeur: largeur)
        return c
    }

    private func dessine(_ c: SpaceWindowController, largeur: CGFloat = 1100) {
        c.window?.setFrame(NSRect(x: 0, y: 0, width: largeur, height: 760), display: true)
        for _ in 0..<3 {
            c.window?.layoutIfNeeded(); c.window?.displayIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
    }

    private func dansLaFenetre(_ v: NSView) -> NSRect { v.convert(v.bounds, to: nil) }

    /// Les pastilles de verre que macOS dessine dans la barre d'outils.
    private func pastillesDuSysteme(_ c: SpaceWindowController) -> [NSView] {
        func tous(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(tous) }
        return tous(c.window!.contentView!.superview!).filter { String(describing: type(of: $0)) == "NSToolbarPlatterView" }
    }

    private func colonne(_ c: SpaceWindowController) -> NSRect {
        dansLaFenetre((c.window!.contentViewController as! BarreEnCartesController).cartePage)
    }

    @Test func pastilleSepareeDeLaNavigation() throws {
        let t = try SpaceTemp(["carnetperso-notes-de-reunion.md": "# x"])
        let c = fenetre(t, page: "carnetperso-notes-de-reunion.md")
        let p = c.titreBarre.pastille
        // Aucune pastille du système ne contient le titre ; la nôtre est du même verre, de la même hauteur.
        let systeme = pastillesDuSysteme(c)
        #expect(!systeme.contains { c.titreBarre.isDescendant(of: $0) }, "le titre est dans la pastille de ‹ ›")
        #expect(c.titreBarre.verre.cornerRadius == 18)
        // ‹ › ont leur pastille à elles (2026-11-13), juste avant celle du titre.
        let nav = c.titreBarre.navigation
        #expect(dansLaFenetre(p).height == dansLaFenetre(nav).height)
        #expect(abs(dansLaFenetre(p).midY - dansLaFenetre(nav).midY) <= 0.5)
        #expect(dansLaFenetre(p).minX >= dansLaFenetre(nav).maxX + 8, "séparée de la pastille ‹ ›")
    }

    /// ‹ › (et la pastille du titre juste après) au-dessus de la colonne de l'éditeur (le bord gauche de la carte de la page), même quand la carte latérale
    /// change de largeur ou la fenêtre de taille.
    @Test func auDessusDeLaColonneDeLEditeur() throws {
        let t = try SpaceTemp(["Accueil.md": "# x"])
        let c = fenetre(t, page: "Accueil.md")
        #expect(abs(dansLaFenetre(c.titreBarre.navigation).minX - colonne(c).minX) <= 1)
        // La carte latérale s'élargit (glisser de l'espace entre les cartes) : la pastille suit.
        let b = try #require(c.window?.contentViewController as? BarreEnCartesController)
        let x = b.poignee.convert(NSPoint(x: b.poignee.bounds.midX, y: 0), to: nil).x
        for (type, dx) in [(NSEvent.EventType.leftMouseDown, 0.0), (.leftMouseDragged, 80), (.leftMouseUp, 80)] {
            let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: x + dx, y: 300), modifierFlags: [], timestamp: 0,
                                       windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: b.poignee.mouseDown(with: e)
            case .leftMouseDragged: b.poignee.mouseDragged(with: e)
            default: b.poignee.mouseUp(with: e)
            }
        }
        dessine(c)
        #expect(colonne(c).minX == 324)
        #expect(abs(dansLaFenetre(c.titreBarre.navigation).minX - colonne(c).minX) <= 1)
        // Fenêtre plus étroite : toujours au-dessus de la colonne.
        dessine(c, largeur: 800)
        #expect(abs(dansLaFenetre(c.titreBarre.navigation).minX - colonne(c).minX) <= 1)
    }

    /// Un nom normal n'est pas tronqué, même sous un nom de Space court (le cas du propriétaire : « Notes »).
    @Test(arguments: [false, true]) func nomNormalEntier(spaceCourt: Bool) throws {
        let t = try SpaceTemp(["carnetperso-notes-de-reunion.md": "# x"])
        if spaceCourt { try t.space.rename("Notes") }
        let c = fenetre(t, page: "carnetperso-notes-de-reunion.md")
        let titre = c.titreBarre.titre
        #expect(titre.stringValue == "carnetperso-notes-de-reunion.md")
        #expect(titre.frame.width >= titre.intrinsicContentSize.width - 0.5, "le nom est coupé : \(titre.frame.width) < \(titre.intrinsicContentSize.width)")
        #expect(dansLaFenetre(titre).maxX <= dansLaFenetre(c.titreBarre.pastille).maxX)
    }

    /// Un nom très long finit par « … », sans passer sous le bouton de droite ni sortir de la colonne.
    @Test func nomTresLongFinitParDesPoints() throws {
        let nom = String(repeating: "un nom de fichier vraiment très long ", count: 5).trimmingCharacters(in: .whitespaces)
        let t = try SpaceTemp(["\(nom).md": "# x"])
        let c = fenetre(t, page: "\(nom).md")
        let titre = c.titreBarre.titre
        #expect(titre.stringValue == nom + ".md")
        #expect(titre.lineBreakMode == .byTruncatingTail)
        #expect(titre.frame.width < titre.intrinsicContentSize.width, "le nom très long devrait être coupé")
        let p = dansLaFenetre(c.titreBarre.pastille)
        #expect(p.maxX <= colonne(c).maxX)
        let droite = try #require(pastillesDuSysteme(c).max { dansLaFenetre($0).minX < dansLaFenetre($1).minX })
        #expect(p.maxX <= dansLaFenetre(droite).minX - 8, "la pastille passe sous le bouton de droite")
        // Le bouton de l'éditeur brut reste dans la barre (pas renvoyé dans le menu « >> »).
        let visibles = c.window?.toolbar?.visibleItems?.map(\.itemIdentifier.rawValue) ?? []
        #expect(visibles.contains("RawMarkdown"), "bouton de droite caché : \(visibles)")
        // Toute la place libre jusqu'au bouton + des onglets (Q190 ; avant lui, le bouton de droite) est prise avant de
        // couper (2026-11-12 : « on a de la place ») ; le + reste au bout, dans la barre.
        let plus = dansLaFenetre(c.titreBarre.plus)
        #expect(p.maxX >= plus.minX - TitreBarre.ecartPlus - 1, "la pastille s'arrête avant la place libre : \(p.maxX)")
        #expect(plus.maxX <= dansLaFenetre(c.titreBarre).maxX + 0.5)
    }

    /// La largeur que le nom demande pour se dessiner (celle de la cellule, pas la largeur intrinsèque du champ, plus
    /// petite de quelques points) : pendant la modification, celle du texte de l'éditeur.
    private func largeurDessinee(_ c: SpaceWindowController) -> CGFloat {
        let titre = c.titreBarre.titre
        let mesure = titre.cell!.copy() as! NSCell
        if let editeur = titre.currentEditor() { mesure.stringValue = editeur.string }
        return mesure.cellSize.width
    }

    /// Au repos, la pastille a la largeur du nom : il n'est pas coupé.
    @Test(arguments: ["Accueil", "carnetperso-notes-de-reunion-du-mardi", "WWWWWWWWWWWWWWWWWWWWWWWWWW", "iiiiiiiiiiiiiiiiiiiiiiiiiiiiiiiiiii"])
    func largeurDuNomAuRepos(nom: String) throws {
        let t = try SpaceTemp(["\(nom).md": "# x"])
        let c = fenetre(t, page: "\(nom).md")
        #expect(c.titreBarre.titre.frame.width >= largeurDessinee(c), "« \(nom) » coupé au repos")
    }

    /// Double-clic puis frappe : la pastille grandit à chaque caractère, le texte n'est jamais caché ; même si la
    /// fenêtre se remet en page pendant la frappe.
    @Test func granditPendantLaSaisie() throws {
        let t = try SpaceTemp(["Notes de réunion.md": "# x"])
        let c = fenetre(t, page: "Notes de réunion.md")
        let tb = c.titreBarre
        tb.beginEditing()
        dessine(c)
        let editeur = try #require(tb.titre.currentEditor() as? NSTextView)
        #expect(tb.titre.frame.width >= largeurDessinee(c), "coupé dès le double-clic")
        var avant = dansLaFenetre(tb.pastille).width
        for mot in [" du mardi", " avec l'équipe", " et les décisions"] {
            editeur.insertText(mot, replacementRange: NSRange(location: (editeur.string as NSString).length, length: 0))
            #expect(dansLaFenetre(tb.pastille).width > avant, "la pastille ne grandit pas en tapant « \(mot) »")
            #expect(tb.titre.frame.width >= largeurDessinee(c), "texte caché après « \(mot) »")
            // Le curseur, au bout du nom, tient dans le champ (il ne fait pas défiler le texte).
            let fin = NSRange(location: (editeur.string as NSString).length, length: 0)
            let curseur = tb.titre.convert(c.window!.convertFromScreen(editeur.firstRect(forCharacterRange: fin, actualRange: nil)), from: nil)
            #expect(curseur.minX >= 0 && curseur.minX + 1 <= tb.titre.bounds.maxX, "pas de place pour le curseur après « \(mot) » (\(curseur.minX) / \(tb.titre.bounds.maxX))")
            avant = dansLaFenetre(tb.pastille).width
        }
        // La fenêtre se remet en page pendant la frappe : la pastille ne retombe pas (la largeur intrinsèque d'un
        // champ en cours de modification n'existe pas).
        dessine(c, largeur: 1000)
        #expect(tb.titre.frame.width >= largeurDessinee(c), "pastille écrasée pendant la modification")
        tb.endEditing(rename: false)
    }

    /// Pendant la modification aussi, la pastille s'arrête à la place libre (le texte défile alors dans le champ).
    @Test func limiteeALaPlaceLibreEnEdition() throws {
        let t = try SpaceTemp(["A.md": "# x"])
        let c = fenetre(t, page: "A.md")
        let tb = c.titreBarre
        tb.beginEditing()
        let editeur = try #require(tb.titre.currentEditor() as? NSTextView)
        editeur.insertText(String(repeating: " un nom très très long", count: 12), replacementRange: NSRange(location: (editeur.string as NSString).length, length: 0))
        dessine(c)
        let p = dansLaFenetre(tb.pastille)
        let droite = try #require(pastillesDuSysteme(c).max { dansLaFenetre($0).minX < dansLaFenetre($1).minX })
        #expect(p.maxX <= dansLaFenetre(droite).minX - 8)
        #expect(p.maxX >= dansLaFenetre(tb.plus).minX - TitreBarre.ecartPlus - 1, "jusqu'au bouton + des onglets (Q190)")
        tb.endEditing(rename: false)
    }

    /// Le nom seul dans la pastille, centré (Q72 : le Space n'y est plus en sous-titre).
    @Test func titreSeulCentre() throws {
        let t = try SpaceTemp(["Accueil.md": "# x"])
        let c = fenetre(t, page: "Accueil.md")
        func champs(_ v: NSView) -> [NSTextField] { ((v as? NSTextField).map { [$0] } ?? []) + v.subviews.flatMap(champs) }
        #expect(champs(c.titreBarre.pastille).map(\.stringValue) == ["Accueil.md"])
        let p = dansLaFenetre(c.titreBarre.pastille), ti = dansLaFenetre(c.titreBarre.titre)
        #expect(abs(p.midY - ti.midY) <= 1, "titre centré dans la pastille")
        #expect(c.window?.subtitle == t.space.name, "le Space reste le sous-titre de la fenêtre (menu Window)")
    }
}
