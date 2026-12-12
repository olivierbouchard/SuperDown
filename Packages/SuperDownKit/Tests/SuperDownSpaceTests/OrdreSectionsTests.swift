import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

@MainActor @Suite(.serialized) struct OrdreSectionsTests {
    private func glisser(_ s: SidebarController, _ section: SidebarItem) throws -> FakeDraggingInfo {
        let pb = NSPasteboard.withUniqueName()
        let writer = try #require(s.outlineView(s.outline, pasteboardWriterForItem: section))
        #expect(pb.writeObjects([writer]))
        return FakeDraggingInfo(source: s.outline, pasteboard: pb)
    }

    @Test func depotEntreSectionsPersisteSansToucherLeDisque() throws {
        let defaults = AppDefaults.temporary()
        let store = SpaceStore(defaults: defaults)
        let t = try SpaceTemp(["A.md": "a", "Dossier/B.md": "b"], store: store)
        try t.space.setFavorite(t.url.appendingPathComponent("A.md"), true)
        store.pin(t.url.appendingPathComponent("A.md"))
        let s = t.fenetre.sidebar
        s.reload()
        let avant = s.sections.map(\.key)
        let json = t.url.appendingPathComponent(".superdown/space.json")
        let octets = try Data(contentsOf: json)
        s.outline.collapseItem(try #require(s.sections.first { if case .locationSection = $0.kind { return true }; return false }))
        let section = try #require(s.sections.first)
        let info = try glisser(s, section)
        defer { info.draggingPasteboard.releaseGlobally() }
        #expect(s.outlineView(s.outline, validateDrop: info, proposedItem: nil, proposedChildIndex: 3) == .move)
        #expect(s.outlineView(s.outline, acceptDrop: info, item: nil, childIndex: 3))
        let attendu = Array(avant.dropFirst()) + [avant[0]]
        #expect(s.sections.map(\.key) == attendu)
        #expect(try Data(contentsOf: json) == octets)
        #expect(t.lire("A.md") == "a" && t.lire("Dossier/B.md") == "b")
        let relu = SpaceStore(defaults: defaults)
        let space = try #require(relu.spaces.first)
        let nouveau = SidebarController(space: space)
        _ = nouveau.view
        let attenduRelu = attendu.map { $0 == "section:" + t.space.root.url.path ? "section:" + space.root.url.path : $0 }
        #expect(nouveau.sections.map(\.key) == attenduRelu)
        let racine = try #require(nouveau.sections.first { if case .locationSection = $0.kind { return true }; return false })
        #expect(!nouveau.outline.isItemExpanded(racine))
        #expect(try Data(contentsOf: json) == octets)
        // Pinned vide garde sa place ; elle revient à la fin quand un élément est épinglé.
        store.unpin(t.url.appendingPathComponent("A.md"))
        #expect(s.sections.map(\.key) == Array(attendu.dropLast()))
        store.pin(t.url.appendingPathComponent("A.md"))
        #expect(s.sections.map(\.key) == attendu)
        let autre = try SpaceTemp(["X.md": "x"], store: store)
        #expect(autre.fenetre.sidebar.sections.first?.key == "section:pinned")
    }

    @Test func glisserSectionDuHautVersLeBasSurSectionsDepliees() throws {
        let store = SpaceStore(defaults: AppDefaults.temporary())
        let t = try SpaceTemp(["A.md": "a", "Dossier/B.md": "b"], store: store)
        try t.space.setFavorite(t.url.appendingPathComponent("A.md"), true)
        store.pin(t.url.appendingPathComponent("A.md"))
        let s = t.fenetre.sidebar
        s.reload()
        let dossier = try #require(t.element("Dossier"))
        s.outline.expandItem(dossier)
        let sousPage = try #require(t.element("B"))
        let initial = s.sections.map(\.key)
        #expect(initial.count == 3)

        // 1. Glisser la 1re section (Pinned) vers le bas : sur l'en-tête et à l'intérieur de la 2e section dépliée (Favorites).
        let pinned = s.sections[0]
        let favorites = s.sections[1]
        let ligneFav = try #require(s.outline.child(0, ofItem: favorites) as? SidebarItem)
        let info1 = try glisser(s, pinned)
        defer { info1.draggingPasteboard.releaseGlobally() }
        for (cible, idx) in [(favorites, NSOutlineViewDropOnItemIndex), (favorites, 0), (ligneFav, NSOutlineViewDropOnItemIndex)] {
            #expect(s.outlineView(s.outline, validateDrop: info1, proposedItem: cible, proposedChildIndex: idx) == .move)
            #expect(s.outline.lastDropTarget?.item == nil)
            #expect(s.outline.lastDropTarget?.index == 2)
        }
        #expect(s.outlineView(s.outline, acceptDrop: info1, item: s.outline.lastDropTarget?.item, childIndex: try #require(s.outline.lastDropTarget?.index)))
        #expect(s.sections.map(\.key) == [initial[1], initial[0], initial[2]])

        // 2. Continuer vers le bas : sur un sous-dossier, une sous-page et sous la dernière section dépliée (fin de ses enfants).
        let notes = s.sections[2]
        let info2 = try glisser(s, pinned)
        defer { info2.draggingPasteboard.releaseGlobally() }
        let finEnfants = s.outline.numberOfChildren(ofItem: notes)
        #expect(finEnfants > 0)
        for (cible, idx) in [
            (notes, NSOutlineViewDropOnItemIndex),
            (dossier, NSOutlineViewDropOnItemIndex),
            (dossier, 0),
            (sousPage, NSOutlineViewDropOnItemIndex),
            (notes, finEnfants)
        ] {
            #expect(s.outlineView(s.outline, validateDrop: info2, proposedItem: cible, proposedChildIndex: idx) == .move)
            #expect(s.outline.lastDropTarget?.item == nil)
            #expect(s.outline.lastDropTarget?.index == 3)
        }
        #expect(s.outlineView(s.outline, acceptDrop: info2, item: s.outline.lastDropTarget?.item, childIndex: try #require(s.outline.lastDropTarget?.index)))
        #expect(s.sections.map(\.key) == [initial[1], initial[2], initial[0]])

        // 3. Remonter depuis le bas sur un en-tête vise avant cette section ; dans son contenu vise après.
        let info3 = try glisser(s, pinned)
        defer { info3.draggingPasteboard.releaseGlobally() }
        #expect(s.outlineView(s.outline, validateDrop: info3, proposedItem: notes, proposedChildIndex: NSOutlineViewDropOnItemIndex) == .move)
        #expect(s.outline.lastDropTarget?.item == nil && s.outline.lastDropTarget?.index == 1)
        #expect(s.outlineView(s.outline, validateDrop: info3, proposedItem: favorites, proposedChildIndex: NSOutlineViewDropOnItemIndex) == .move)
        #expect(s.outline.lastDropTarget?.item == nil && s.outline.lastDropTarget?.index == 0)
        #expect(t.lire("A.md") == "a" && t.lire("Dossier/B.md") == "b")
    }

    @Test func toutesLesSectionsSeDeplacentEtLesNouvellesSuivent() throws {
        let store = SpaceStore(defaults: AppDefaults.temporary())
        let t = try SpaceTemp(["A.md": "a"], store: store)
        let externe = try SpaceTemp(["B.md": "b"], store: store)
        try t.space.setFavorite(t.url.appendingPathComponent("A.md"), true)
        store.pin(t.url.appendingPathComponent("A.md"))
        #expect(t.space.addExternal(externe.url))
        let s = t.fenetre.sidebar
        s.reload()
        for section in s.sections {
            let avant = s.sections.map(\.key)
            let info = try glisser(s, section)
            defer { info.draggingPasteboard.releaseGlobally() }
            #expect(s.outlineView(s.outline, validateDrop: info, proposedItem: nil, proposedChildIndex: 0) == .move)
            #expect(s.outlineView(s.outline, acceptDrop: info, item: nil, childIndex: 0))
            #expect(s.sections.map(\.key) == [section.key] + avant.filter { $0 != section.key })
        }
        let avant = s.sections.map(\.key)
        let nouveau = try SpaceTemp(["C.md": "c"], store: store)
        #expect(t.space.addExternal(nouveau.url))
        s.reload()
        #expect(Array(s.sections.map(\.key).prefix(avant.count)) == avant)
        #expect(s.sections.last?.key == "section:" + nouveau.space.root.url.path)
        // Un déplacement pendant que Pinned est vide garde aussi son rang enregistré.
        let racine = try #require(s.sections.first { if case .locationSection(_, isRoot: true) = $0.kind { return true }; return false })
        let ordreCache = [racine.key, "section:pinned"] + s.sections.map(\.key).filter { $0 != racine.key && $0 != "section:pinned" }
        t.space.sectionOrder = ordreCache
        store.unpin(t.url.appendingPathComponent("A.md"))
        let info = try glisser(s, racine)
        defer { info.draggingPasteboard.releaseGlobally() }
        #expect(s.outlineView(s.outline, acceptDrop: info, item: nil, childIndex: s.sections.count))
        store.pin(t.url.appendingPathComponent("A.md"))
        #expect(s.sections.map(\.key) == Array(ordreCache.dropFirst()) + [racine.key])
    }

    @Test func enTetesGardentLeMemeXDansLesDeuxApparencesEtReplis() throws {
        let store = SpaceStore(defaults: AppDefaults.temporary())
        let t = try SpaceTemp(["Dossier/A.md": "a"], store: store)
        let ext = try SpaceTemp(["Externe/B.md": "b"], store: store)
        #expect(t.space.addExternal(ext.url))
        try t.space.setFavorite(t.url.appendingPathComponent("Dossier/A.md"), true)
        store.pin(t.url.appendingPathComponent("Dossier/A.md"))
        var reference: [String: [CGFloat]] = [:]
        for sombre in [false, true] {
            for fermeAuDepart in [false, true] {
                store.pinnedCollapsed = false
                t.space.expanded = fermeAuDepart ? Set(["collapsed:section:" + t.space.root.url.path, "collapsed:section:" + ext.space.root.url.path]) : []
                let c = SpaceWindowController(space: t.space, theme: EditorTheme(), preferences: AppDefaults.temporary())
                c.window?.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
                c.window?.setFrame(NSRect(x: 0, y: 0, width: 1000, height: 700), display: false)
                for phase in 0..<4 {
                    let ferme = phase == 0 ? fermeAuDepart : phase == 2
                    let o = c.sidebar.outline
                    for section in c.sidebar.sections {
                        if phase != 0 || section.listedFolder != nil {
                            if ferme { o.collapseItem(section) } else { o.expandItem(section) }
                        }
                    }
                    c.window?.contentView?.layoutSubtreeIfNeeded()
                    o.layoutSubtreeIfNeeded()
                    let panneau = (try #require(c.window?.contentViewController as? BarreEnCartesController)).panneau
                    let bitmap = try #require(panneau.bitmapImageRepForCachingDisplay(in: panneau.bounds))
                    panneau.cacheDisplay(in: panneau.bounds, to: bitmap)
                    for section in c.sidebar.sections {
                        let r = o.row(forItem: section)
                        let cell = try #require(o.view(atColumn: 0, row: r, makeIfNecessary: true) as? SidebarCell)
                        cell.layoutSubtreeIfNeeded()
                        let titre = try #require(cell.textField)
                        let chevron = try #require((o.rowView(atRow: r, makeIfNecessary: true) as? SidebarRowView)?.sectionChevron)
                        let x = [chevron.convert(chevron.bounds, to: o).minX, titre.convert(titre.bounds, to: o).minX]
                        #expect(o.level(forRow: r) == 0)
                        if let attendu = reference[section.key] { #expect(x == attendu) }
                        else { reference[section.key] = x }
                    }
                }
            }
        }
    }

    @Test func rendusHorsEcran() throws {
        guard let dossier = ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS_SECTIONS"] else { return }
        let destination = URL(fileURLWithPath: dossier, isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let store = SpaceStore(defaults: AppDefaults.temporary())
        let t = try SpaceTemp(["Notes/Accueil.md": "# Accueil", "Notes/Projets/Projet.md": "projet"], store: store)
        let space = store.space(forRoot: t.url.appendingPathComponent("Notes", isDirectory: true))
        try space.setFavorite(space.root.url.appendingPathComponent("Accueil.md"), true)
        store.pin(space.root.url.appendingPathComponent("Accueil.md"))
        for sombre in [false, true] {
            // Chaque apparence part du même état, indépendamment de la capture précédente.
            space.expanded = []
            let c = SpaceWindowController(space: space, theme: EditorTheme(), preferences: AppDefaults.temporary())
            c.window?.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
            c.window?.setFrame(NSRect(x: 0, y: 0, width: 1000, height: 700), display: false)
            c.window?.contentView?.layoutSubtreeIfNeeded()
            let s = c.sidebar
            let notes = try #require(s.sections.first { if case .locationSection = $0.kind { return true }; return false })
            s.outline.collapseItem(notes)
            for apres in [false, true] {
                if apres {
                    let favorite = try #require(s.sections.first { if case .favoritesSection = $0.kind { return true }; return false })
                    let info = try glisser(s, favorite)
                    defer { info.draggingPasteboard.releaseGlobally() }
                    #expect(s.outlineView(s.outline, acceptDrop: info, item: nil, childIndex: s.sections.count))
                }
                c.window?.contentView?.layoutSubtreeIfNeeded()
                s.outline.layoutSubtreeIfNeeded()
                let view = (try #require(c.window?.contentViewController as? BarreEnCartesController)).panneau
                let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let png = try #require(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: destination.appendingPathComponent("\(sombre ? "sombre" : "clair")-\(apres ? "favorites-sous-notes" : "notes-replie").png"))
            }
            space.sectionOrder = []
            store.save()
        }
    }

    @Test func entetesRefusesDansDossiersPinnedEtAutreFenetre() throws {
        let store = SpaceStore(defaults: AppDefaults.temporary())
        let t = try SpaceTemp(["A.md": "a", "Dossier/B.md": "b"], store: store)
        let autre = try SpaceTemp(["X.md": "x"], store: store)
        store.pin(t.url.appendingPathComponent("A.md"))
        let s = t.fenetre.sidebar
        s.reload()
        let section = try #require(s.sections.last)
        let info = try glisser(s, section)
        defer { info.draggingPasteboard.releaseGlobally() }
        let avant = s.sections.map(\.key)
        for cible in [try #require(t.element("Dossier")), try #require(s.sections.first), section] {
            for index in [NSOutlineViewDropOnItemIndex, 0] {
                // La proposition est ramenée à la racine (jamais déposée dans le dossier ou dans Pinned).
                #expect(s.outlineView(s.outline, validateDrop: info, proposedItem: cible, proposedChildIndex: index) == .move)
                #expect(s.outline.lastDropTarget?.item == nil)
                #expect(!s.outlineView(s.outline, acceptDrop: info, item: cible, childIndex: index))
            }
        }
        let externeInconnu = try #require(autre.element("X"))
        #expect(s.outlineView(s.outline, validateDrop: info, proposedItem: externeInconnu, proposedChildIndex: 0) == [])
        for index in [-1, 99] {
            #expect(s.outlineView(s.outline, validateDrop: info, proposedItem: nil, proposedChildIndex: index) == [])
            #expect(!s.outlineView(s.outline, acceptDrop: info, item: nil, childIndex: index))
        }
        info.draggingSource = nil
        #expect(s.outlineView(s.outline, validateDrop: info, proposedItem: nil, proposedChildIndex: 0) == [])
        #expect(!s.outlineView(s.outline, acceptDrop: info, item: nil, childIndex: 0))
        #expect(s.sections.map(\.key) == avant)
        #expect(store.pinned.count == 1)
        #expect(t.existe("Dossier/B.md"))
    }
}

@Suite struct FusionOrdreSectionsTests {
    @Test func fusionIgnoreAbsentsEtDoublonsPuisAjouteNouveaux() {
        #expect(SidebarSectionOrder.merged(saved: ["b", "absent", "b", "a"], present: ["a", "b", "c", "d"]) == ["b", "a", "c", "d"])
        #expect(SidebarSectionOrder.merged(saved: [], present: ["pinned", "favorites", "root", "external"]) == ["pinned", "favorites", "root", "external"])
    }
    @Test func deplacementAvantApresEtBornes() {
        #expect(SidebarSectionOrder.moving("a", to: 3, in: ["a", "b", "c"]) == ["b", "c", "a"])
        #expect(SidebarSectionOrder.moving("c", to: 0, in: ["a", "b", "c"]) == ["c", "a", "b"])
        #expect(SidebarSectionOrder.moving("b", to: 2, in: ["a", "b", "c"]) == ["a", "b", "c"])
        #expect(SidebarSectionOrder.moving("absent", to: 1, in: ["a"]) == ["a"])
        #expect(SidebarSectionOrder.moving("a", to: -1, in: ["a"]) == ["a"])
        #expect(SidebarSectionOrder.moving("a", to: 2, in: ["a"]) == ["a"])
    }
    @Test func frontiereDeDepotRameneALaRacine() {
        // item nil : garde l'index s'il est dans 0...count.
        #expect(SidebarSectionOrder.dropBoundary(from: 0, section: nil, index: 0, count: 3) == 0)
        #expect(SidebarSectionOrder.dropBoundary(from: 0, section: nil, index: 3, count: 3) == 3)
        #expect(SidebarSectionOrder.dropBoundary(from: 0, section: nil, index: -1, count: 3) == nil)
        #expect(SidebarSectionOrder.dropBoundary(from: 0, section: nil, index: 4, count: 3) == nil)
        // Sur l'en-tête de la section s : s + 1 si la section vient d'au-dessus, s si elle vient d'en dessous.
        #expect(SidebarSectionOrder.dropBoundary(from: 0, section: 1, isSectionHeader: true, index: NSOutlineViewDropOnItemIndex, count: 3) == 2)
        #expect(SidebarSectionOrder.dropBoundary(from: 2, section: 1, isSectionHeader: true, index: NSOutlineViewDropOnItemIndex, count: 3) == 1)
        // Dans une section (rang d'enfant ou ligne interne) : toujours après cette section (s + 1).
        #expect(SidebarSectionOrder.dropBoundary(from: 0, section: 1, isSectionHeader: true, index: 0, count: 3) == 2)
        #expect(SidebarSectionOrder.dropBoundary(from: 2, section: 1, isSectionHeader: true, index: 4, count: 3) == 2)
        #expect(SidebarSectionOrder.dropBoundary(from: 2, section: 1, isSectionHeader: false, index: NSOutlineViewDropOnItemIndex, count: 3) == 2)
        #expect(SidebarSectionOrder.dropBoundary(from: 0, section: 2, isSectionHeader: false, index: 0, count: 3) == 3)
        // Bornes invalides.
        #expect(SidebarSectionOrder.dropBoundary(from: -1, section: 0, index: 0, count: 3) == nil)
        #expect(SidebarSectionOrder.dropBoundary(from: 0, section: 3, index: 0, count: 3) == nil)
    }
}
