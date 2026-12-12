import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// En clair, une seule couleur pour le fond de la fenêtre, la barre du haut, la carte latérale et la carte du fichier
/// (retour du propriétaire sur la 0.8.10 : « blanc mais moins clair que le pâle, moins gris que le fichier ») ; les
/// cartes gardent leur bord. En sombre, rien ne change.
@MainActor @Suite(.serialized) struct CouleurClaireTests {
    private func fenetre(_ t: SpaceTemp, sombre: Bool = false) -> SpaceWindowController {
        let c = SpaceWindowController(space: t.space, theme: EditorTheme(), preferences: AppDefaults.temporary())
        c.window?.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
        c.open(t.url.appendingPathComponent("A.md"))
        for _ in 0..<3 {
            c.window?.setFrame(NSRect(x: 0, y: 0, width: 1100, height: 760), display: true)
            c.window?.layoutIfNeeded(); c.window?.displayIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        return c
    }

    /// Les composantes sRGB (0…255) d'une couleur dynamique, dans une apparence.
    private func rvb(_ couleur: NSColor, sombre: Bool = false) -> [Int] {
        var r: [Int] = []
        NSAppearance(named: sombre ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            let c = couleur.usingColorSpace(.sRGB)!
            r = [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
        }
        return r
    }

    private func cartes(_ c: SpaceWindowController) -> BarreEnCartesController {
        c.window!.contentViewController as! BarreEnCartesController
    }

    /// Le rendu de la fenêtre, et la couleur (0…255) d'un point en coordonnées de la fenêtre.
    private func rendu(_ c: SpaceWindowController) -> (NSBitmapImageRep, (NSPoint) -> [Int]) {
        let cadre = c.window!.contentView!.superview!
        let rep = cadre.bitmapImageRepForCachingDisplay(in: cadre.bounds)!
        cadre.cacheDisplay(in: cadre.bounds, to: rep)
        let echelle = CGFloat(rep.pixelsWide) / cadre.bounds.width
        return (rep, { p in
            let x = Int(p.x * echelle), y = rep.pixelsHigh - 1 - Int(p.y * echelle)
            let c = rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
            return [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
        })
    }

    private func ecart(_ a: [Int], _ b: [Int]) -> Int { zip(a, b).map { abs($0 - $1) }.max()! }

    /// La teinte est un blanc entre les deux d'avant : plus foncée que le blanc pur (le « pâle »), plus claire que le gris
    /// de la page (#EAEAE8).
    @Test func uneTeinteEntreLePaleEtLeGris() {
        let t = rvb(EditorTheme.lightBackground)
        #expect(t.allSatisfy { $0 < 255 } && zip(t, [0xEA, 0xEA, 0xE8]).allSatisfy { $0 > $1 }, "\(t)")
        // Le choix du propriétaire (Q85) : près du blanc.
        #expect(t == [0xF8, 0xF8, 0xF7], "\(t)")
    }

    /// Dans le code : la fenêtre, la carte latérale et la carte du fichier (et l'éditeur) ont la même couleur en clair.
    @Test func memeCouleurPartoutEnClair() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let c = fenetre(t)
        let voulu = rvb(EditorTheme.lightBackground)
        let b = cartes(c)
        #expect(rvb(c.window!.backgroundColor) == voulu, "fenêtre")
        #expect(rvb(b.panneau.fond) == voulu, "carte latérale")
        #expect(rvb(b.cartePage.fond) == voulu, "carte du fichier")
        #expect(rvb(EditorTheme.pageBackground) == voulu, "éditeur")
        #expect(rvb(c.editor.textView.backgroundColor) == voulu, "texte")
    }

    /// Sur le rendu : la marge de la fenêtre, la barre du haut, l'intérieur des deux cartes ont la même couleur ; les
    /// cartes gardent leur bord.
    @Test func memeCouleurSurLeRendu() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let c = fenetre(t)
        let b = cartes(c)
        let (_, point) = rendu(c)
        let voulu = rvb(EditorTheme.lightBackground)
        let lat = b.panneau.convert(b.panneau.bounds, to: nil), page = b.cartePage.convert(b.cartePage.bounds, to: nil)
        let points: [(String, NSPoint)] = [
            ("marge entre les cartes", NSPoint(x: (lat.maxX + page.minX) / 2, y: lat.midY)),
            ("marge du bas", NSPoint(x: page.midX, y: page.minY / 2)),
            ("barre du haut", NSPoint(x: 600, y: c.window!.frame.height - 26)),
            ("carte latérale", NSPoint(x: lat.midX, y: lat.minY + 120)),
            ("carte du fichier", NSPoint(x: page.maxX - 40, y: page.midY)),
        ]
        // Tous pareils ; proches de la teinte voulue (le rendu passe par un autre espace de couleur : quelques unités
        // d'écart, comme sur une capture).
        let reference = point(points[0].1)
        for (nom, p) in points {
            #expect(ecart(point(p), reference) <= 1, "\(nom) : \(point(p)), la marge : \(reference)")
            #expect(ecart(point(p), voulu) <= 4, "\(nom) : \(point(p)) au lieu de \(voulu)")
        }
        // Le bord de la carte du fichier se voit encore.
        let bord = (0..<4).map { point(NSPoint(x: page.minX + CGFloat($0) * 0.5, y: page.midY)) }
        #expect(bord.contains { ecart($0, voulu) >= 8 }, "plus de bord : \(bord)")
    }

    /// Le champ de recherche et les pastilles se voient sur la nouvelle couleur. (La sélection de la barre latérale, un
    /// matériau translucide de macOS, ne se dessine pas hors écran : rendue en noir, elle ne se mesure qu'à l'écran.)
    @Test func rechercheEtPastillesVisibles() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let c = fenetre(t)
        let (_, point) = rendu(c)
        let voulu = rvb(EditorTheme.lightBackground)
        // Le champ de recherche : son fond ou son bord se distingue, au bout droit (loin du texte).
        let champ = c.sidebar.search.field
        let f = champ.convert(champ.bounds, to: nil)
        let echantillons = stride(from: f.minY, through: f.maxY, by: 0.5).map { point(NSPoint(x: f.maxX - 30, y: $0)) }
        #expect(echantillons.contains { ecart($0, voulu) >= 8 }, "champ de recherche invisible : \(echantillons)")
        // Les pastilles de verre (‹ › et le titre) : leur contour se distingue autant que le bord des cartes (le verre
        // seul, sur #F8F8F7, ne s'écartait que de 3 sur 255).
        for v in [c.titreBarre.navigation, c.titreBarre.pastille] as [NSView] {
            let p = v.convert(v.bounds, to: nil)
            let bord = stride(from: p.minX, through: p.minX + 3, by: 0.5).map { point(NSPoint(x: $0, y: p.midY)) }
            #expect(bord.contains { ecart($0, voulu) >= 12 }, "pastille invisible : \(bord)")
        }
    }

