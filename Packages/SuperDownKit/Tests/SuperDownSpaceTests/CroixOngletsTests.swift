import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Le × des onglets a sa propre place (retour du propriétaire sur la 0.8.48 : « un peu proches du texte ») : au moins
/// 6 pt entre son cadre et l'encre du nom, sur un onglet inactif comme sur la pastille de l'onglet actif, à toutes les
/// largeurs. Mesuré sur ce qui est dessiné, le × rendu transparent le temps de la mesure.
@MainActor @Suite(.serialized) struct CroixOngletsTests {
    nonisolated static let court = "Budget.md"
    nonisolated static let long = "Compte rendu de la réunion du mardi avec toute l'équipe du projet.md"
    nonisolated static let air: CGFloat = 6

    /// Les bords gauche et droit de l'encre du nom dans `v`, en points, tels que dessinés par `racine`.
    private func encre(_ v: NSView, dans racine: NSView) throws -> (g: CGFloat, d: CGFloat) {
        let rect = v.convert(v.bounds, to: racine)
        let rep = try #require(racine.bitmapImageRepForCachingDisplay(in: rect))
        racine.cacheDisplay(in: rect, to: rep)
        let echelle = CGFloat(rep.pixelsWide) / rect.width
        // Sur la couleur et l'opacité : un onglet inactif est dessiné sur un fond transparent.
        func valeur(_ x: Int, _ y: Int) -> CGFloat {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return 0 }
            return c.brightnessComponent * c.alphaComponent + (1 - c.alphaComponent)
        }
        // Les lettres seulement : la bande du milieu, sans le contour ni les coins ronds.
        let bord = Int(3 * echelle), milieu = rep.pixelsHigh / 2, demi = Int(6 * echelle)
        let fond = valeur(bord + 2, milieu)
        var x0 = Int.max, x1 = -1
        for y in (milieu - demi)..<(milieu + demi) {
            for x in bord..<(rep.pixelsWide - bord) where abs(valeur(x, y) - fond) > 0.12 { x0 = min(x0, x); x1 = max(x1, x) }
        }
        try #require(x1 >= 0, "aucun nom dessiné")
        return (CGFloat(x0) / echelle, CGFloat(x1 + 1) / echelle)
    }

    private func fenetre(_ v: NSView) -> NSWindow {
        let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .aqua)
        let fond = NSView(frame: v.frame)
        w.contentView = fond
        fond.addSubview(v)
        return w
    }

    // MARK: Onglet inactif

    private func onglet(_ nom: String, largeur: CGFloat) -> (NSWindow, PastilleOnglet) {
        let p = PastilleOnglet()
        p.titre = nom
        p.frame = NSRect(x: 0, y: 0, width: min(largeur, PastilleOnglet.largeurNaturelle(nom)), height: PastilleOnglet.hauteur)
        return (fenetre(p), p)
    }

    @Test(arguments: [TabWidths.minInactive, 120, TabWidths.maxInactive], [court, long])
    func ongletInactif(largeur: CGFloat, nom: String) throws {
        let (w, p) = onglet(nom, largeur: largeur)
        let cadre = p.frame
        let repos = try encre(p, dans: p)
        p.montreSurvol(true)
        w.layoutIfNeeded()
        let x = try #require(p.croix)
        #expect(!x.isHidden && x.frame.width >= 16 && x.frame.height >= 16 && p.bounds.contains(x.frame))
        x.alphaValue = 0
        let survol = try encre(p, dans: p)
        #expect(survol.g - x.frame.maxX >= Self.air, "\(survol.g - x.frame.maxX) pt entre le × et le nom")
        #expect(survol.d <= p.bounds.maxX - 6, "le nom touche le bord droit : \(survol.d) / \(p.bounds.maxX)")
        // Le nom glisse sans perdre de lettre, et l'onglet garde sa largeur.
        #expect(abs((survol.d - survol.g) - (repos.d - repos.g)) <= 1, "nom coupé autrement au survol : \(repos) → \(survol)")
        #expect(p.frame == cadre)
        // La souris sort : tout revient exactement à sa place, le nom centré.
        p.montreSurvol(false)
        let apres = try encre(p, dans: p)
        #expect(apres == repos)
        if nom == Self.court { #expect(abs(repos.g - (p.bounds.maxX - repos.d)) <= 2, "centré au repos : \(repos)") }
    }

    // MARK: Pastille de l'onglet actif

    /// Une barre du haut seule, dont la rangée a `place` points.
    private func barre(_ nom: String, place: CGFloat) -> (NSWindow, TitreBarre) {
        let b = TitreBarre()
        let nav = PastilleNavigation.largeurs.retour + PastilleNavigation.largeurs.suivant + TitreBarre.ecartPastilles
        // À droite du logo et du nom de SuperDown.
        let debut: CGFloat = 200
        b.frame = NSRect(x: 0, y: 0, width: debut + nav + place + TitreBarre.ecartPlus + PastilleOnglet.hauteur, height: TitreBarre.hauteur)
        let w = fenetre(b)
        b.set(title: nom)
        b.setTabs([nom, "Autre.md"], actif: 0)
        b.place(colonneMinX: debut, colonneMaxX: b.frame.width)
        dessine(w)
        return (w, b)
    }

    private func dessine(_ w: NSWindow) {
        for _ in 0..<3 {
            w.layoutIfNeeded(); w.displayIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        }
    }

    @Test(arguments: [76, 160, 600], [court, long])
    func pastilleActive(place: CGFloat, nom: String) throws {
        let (w, b) = barre(nom, place: place)
        let racine = try #require(w.contentView)
        let p = b.pastille, x = b.fermerActif
        let cadre = p.frame
        #expect(cadre.width == min(place, b.largeurActif, TabWidths.maxActiveWithOthers))
        let repos = try encre(p, dans: racine)
        b.survolePastille(true)
        dessine(w)
        #expect(!x.isHidden && x.frame.width >= 16 && x.frame.height >= 16 && p.bounds.contains(x.frame))
        x.alphaValue = 0
        let survol = try encre(p, dans: racine)
        #expect(survol.g - x.frame.maxX >= Self.air, "\(survol.g - x.frame.maxX) pt entre le × et le nom")
        #expect(survol.d <= p.bounds.maxX - 10, "le nom touche le bord droit : \(survol.d) / \(p.bounds.maxX)")
        #expect(p.frame == cadre, "la pastille garde sa largeur")
        // Retour du propriétaire sur la 0.8.50 : le nom de l'onglet actif ne bouge pas quand la souris arrive (la place
        // du × est déjà là au repos).
        #expect(abs(survol.g - repos.g) <= 0.5 && abs(survol.d - repos.d) <= 0.5, "le nom bouge au survol : \(repos) → \(survol)")
        b.survolePastille(false)
        dessine(w)
        let apres = try encre(p, dans: racine)
        #expect(apres == repos)
    }

    /// Le nom reste centré et immobile sous la souris, avec ou sans ×, pendant le renommage et avec un seul onglet.
    @Test func nomImmobileAuSurvol() throws {
        let (w, b) = barre(Self.court, place: 600)
        func ecart() -> CGFloat { b.titre.convert(b.titre.bounds, to: b.pastille).midX - b.pastille.bounds.midX }
        b.survolePastille(true)
        dessine(w)
        #expect(!b.fermerActif.isHidden && abs(ecart()) <= 0.5, "le nom se décale pour le × : \(ecart())")
        b.nomAModifier = { (Self.court, 6) }
        b.beginEditing()
        dessine(w)
        #expect(b.isEditing && abs(ecart()) <= 0.5, "pendant le renommage : \(ecart())")
        b.endEditing(rename: false)
        b.setTabs([Self.court], actif: 0)
        dessine(w)
        #expect(b.fermerActif.isHidden && abs(ecart()) <= 0.5, "un seul onglet : \(ecart())")
    }

    /// Retour du propriétaire sur la 0.8.50 : fermer l'autre onglet ne change pas la taille de la pastille de l'onglet
    /// actif, ni la place du nom (et en ouvrir un second non plus). Un nom plus long que `TabWidths.maxActiveWithOthers`
    /// reste plafonné seulement avec d'autres onglets (règle d'avant, non changée).
    @Test(arguments: [court])
    func memeTailleAvecUnSeulOnglet(nom: String) throws {
        let (w, b) = barre(nom, place: 600)
        let racine = try #require(w.contentView)
        let cadre = b.pastille.frame
        let deux = try encre(b.pastille, dans: racine)
        b.setTabs([nom], actif: 0)
        dessine(w)
        #expect(b.pastille.frame.width == cadre.width, "\(cadre.width) → \(b.pastille.frame.width)")
        let un = try encre(b.pastille, dans: racine)
        #expect(abs(un.g - deux.g) <= 0.5 && abs(un.d - deux.d) <= 0.5, "le nom bouge : \(deux) → \(un)")
        b.setTabs([nom, "Autre.md"], actif: 0)
        dessine(w)
        #expect(b.pastille.frame.width == cadre.width)
    }

    // MARK: Rendus

    /// Rendus hors écran (seulement avec `SUPERDOWN_RENDUS_CROIX=dossier`) : la vraie barre du haut, onglets larges puis
    /// rapetissés à 76 pt, et la pastille active réduite à 76 pt ; clair et sombre, au repos et au survol.
    @Test func rendusHorsEcran() throws {
        guard let dossier = ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS_CROIX"] else { return }
        let sortie = URL(fileURLWithPath: dossier, isDirectory: true)
        try FileManager.default.createDirectory(at: sortie, withIntermediateDirectories: true)
        func ecris(_ v: NSView, _ r: NSRect, _ nom: String) throws {
            // @3x, pour voir l'écart de près.
            let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(r.width * 3), pixelsHigh: Int(r.height * 3),
                                                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            rep.size = r.size
            v.cacheDisplay(in: r, to: rep)
            try #require(rep.representation(using: .png, properties: [:])).write(to: sortie.appendingPathComponent(nom + ".png"))
        }
        let noms = [Self.court, "Idées de projets.md", "Lectures 2026.md", "Voyage au Japon.md", Self.long]
            + (1...8).map { "Notes de réunion \($0).md" }
        let t = try SpaceTemp(Dictionary(uniqueKeysWithValues: noms.map { ($0, "# x") }))
        for sombre in [false, true] {
            for (scene, ouverts, actif) in [("large", Array(noms[0...2]), 1), ("76", noms, 4)] {
                let f = SpaceWindows()
                f.bringToFront = { _ in }
                t.space.openTabs = []
                let c = f.open(t.space, page: t.url.appendingPathComponent(ouverts[0]))
                let w = try #require(c.window)
                w.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
                for n in ouverts.dropFirst() { c.openInNewTab(t.url.appendingPathComponent(n)) }
                c.selectTab(actif)
                w.setFrame(NSRect(x: 0, y: 0, width: 1100, height: 760), display: true)
                dessine(w)
                let b = c.titreBarre, cadre = try #require(w.contentView?.superview)
                let r = b.rangee.convert(b.rangee.bounds, to: cadre).insetBy(dx: -6, dy: -6)
                let voisin = try #require(b.inactifs.last { !$0.isHidden && $0.frame.maxX <= b.pastille.frame.minX && $0.frame.minX >= 0 }
                                          ?? b.inactifs.first { !$0.isHidden && $0.frame.minX >= 0 && $0.frame.maxX <= b.rangee.bounds.maxX })
                for survol in [false, true] {
                    voisin.montreSurvol(survol)
                    b.survolePastille(survol)
                    dessine(w)
                    try ecris(cadre, r, "\(scene)-\(survol ? "survol" : "repos")-\(sombre ? "sombre" : "clair")")
                }
                f.closed(c)
            }
            let (w, b) = barre(Self.long, place: 76)
            w.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
            w.contentView?.wantsLayer = true
            w.contentView?.layer?.backgroundColor = NSColor(white: sombre ? 0.15 : 0.96, alpha: 1).cgColor
            for survol in [false, true] {
                b.survolePastille(survol)
                dessine(w)
                let racine = try #require(w.contentView)
                try ecris(racine, b.pastille.convert(b.pastille.bounds, to: racine), "active76-\(survol ? "survol" : "repos")-\(sombre ? "sombre" : "clair")")
            }
        }
    }
}
