import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Les noms de la barre latérale vont jusqu'à une petite marge du bord droit (demande du propriétaire, 2026-11-14 :
/// « Timestam… », « FloatN… », « Code Not… » coupés à 180 pt alors qu'il restait de la place). La place des boutons
/// ··· et + n'est prise qu'au survol de la ligne.
@MainActor @Suite(.serialized) struct PlaceDuNomTests {
    private func fenetre(_ t: SpaceTemp, largeur: CGFloat, grand: Bool = false) -> SpaceWindowController {
        let prefs = AppDefaults.temporary()
        prefs.set(Double(largeur), forKey: BarreEnCartesController.largeurKey)
        let c = SpaceWindowController(space: t.space, theme: EditorTheme(), preferences: prefs)
        if grand { c.sidebar.outline.rowSizeStyle = .large }
        c.open(t.url.appendingPathComponent("Timestamps.md"))
        c.sidebar.outline.expandItem(nil, expandChildren: true)
        dessine(c)
        return c
    }

    private func dessine(_ c: SpaceWindowController) {
        for _ in 0..<3 {
            c.window?.setFrame(NSRect(x: 0, y: 0, width: 900, height: 600), display: true)
            c.window?.layoutIfNeeded(); c.window?.displayIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
    }

    private func cellules(_ c: SpaceWindowController) -> [(SidebarItem, SidebarCell)] {
        let o = c.sidebar.outline
        return (0..<o.numberOfRows).compactMap { r in
            guard let i = o.item(atRow: r) as? SidebarItem, let cel = o.view(atColumn: 0, row: r, makeIfNecessary: true) as? SidebarCell else { return nil }
            return (i, cel)
        }
    }

    private func cellule(_ c: SpaceWindowController, _ titre: String, favori: Bool = false) -> SidebarCell? {
        cellules(c).first { i, cel in
            let estFavori: Bool = { if case .favorite = i.kind { return true } else { return false } }()
            return cel.textField?.stringValue == titre && estFavori == favori
        }?.1
    }

    private func entier(_ cel: SidebarCell) -> Bool {
        let champ = cel.textField!
        return champ.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: 10_000, height: champ.bounds.height)).width <= champ.bounds.width + 0.5
    }

    private func espace() throws -> SpaceTemp {
        let t = try SpaceTemp(["Code Notes/Carnet.md": "a", "Code Notes/carnetperso-notes-de-reunion.md": "o",
                               "Code Notes/App idea.md": "i", "Timestamps.md": "t"])
        try t.space.setFavorite(t.url.appendingPathComponent("Timestamps.md"), true)
        return t
    }

    /// Le cas du propriétaire, à 180 pt, avec ses grandes lignes de barre latérale (System Settings › Appearance ›
    /// Sidebar icon size › Large, lu sur sa capture) : « Timestamps » (et en favori), « Carnet », « Code Notes »
    /// tiennent en entier.
    @Test func lesNomsDuProprietaireTiennentA180() throws {
        let c = fenetre(try espace(), largeur: 180, grand: true)
        #expect(cellule(c, "Carnet")?.textField?.font?.pointSize ?? 0 > 13, "pas les grandes lignes")
        for (titre, favori) in [("Timestamps", false), ("Timestamps", true), ("Carnet", false), ("Code Notes", false)] {
            let cel = try #require(cellule(c, titre, favori: favori), "\(titre)")
            #expect(entier(cel), "« \(titre) »\(favori ? " (favori)" : "") coupé : \(cel.textField!.frame.width) pt")
        }
    }

    /// Hors survol, le nom va jusqu'à 4 pt du bout de la ligne (la place du bouton +) : dossiers, pages, favoris, à 180 pt
    /// et à la largeur d'office.
    @Test(arguments: [180.0, 224.0]) func jusquAuBordHorsSurvol(largeur: Double) throws {
        let c = fenetre(try espace(), largeur: largeur)
        var vus = 0
        for (i, cel) in cellules(c) where !i.isSection {
            // Le cadre d'alignement (celui des contraintes) : le cadre du champ déborde de sa marge interne de 2 pt.
            let champ = cel.textField!.alignmentRect(forFrame: cel.textField!.frame)
            if !entier(cel) {
                #expect(abs(champ.maxX - (cel.bounds.maxX - SidebarCell.margeDroite)) <= 0.5,
                        "« \(cel.textField!.stringValue) » s'arrête à \(champ.maxX) dans une ligne de \(cel.bounds.width)")
                vus += 1
            } else {
                #expect(champ.maxX <= cel.bounds.maxX - SidebarCell.margeDroite + 0.5, "« \(cel.textField!.stringValue) » : \(champ) dans \(cel.bounds)")
            }
        }
        #expect(SidebarCell.margeDroite == 4)
        #expect(vus >= 1, "aucun nom assez long pour être coupé")
    }

    /// Au survol, les boutons ··· et + se montrent et le nom s'arrête avant eux ; la souris partie, il reprend la place.
    @Test func lesBoutonsNePrennentLaPlaceQuAuSurvol() throws {
        let c = fenetre(try espace(), largeur: 180)
        let cel = try #require(cellule(c, "carnetperso-notes-de-reunion"))
        func fin() -> CGFloat { cel.textField!.alignmentRect(forFrame: cel.textField!.frame).maxX }
        let avant = fin()
        cel.setHover(true)
        cel.layoutSubtreeIfNeeded()
        #expect(cel.buttonsShown)
        let boutons = cel.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden }
        let premier = try #require(boutons.map(\.frame.minX).min())
        #expect(fin() <= premier - 2 + 0.5, "le nom passe sous les boutons : \(fin()), boutons à \(premier)")
        #expect(fin() < avant)
        cel.setHover(false)
        cel.layoutSubtreeIfNeeded()
        #expect(!cel.buttonsShown)
        #expect(abs(fin() - avant) <= 0.5, "le nom ne reprend pas sa place")
    }
}
