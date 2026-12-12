import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// En Cards, la carte latérale se redimensionne en glissant l'espace entre les deux cartes (demande du propriétaire,
/// 2026-11-10) : mêmes bornes que l'ancienne barre latérale Standard, largeur retenue pour les fenêtres suivantes.
@MainActor @Suite struct LargeurCarteLateraleTests {
    /// Des préférences propres à chaque test (les suites tournent en parallèle).
    let prefs = AppDefaults.temporary()

    private func cartes(_ t: SpaceTemp) throws -> (SpaceWindowController, BarreEnCartesController) {
        let c = SpaceWindowController(space: t.space, theme: EditorTheme(), preferences: prefs)
        let b = try #require(c.window?.contentViewController as? BarreEnCartesController)
        c.window?.setFrame(NSRect(x: 0, y: 0, width: 1100, height: 760), display: false)
        b.view.layoutSubtreeIfNeeded()
        return (c, b)
    }

    private func souris(_ type: NSEvent.EventType, x: CGFloat, clics: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 300), modifierFlags: [], timestamp: 0, windowNumber: 0,
                           context: nil, eventNumber: 0, clickCount: clics, pressure: 1)!
    }

    /// Glisse la poignée de `dx` points (dans le repère de la fenêtre), relâche, et remet la page en place.
    private func glisse(_ b: BarreEnCartesController, de dx: CGFloat) {
        let x = b.poignee.convert(NSPoint(x: b.poignee.bounds.midX, y: 0), to: nil).x
        b.poignee.mouseDown(with: souris(.leftMouseDown, x: x))
        b.poignee.mouseDragged(with: souris(.leftMouseDragged, x: x + dx / 2))
        b.poignee.mouseDragged(with: souris(.leftMouseDragged, x: x + dx))
        b.poignee.mouseUp(with: souris(.leftMouseUp, x: x + dx))
        b.view.layoutSubtreeIfNeeded()
    }

    /// Les bornes de l'ancienne barre latérale Standard (180 à 420 pt), 224 pt d'office.
    @Test func bornesEt224DOffice() throws {
        let t = try SpaceTemp(["A.md": "a"])
        #expect(BarreEnCartesController.largeurMin == 180 && BarreEnCartesController.largeurMax == 420)
        let (_, b) = try cartes(t)
        #expect(b.panneau.frame.width == 224)
    }

    /// La poignée est l'espace entre les deux cartes, sur toute leur hauteur, avec le curseur de redimensionnement.
    @Test func laPoigneeEstLEspaceEntreLesCartes() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let (_, b) = try cartes(t)
        let p = b.poignee.frame
        #expect(p.minX == b.panneau.frame.maxX && p.maxX == b.cartePage.frame.minX)
        #expect(p.width == 10)
        #expect(p.minY == b.panneau.frame.minY && p.maxY == b.panneau.frame.maxY)
        var curseurs: [(NSRect, NSCursor)] = []
        b.poignee.addCursor = { curseurs.append(($0, $1)) }
        b.poignee.resetCursorRects()
        #expect(curseurs.count == 1)
        #expect(curseurs.first?.0 == b.poignee.bounds && curseurs.first?.1 == NSCursor.resizeLeftRight)
    }

    @Test func glisserChangeLaLargeurEtLaRetient() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let (c, b) = try cartes(t)
        let s = c.sidebar
        let roue = s.spaceBar.gear.convert(s.spaceBar.gear.bounds, to: b.view).maxX
        glisse(b, de: 60)
        #expect(b.panneau.frame.width == 284)
        #expect(b.cartePage.frame.minX == b.panneau.frame.maxX + 10)
        #expect(b.cartePage.frame.maxX == 1090)
        // La barre suit : la recherche (et son filtre, dans le champ) et la roue dentée.
        #expect(s.view.frame.width == 284)
        #expect(s.search.field.frame.width == CGFloat(284 - 20))
        #expect(abs(s.spaceBar.gear.convert(s.spaceBar.gear.bounds, to: b.view).maxX - (roue + 60)) < 0.5)
        #expect(prefs.double(forKey: BarreEnCartesController.largeurKey) == 284)
        // Bornes de l'ancienne barre Standard.
        glisse(b, de: -500)
        #expect(b.panneau.frame.width == 180)
        glisse(b, de: 900)
        #expect(b.panneau.frame.width == 420)
        #expect(prefs.double(forKey: BarreEnCartesController.largeurKey) == 420)
    }

    @Test func uneNouvelleFenetreReprendLaLargeurRetenue() throws {
        let t = try SpaceTemp(["A.md": "a"])
        for (retenue, attendue) in [(300.0, CGFloat(300)), (1000, 420), (50, 180)] {
            prefs.set(retenue, forKey: BarreEnCartesController.largeurKey)
            let (_, b) = try cartes(t)
            #expect(b.panneau.frame.width == attendue)
        }
    }

    /// Comme le séparateur de l'ancienne barre Standard : le double-clic ne fait rien (la carte ne se replie pas).
    @Test func doubleClicNeFaitRien() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let (_, b) = try cartes(t)
        let x = b.poignee.convert(NSPoint(x: b.poignee.bounds.midX, y: 0), to: nil).x
        b.poignee.mouseDown(with: souris(.leftMouseDown, x: x, clics: 2))
        b.poignee.mouseUp(with: souris(.leftMouseUp, x: x, clics: 2))
        b.view.layoutSubtreeIfNeeded()
        #expect(b.panneau.frame.width == 224 && !b.panneau.isHidden)
        #expect(prefs.object(forKey: BarreEnCartesController.largeurKey) == nil)
    }

    /// Fenêtre étroite avec la plus grande carte : la page garde au moins 100 pt, la carte latérale cède (la taille
    /// minimale de la fenêtre, 560 pt, ne vaut que pour l'utilisateur : le système peut la placer plus étroite).
    @Test func fenetreEtroite() throws {
        let t = try SpaceTemp(["A.md": "a"])
        prefs.set(420.0, forKey: BarreEnCartesController.largeurKey)
        let (c, b) = try cartes(t)
        for largeur: CGFloat in [560, 400] {
            c.window?.setFrame(NSRect(x: 0, y: 0, width: largeur, height: 400), display: false)
            b.view.layoutSubtreeIfNeeded()
            #expect(b.cartePage.frame.width >= 100)
            #expect(b.cartePage.frame.maxX == b.view.bounds.maxX - 10)
            #expect(b.panneau.frame.minX == 10 && b.panneau.frame.width > 0)
        }
    }
}
