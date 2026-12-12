import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// La barre du haut réorganisée (demande du propriétaire, 2026-11-13) : ‹ › quittent leur place au-dessus de la barre
/// latérale pour le bord gauche de la carte de la page, la pastille du titre juste après ; à leur ancienne place, le
/// logo de SuperDown et son nom en lettres de pixels, comme « LOW » dans LowBrowser.
@MainActor @Suite(.serialized) struct BarreDuHautTests {
    private func fenetre(_ t: SpaceTemp, page: String, largeurBarre: CGFloat? = nil, sombre: Bool = true) -> SpaceWindowController {
        let prefs = AppDefaults.temporary()
        if let largeurBarre { prefs.set(Double(largeurBarre), forKey: BarreEnCartesController.largeurKey) }
        let c = SpaceWindowController(space: t.space, theme: EditorTheme(), preferences: prefs)
        c.window?.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
        c.open(t.url.appendingPathComponent(page))
        dessine(c)
        return c
    }

    private func dessine(_ c: SpaceWindowController, largeur: CGFloat = 1100) {
        for _ in 0..<3 {
            c.window?.setFrame(NSRect(x: 0, y: 0, width: largeur, height: 760), display: true)
            c.window?.layoutIfNeeded(); c.window?.displayIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
    }

    private func dansLaFenetre(_ v: NSView) -> NSRect { v.convert(v.bounds, to: nil) }
    private func colonne(_ c: SpaceWindowController) -> NSRect {
        dansLaFenetre((c.window!.contentViewController as! BarreEnCartesController).cartePage)
    }
    /// Le milieu vertical des boutons de la fenêtre (rouge, jaune, vert).
    private func milieuDesBoutons(_ c: SpaceWindowController) -> CGFloat {
        dansLaFenetre(c.window!.standardWindowButton(.closeButton)!).midY
    }
    private func pastillesDuSysteme(_ c: SpaceWindowController) -> [NSView] {
        func tous(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(tous) }
        return tous(c.window!.contentView!.superview!).filter { String(describing: type(of: $0)) == "NSToolbarPlatterView" }
    }

    // MARK: Les éléments de la barre

    /// Plus de ‹ › du système : la barre n'a que le titre (qui porte le logo, ‹ › et la pastille du nom) et l'éditeur
    /// brut à droite.
    @Test func plusDeFlechesDuSysteme() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let c = fenetre(t, page: "A.md")
        let barre = try #require(c.window?.toolbar)
        #expect(c.toolbarDefaultItemIdentifiers(barre).map(\.rawValue) == ["PageTitle", "RawMarkdown"])
        #expect(c.toolbarAllowedItemIdentifiers(barre).map(\.rawValue) == ["PageTitle", "RawMarkdown"])
        // La seule pastille du système est celle de l'éditeur brut, à droite.
        let systeme = pastillesDuSysteme(c)
        #expect(systeme.count == 1 && systeme.allSatisfy { dansLaFenetre($0).minX > 900 }, "\(systeme.map(dansLaFenetre))")
    }

    // MARK: ‹ › au bord de la carte de la page

    /// ‹ › au bord gauche de la carte de la page, de la taille de l'ancienne pastille du système (73 × 36), au milieu
    /// des boutons de la fenêtre ; la pastille du titre juste après, à 8 pt (l'écart du système entre deux éléments).
    @Test func flechesAuBordDeLaCartePuisLeTitre() throws {
        let t = try SpaceTemp(["Accueil.md": "# x"])
        let c = fenetre(t, page: "Accueil.md")
        func verifie(_ ou: String) {
            let nav = dansLaFenetre(c.titreBarre.navigation), titre = dansLaFenetre(c.titreBarre.pastille)
            #expect(abs(nav.minX - colonne(c).minX) <= 0.5, "\(ou) : ‹ › à \(nav.minX), la carte à \(colonne(c).minX)")
            #expect(nav.size == NSSize(width: 73, height: 36), "\(ou) : \(nav.size)")
            #expect(abs(nav.midY - milieuDesBoutons(c)) <= 0.5, "\(ou)")
            #expect(abs(titre.minX - (nav.maxX + TitreBarre.ecartPastilles)) <= 0.5, "\(ou) : le titre à \(titre.minX), ‹ › finit à \(nav.maxX)")
            #expect(TitreBarre.ecartPastilles == 8)
            #expect(titre.height == nav.height && abs(titre.midY - nav.midY) <= 0.5, "\(ou)")
        }
        verifie("d'office")
        // La carte latérale s'élargit (glisser de l'espace entre les cartes) : les deux pastilles suivent.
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
        verifie("barre élargie")
        dessine(c, largeur: 800)
        verifie("fenêtre étroite")
    }

