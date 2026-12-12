import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Toutes les fenêtres de Space sont en cartes (décision du propriétaire du 2026-11-10 : le style Standard est retiré).
@MainActor @Suite struct CartesSeulesTests {
    @Test func touteFenetreDeSpaceEstEnCartes() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let f = SpaceWindows()
        f.bringToFront = { _ in }
        let c = f.open(t.space)
        defer { f.closed(c) }
        let w = try #require(c.window)
        #expect(w.contentViewController is BarreEnCartesController)
        #expect(w.titlebarAppearsTransparent)
        let onglet = f.open(t.space, newTabFrom: c)
        defer { f.closed(onglet) }
        #expect(onglet.window?.contentViewController is BarreEnCartesController)
        // Plus de bouton ni d'action de barre latérale à replier.
        let barre = try #require(w.toolbar)
        #expect(barre.identifier == "SuperDownSpace")
        #expect(c.toolbarAllowedItemIdentifiers(barre).map(\.rawValue) == ["PageTitle", "RawMarkdown"])
        let article = NSMenuItem(title: "Show Sidebar", action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "")
        #expect(NSApp.target(forAction: article.action!, to: nil, from: article) == nil || w.validateMenuItem(article) == false)
    }

    /// Plus de sélecteur de Space en haut de la barre : la roue dentée du bas ouvre le menu du Space.
    @Test func plusDeSelecteurEnHaut() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let c = SpaceWindowController(space: t.space, theme: EditorTheme())
        let s = c.sidebar
        _ = s.view
        let boutons = s.view.subviews.compactMap { $0 as? NSButton }
        #expect(!boutons.contains { $0.accessibilityIdentifier() == "SpaceSwitcher" })
        #expect(s.spaceBar.gear.accessibilityIdentifier() == "SpaceBarMenu")
        #expect(s.spaceBar.gear.target === s && s.spaceBar.gear.action == #selector(SidebarController.showSpaceMenu(_:)))
        // La recherche est en haut de la carte, le filtre dans le champ.
        #expect(s.search.field.superview === s.view)
        #expect(s.typeFilter.button.superview === s.search.field)
    }

    /// « Change Icon… » du menu de la roue dentée : la bulle s'ouvre sur la roue dentée (avant : sur le sélecteur du haut,
    /// caché en cartes).
    @Test func bulleDIconeSurLaRoueDentee() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let c = SpaceWindowController(space: t.space, theme: EditorTheme())
        _ = c.sidebar.view
        let (vue, bord) = c.sidebar.iconPickerAnchor(nil)
        #expect(vue === c.sidebar.spaceBar.gear && !vue.isHidden)
        #expect(bord == .minY)
        let icone = NSButton()
        #expect(c.sidebar.iconPickerAnchor(icone).0 === icone)
    }

    /// Mode sombre (Q59) : la liste des résultats de recherche n'a pas de fond à elle, elle prend celui de la carte.
    @Test func resultatsDeRechercheSurLeFondDeLaCarte() throws {
        let t = try SpaceTemp(["A.md": "bonjour"])
        let c = SpaceWindowController(space: t.space, theme: EditorTheme())
        c.window?.appearance = NSAppearance(named: .darkAqua)
        c.window?.contentView?.layoutSubtreeIfNeeded()
        c.sidebar.search.update("bonjour")
        #expect(c.sidebar.search.table.backgroundColor == .clear)
        #expect(c.sidebar.search.resultsView.drawsBackground == false)
        c.sidebar.search.update("")
    }
}
