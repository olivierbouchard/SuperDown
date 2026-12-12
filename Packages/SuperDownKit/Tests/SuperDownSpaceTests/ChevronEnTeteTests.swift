import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Tous les en-têtes retrouvent leur chevron et leur état replié local (Q137).
@MainActor @Suite(.serialized) struct ChevronEnTeteTests {
    private func fenetre(_ t: SpaceTemp) -> SpaceWindowController {
        let c = SpaceWindowController(space: t.space, theme: EditorTheme())
        c.window?.appearance = NSAppearance(named: .darkAqua)
        c.window?.setFrame(NSRect(x: 0, y: 0, width: 1000, height: 700), display: false)
        c.window?.contentView?.layoutSubtreeIfNeeded()
        c.sidebar.outline.layoutSubtreeIfNeeded()
        return c
    }

    /// Le chevron de la ligne : celui de la liste pour un dossier, le nôtre pour un en-tête.
    private func chevron(_ o: NSOutlineView, _ r: Int) -> NSButton? {
        o.rowView(atRow: r, makeIfNecessary: false)?.subviews.compactMap { $0 as? NSButton }
            .first { $0.identifier == NSOutlineView.disclosureButtonIdentifier || $0.identifier == SidebarRowView.sectionChevronIdentifier }
    }

    private func ligne(_ o: NSOutlineView, titre: String) -> Int? {
        (0..<o.numberOfRows).first { (o.view(atColumn: 0, row: $0, makeIfNecessary: true) as? SidebarCell)?.textField?.stringValue == titre }
    }

    private func ligneDuSpace(_ o: NSOutlineView) -> Int {
        (0..<o.numberOfRows).first {
            if case .locationSection = (o.item(atRow: $0) as? SidebarItem)?.kind { return true } else { return false }
        }!
    }

    /// Ce que dessine le bouton, recadré sur son encre : (largeur, hauteur, masque des pixels dessinés).
    private func dessin(_ b: NSButton) -> (Int, Int, [Bool]) {
        let rep = b.bitmapImageRepForCachingDisplay(in: b.bounds)!
        b.cacheDisplay(in: b.bounds, to: rep)
        var x0 = Int.max, y0 = Int.max, x1 = -1, y1 = -1
        for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide where rep.colorAt(x: x, y: y)!.alphaComponent > 0.3 {
            x0 = min(x0, x); y0 = min(y0, y); x1 = max(x1, x); y1 = max(y1, y)
        }}
        guard x1 >= 0 else { return (0, 0, []) }
        var masque: [Bool] = []
        for y in y0...y1 { for x in x0...x1 { masque.append(rep.colorAt(x: x, y: y)!.alphaComponent > 0.3) } }
        return (x1 - x0 + 1, y1 - y0 + 1, masque)
    }

    @Test func lEnTeteDuSpaceSeReplieEtSeDeplie() throws {
        let t = try SpaceTemp(["Code Notes/A.md": "a", "B.md": "b"])
        let c = fenetre(t)
        let o = c.sidebar.outline
        let r = ligneDuSpace(o)
        let section = try #require(o.item(atRow: r) as? SidebarItem)
        let bouton = try #require(chevron(o, r))
        bouton.performClick(nil)
        #expect(!o.isItemExpanded(section))
        #expect(ligne(o, titre: "B") == nil)
        #expect(t.space.expanded.contains("collapsed:" + section.key))
        c.sidebar.activate(section, newTab: false)
        #expect(o.isItemExpanded(section))
        #expect(ligne(o, titre: "B") != nil)
        #expect(!t.space.expanded.contains("collapsed:" + section.key))
        o.collapseItem(section, collapseChildren: true)
        #expect(!o.isItemExpanded(section))
        o.expandItem(section)
        #expect(o.isItemExpanded(section))
    }

    @Test func unSpaceEnregistreReplieResteReplie() throws {
        let t = try SpaceTemp(["B.md": "b"])
        let cle = "collapsed:section:" + t.space.root.url.path
        t.space.expanded.insert(cle)
        let c = fenetre(t)
        let o = c.sidebar.outline
        #expect(!o.isItemExpanded(o.item(atRow: ligneDuSpace(o))))
        #expect(ligne(o, titre: "B") == nil)
    }

    @Test func emplacementAjouteSeReplieAussi() throws {
        let t = try SpaceTemp(["B.md": "b"])
        let externe = try SpaceTemp(["Externe.md": "e"])
        #expect(t.space.addExternal(externe.url))
        let c = fenetre(t)
        let section = try #require(c.sidebar.sections.last)
        #expect(section.isCollapsibleSection)
        c.sidebar.activate(section, newTab: false)
        #expect(!c.sidebar.outline.isItemExpanded(section))
        #expect(t.space.expanded.contains("collapsed:" + section.key))
    }

    /// La section « Pinned » garde son chevron à gauche, dans la colonne des dossiers, et se replie toujours.
    @Test func pinnedGardeSonChevron() throws {
        let store = SpaceStore(defaults: AppDefaults.temporary())
        let t = try SpaceTemp(["Code Notes/A.md": "a", "B.md": "b"], store: store)
        store.pin(t.url.appendingPathComponent("B.md"))
        defer { store.pinnedCollapsed = false }
        let c = fenetre(t)
        let o = c.sidebar.outline
        let pinned = try #require((0..<o.numberOfRows).first {
            if case .pinnedSection = (o.item(atRow: $0) as? SidebarItem)?.kind { return true } else { return false }
        })
        let aGauche = try #require(chevron(o, pinned), "Pinned a perdu son chevron")
        let dossier = try #require(ligne(o, titre: "Code Notes"))
        let duDossier = try #require(chevron(o, dossier))
        let a = aGauche.convert(aGauche.bounds, to: o), d = duDossier.convert(duDossier.bounds, to: o)
        #expect(a.minX == d.minX && a.width == d.width)
        #expect(abs(a.midY - o.rect(ofRow: pinned).midY) <= 0.5)
        // Même dessin que le chevron d'un dossier ouvert.
        o.expandItem(o.item(atRow: dossier))
        let rouvert = try #require(ligne(o, titre: "Code Notes"))
        let ouvert = try #require(chevron(o, rouvert))
        #expect(dessin(aGauche) == dessin(ouvert))
        // Son titre est à droite de son chevron, comme les autres en-têtes (Q137).
        let titre = try #require((o.view(atColumn: 0, row: pinned, makeIfNecessary: false) as? SidebarCell)?.textField)
        #expect(titre.convert(titre.bounds, to: o).minX >= a.maxX, "le titre de Pinned passe sous son chevron")
        aGauche.performClick(nil)
        #expect(!o.isItemExpanded(o.item(atRow: pinned)) && store.pinnedCollapsed)
    }
}