    /// ‹ › reculent et avancent dans l'historique, et ne sont actifs que s'il y a où aller.
    @Test func flechesNaviguent() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"])
        let c = fenetre(t, page: "A.md")
        let nav = c.titreBarre.navigation
        #expect(!nav.retour.isEnabled && !nav.suivant.isEnabled)
        c.open(t.url.appendingPathComponent("B.md"))
        #expect(nav.retour.isEnabled && !nav.suivant.isEnabled)
        nav.retour.performClick(nil)
        #expect(c.session?.url.lastPathComponent == "A.md")
        #expect(!nav.retour.isEnabled && nav.suivant.isEnabled)
        nav.suivant.performClick(nil)
        #expect(c.session?.url.lastPathComponent == "B.md")
        // Le clic arrive bien aux boutons (la pastille du titre ne les recouvre pas).
        let cadre = try #require(c.window?.contentView?.superview)
        for b in [nav.retour, nav.suivant] {
            let centre = b.convert(NSPoint(x: b.bounds.midX, y: b.bounds.midY), to: cadre.superview)
            #expect(cadre.hitTest(centre) === b, "\(b.accessibilityLabel() ?? "")")
            #expect(b.toolTip != nil)
        }
    }

    /// Les flèches ont la taille de celles du système (le symbole `chevron.left` en 17 pt, moyen : 17 × 29 px à @2x).
    @Test func flechesALaTailleDuSysteme() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let c = fenetre(t, page: "A.md")
        let config = try #require(c.titreBarre.navigation.retour.symbolConfiguration)
        #expect(config == NSImage.SymbolConfiguration(pointSize: 17, weight: .medium, scale: .medium))
        #expect(c.titreBarre.navigation.suivant.symbolConfiguration == config)
    }

    // MARK: Le logo et le nom

    /// Après les boutons de la fenêtre (retour du propriétaire sur la 0.8.9 : « tu as du lousse ») : le logo en 18 pt,
    /// 8 pt après le bouton vert, puis, 6 pt plus loin (comme LowBrowser), le nom en lettres de pixels en cases de 1 pt
    /// (la taille de « LOW ») ; tous deux au milieu des boutons de la fenêtre.
    @Test func logoEtNomCommeLowBrowser() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let c = fenetre(t, page: "A.md")
        let m = c.titreBarre.marque
        let logo = dansLaFenetre(m.logo), mot = dansLaFenetre(m.mot)
        let vert = dansLaFenetre(try #require(c.window?.standardWindowButton(.zoomButton)))
        #expect(logo == NSRect(x: vert.maxX + 8, y: logo.minY, width: 18, height: 18), "\(logo), le bouton vert finit à \(vert.maxX)")
        #expect(logo.minX == 87)
        #expect(abs(logo.midY - milieuDesBoutons(c)) <= 0.5)
        #expect(m.logo.image === NSApp.applicationIconImage)
        #expect(mot.minX == logo.maxX + 6)
        #expect(MotPixel.cote == 1)
        #expect(mot.size == NSSize(width: 81, height: 9), "\(mot.size)")
        #expect(abs(mot.midY - milieuDesBoutons(c)) <= 0.5)
        #expect(m.mot.accessibilityLabel() == "SuperDown")
    }

    /// Avec la carte latérale à sa largeur minimale (180 pt), le nom finit 8 pt avant ‹ › (l'écart entre ‹ › et le
    /// titre) : la plus grande taille qui tient.
    @Test func leNomTientDansLaBarreMinimale() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let c = fenetre(t, page: "A.md", largeurBarre: 180)
        #expect(colonne(c).minX == 200)
        let mot = dansLaFenetre(c.titreBarre.marque.mot), nav = dansLaFenetre(c.titreBarre.navigation)
        #expect(mot.maxX + 8 <= nav.minX, "le nom finit à \(mot.maxX), ‹ › commencent à \(nav.minX)")
        #expect(mot.maxX + 8 == nav.minX, "de la place perdue : le nom finit à \(mot.maxX)")
    }

    /// Le nom est dessiné en blanc pur en sombre, en noir en clair (la couleur du texte, comme « LOW »), net : chaque
    /// trait de deux cases fait 4 pixels à @2x.
    @Test(arguments: [true, false]) func nomDessineNet(sombre: Bool) throws {
        let t = try SpaceTemp(["A.md": "a"])
        let c = fenetre(t, page: "A.md", sombre: sombre)
        let v = c.titreBarre.marque.mot
        let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
        v.cacheDisplay(in: v.bounds, to: rep)
        #expect(rep.pixelsWide == 81 * 2)
        // La première colonne du S est vide en haut (coin biseauté), pleine à la 3e ligne de cases.
        func encre(_ x: Int, _ y: Int) -> NSColor? {
            let p = rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
            return p.alphaComponent > 0.9 ? p : nil
        }
        // Ligne de pixels au milieu de la 3e rangée de cases (y en pixels, depuis le haut) : le trait gauche du S.
        let y = Int(2.5 * 2)
        let trait = (0..<8).filter { encre($0, y) != nil }
        #expect(trait == [0, 1, 2, 3], "trait de deux cases : \(trait)")
        let p = try #require(encre(1, y))
        let voulu: CGFloat = sombre ? 1 : 0
        #expect([p.redComponent, p.greenComponent, p.blueComponent].allSatisfy { abs($0 - voulu) < 0.01 }, "\(p)")
        // Rien en dehors des lettres : entre le S et le U (cases 7 et 8, de 14 à 18 px).
        #expect((14..<18).allSatisfy { x in (0..<rep.pixelsHigh).allSatisfy { encre(x, $0) == nil } })
    }

    /// Les clics sur le logo et le nom passent à la barre (ils déplacent la fenêtre, comme une barre de titre).
    @Test func clicsSurLeNomPassentALaBarre() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let c = fenetre(t, page: "A.md")
        let m = c.titreBarre.marque
        for v in [m.logo, m.mot] as [NSView] {
            #expect(m.hitTest(v.convert(NSPoint(x: v.bounds.midX, y: v.bounds.midY), to: m.superview)) == nil)
        }
    }
}