    /// La retouche des pastilles en clair : un contour fin (un pixel à @2x), de la couleur du bord des cartes, posé sur
    /// nos vues autour du verre (le verre de macOS n'est pas touché) ; en sombre, pas de contour.
    @Test(arguments: [false, true]) func contourDesPastillesEnClairSeulement(sombre: Bool) throws {
        let t = try SpaceTemp(["A.md": "a"])
        let c = fenetre(t, sombre: sombre)
        for v in [c.titreBarre.navigation, c.titreBarre.pastille] as [NSView] {
            let couche = try #require(v.layer)
            #expect(couche.cornerRadius == TitreBarre.hauteur / 2)
            if sombre {
                #expect(couche.borderWidth == 0, "\(type(of: v)) : contour en sombre")
            } else {
                #expect(couche.borderWidth == 0.5, "\(type(of: v))")
                var voulu: CGColor?
                v.effectiveAppearance.performAsCurrentDrawingAppearance { voulu = NSColor.separatorColor.cgColor }
                #expect(couche.borderColor == voulu, "\(type(of: v))")
            }
        }
        // Le verre lui-même n'est pas retouché.
        #expect(c.titreBarre.verre.tintColor == nil && c.titreBarre.navigation.verre.tintColor == nil)
    }

    /// En sombre, rien ne change.
    @Test func sombreInchange() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let c = fenetre(t, sombre: true)
        let b = cartes(c)
        #expect(rvb(c.window!.backgroundColor, sombre: true) == [24, 24, 24])
        #expect(rvb(b.panneau.fond, sombre: true) == rvb(.controlBackgroundColor, sombre: true))
        #expect(rvb(b.cartePage.fond, sombre: true) == rvb(.textBackgroundColor, sombre: true))
        #expect(rvb(EditorTheme.pageBackground, sombre: true) == rvb(.textBackgroundColor, sombre: true))
    }
}