/// Les lettres de pixels (l'idée de LowBrowser, redessinée ici) : capitales de 7 × 9 cases (le W de 9), traits de deux
/// cases, coins biseautés, deux cases entre les lettres.
@Suite struct MotPixelTests {
    @Test func superDownFait81CasesSur9() {
        let m = MotPixel.Lettres(texte: "SuperDown")
        #expect(m.colonnes == 7 * 8 + 9 + 2 * 8)
        #expect(m.rangees == 9)
    }

    @Test func minusculesEnCapitales() {
        #expect(MotPixel.Lettres(texte: "superdown").cases == MotPixel.Lettres(texte: "SUPERDOWN").cases)
    }

    @Test func chaqueLettreFait9RangeesDeLargeurEgale() {
        for (lettre, dessin) in MotPixel.glyphes {
            #expect(dessin.count == 9, "\(lettre)")
            #expect(Set(dessin.map(\.count)).count == 1, "\(lettre)")
            #expect(dessin[0].count == ("MW".contains(lettre) ? 9 : 7), "\(lettre)")
        }
        #expect(MotPixel.glyphes["W"] == MotPixel.glyphes["M"]?.reversed())
    }

    @Test func leOEstBiseaute() {
        let o = MotPixel.Lettres(texte: "O").cases
        #expect(!o.contains(.init(x: 0, y: 0)) && o.contains(.init(x: 1, y: 0)) && !o.contains(.init(x: 6, y: 8)))
    }

    @Test func uneLettreSansDessinEstSautee() {
        #expect(MotPixel.Lettres(texte: "S?").colonnes == 7)
    }

    /// Les traits verticaux font deux cases : la jambe gauche du D, du P, du N, de l'U, à la 7e rangée.
    @Test func traitsDeDeuxCases() {
        for l in ["D", "P", "N", "U"] {
            let c = MotPixel.Lettres(texte: l).cases
            #expect(c.contains(.init(x: 0, y: 6)) && c.contains(.init(x: 1, y: 6)) && !c.contains(.init(x: 2, y: 6)), "\(l)")
        }
    }
}
