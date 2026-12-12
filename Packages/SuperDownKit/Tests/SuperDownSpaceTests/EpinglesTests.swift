import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Issue #10 : des éléments épinglés communs à tous les Spaces, en section « Pinned » tout en haut de la barre latérale.
/// Chaque test a son propre registre (préférences jetables) : ses épinglés n'apparaissent pas dans les autres tests.
@MainActor @Suite(.serialized) struct EpinglesTests {
    let nom = UUID().uuidString
    let store: SpaceStore

    init() { store = SpaceStore(defaults: AppDefaults.temporary(name: nom)) }

    func registreRelu() -> SpaceStore { SpaceStore(defaults: AppDefaults.temporary(name: nom)) }

    func chemin(_ u: URL?) -> String? { u?.standardizedFileURL.resolvingSymlinksInPath().path }

    // MARK: Le registre des épinglés

    @Test func epinglerRetirerEtRetenir() throws {
        defer { AppDefaults.erase(nom) }
        let t = try SpaceTemp(["A.md": "a", "Dossier/": "", "notes.txt": "n", "code.py": "x"], store: store)
        let a = t.url.appendingPathComponent("A.md")
        let dossier = t.url.appendingPathComponent("Dossier")
        let notes = t.url.appendingPathComponent("notes.txt")
        store.pin(a)
        store.pin(dossier)
        store.pin(notes)
        store.pin(a)
        #expect(store.pinned.map { chemin($0.url) } == [a, dossier, notes].map(chemin), "dans l'ordre, sans doublon")
        #expect(store.isPinned(dossier))
        store.unpin(dossier)
        #expect(!store.isPinned(dossier))
        let relu = registreRelu()
        #expect(relu.pinned.map { chemin($0.url) } == [a, notes].map(chemin), "rangés dans les préférences de l'app")
        #expect(relu.pinned.allSatisfy { $0.bookmark != nil }, "en signets")
        #expect(!FileManager.default.fileExists(atPath: t.url.appendingPathComponent(".superdown").path),
                "rien dans le dossier du Space")
    }

    @Test func reordonner() throws {
        defer { AppDefaults.erase(nom) }
        let t = try SpaceTemp(["A.md": "a", "B.md": "b", "C.md": "c"], store: store)
        let (a, b, c) = (t.url.appendingPathComponent("A.md"), t.url.appendingPathComponent("B.md"), t.url.appendingPathComponent("C.md"))
        for u in [a, b, c] { store.pin(u) }
        store.movePinned(from: 0, to: 3)
        #expect(store.pinned.map { chemin($0.url) } == [b, c, a].map(chemin), "A au bout")
        store.movePinned(from: 2, to: 0)
        #expect(store.pinned.map { chemin($0.url) } == [a, b, c].map(chemin), "A revient en tête")
        store.pin(c, at: 0)
        #expect(store.pinned.map { chemin($0.url) } == [c, a, b].map(chemin), "déjà épinglé : déplacé")
        #expect(registreRelu().pinned.map { chemin($0.url) } == [c, a, b].map(chemin))
    }

    @Test func suitUnFichierRenommeOuDeplace() throws {
        defer { AppDefaults.erase(nom) }
        let t = try SpaceTemp(["A.md": "a", "Ailleurs/": ""], store: store)
        let a = t.url.appendingPathComponent("A.md")
        store.pin(a)
        let nouveau = t.url.appendingPathComponent("Ailleurs/Renommé.md")
        try FileManager.default.moveItem(at: a, to: nouveau)
        store.refreshPinned()
        #expect(chemin(store.pinned.first?.url) == chemin(nouveau), "pendant que l'app tourne")
        try FileManager.default.moveItem(at: nouveau, to: t.url.appendingPathComponent("B.md"))
        #expect(chemin(registreRelu().pinned.first?.url) == chemin(t.url.appendingPathComponent("B.md")), "au lancement suivant")
    }

    @Test func introuvableResteGriseEtSeRetire() throws {
        defer { AppDefaults.erase(nom) }
        let t = try SpaceTemp(["A.md": "a"], store: store)
        let a = t.url.appendingPathComponent("A.md")
        store.pin(a)
        try FileManager.default.removeItem(at: a)
        store.refreshPinned()
        #expect(store.pinned.count == 1 && store.pinned.first?.available == false, "gardé, introuvable")
        t.fenetre.sidebar.reload()
        #expect(t.lignes.first == "[Pinned]")
        #expect(t.lignes.contains("📌 A (missing)"))
        let ligne = try #require(t.ligneEpinglee("A"))
        let o = t.fenetre.sidebar.outline
        let cellule = try #require(o.view(atColumn: 0, row: o.row(forItem: ligne), makeIfNecessary: true) as? SidebarCell)
        #expect(cellule.textField?.stringValue == "A — missing", "grisé, comme un emplacement absent")
        #expect(cellule.textField?.textColor == .tertiaryLabelColor)
        let menu = NSMenu()
        t.fenetre.sidebar.fill(menu, for: ligne)
        #expect(menu.items.map(\.title) == ["Unpin"], "seulement retirer")
        menu.items.first?.performAction()
        #expect(store.pinned.isEmpty)
    }

    @Test func pageMiseALaCorbeilleNEstPasSuivieDansLaCorbeille() throws {
        defer { AppDefaults.erase(nom) }
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"], store: store)
        let a = t.url.appendingPathComponent("A.md")
        store.pin(a)
        let corbeille = t.url.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: corbeille, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: a, to: corbeille.appendingPathComponent("A.md"))
        store.refreshPinned()
        #expect(store.pinned.first?.available == false, "une page jetée n'est pas suivie dans la corbeille")
        let b = t.url.appendingPathComponent("B.md")
        store.pin(b)
        let noeud = try #require(t.element("B")?.node)
        t.fenetre.sidebar.trash(noeud)
        #expect(!store.isPinned(b), "supprimée depuis la barre : retirée des épinglés, comme des favoris")
    }

    // MARK: La section « Pinned »

    @Test func sectionEnHautCommuneATousLesSpaces() throws {
        defer { AppDefaults.erase(nom) }
        let a = try SpaceTemp(["Page.md": "p", "Dossier/": "", "notes.txt": "n", "Favori.md": "f"], store: store)
        let b = try SpaceTemp(["B.md": "b"], store: store)
        #expect(!a.lignes.contains("[Pinned]"), "cachée quand elle est vide")
        try a.space.setFavorite(a.url.appendingPathComponent("Favori.md"), true)
        store.pin(a.url.appendingPathComponent("Page.md"))
        store.pin(a.url.appendingPathComponent("Dossier"))
        store.pin(a.url.appendingPathComponent("notes.txt"))
        #expect(Array(a.lignes.prefix(5)) == ["[Pinned]", "📌 Page", "📌 Dossier", "📌 notes.txt", "[Favorites]"],
                "tout en haut, au-dessus des favoris du Space")
        #expect(Array(b.lignes.prefix(4)) == ["[Pinned]", "📌 Page", "📌 Dossier", "📌 notes.txt"], "dans l'autre Space aussi")
        let section = try #require(b.fenetre.sidebar.outline.item(atRow: 0) as? SidebarItem)
        b.fenetre.sidebar.outline.collapseItem(section)
        #expect(b.lignes.first == "[Pinned]" && !b.lignes.contains("📌 Page"), "repliable")
        b.fenetre.sidebar.reload()
        #expect(!b.lignes.contains("📌 Page"), "reste repliée")
        b.fenetre.sidebar.outline.expandItem(section)
        store.unpin(a.url.appendingPathComponent("Page.md"))
        store.unpin(a.url.appendingPathComponent("Dossier"))
        store.unpin(a.url.appendingPathComponent("notes.txt"))
        #expect(!b.lignes.contains("[Pinned]"), "vide : cachée à nouveau")
    }

    @Test func unSeulEtatReplieePourTouteLApp() throws {
        defer { AppDefaults.erase(nom) }
        let a = try SpaceTemp(["A.md": "a"], store: store)
        let b = try SpaceTemp(["B.md": "b"], store: store)
        store.pin(a.url.appendingPathComponent("A.md"))
        #expect(b.lignes.contains("📌 A"))
        let section = try #require(a.fenetre.sidebar.outline.item(atRow: 0) as? SidebarItem)
        a.fenetre.sidebar.outline.collapseItem(section)
        #expect(store.pinnedCollapsed)
        #expect(!a.space.expanded.contains("collapsed:section:pinned"), "pas retenu par Space")
        #expect(b.lignes.first == "[Pinned]" && !b.lignes.contains("📌 A"), "repliée aussi dans l'autre fenêtre, tout de suite")
        let c = try SpaceTemp(["C.md": "c"], store: store)
        #expect(c.lignes.first == "[Pinned]" && !c.lignes.contains("📌 A"), "et dans une nouvelle fenêtre")
        a.fenetre.switchSpace(to: c.space)
        #expect(!a.lignes.contains("📌 A"), "et en changeant de Space")
        #expect(registreRelu().pinnedCollapsed, "retenu dans les préférences de l'app")
        let sectionB = try #require(b.fenetre.sidebar.outline.item(atRow: 0) as? SidebarItem)
        b.fenetre.sidebar.outline.expandItem(sectionB)
        #expect(!store.pinnedCollapsed)
        #expect(a.lignes.contains("📌 A") && c.lignes.contains("📌 A"), "dépliée partout")
    }

    @Test func iconesDesLignesEpinglees() throws {
        defer { AppDefaults.erase(nom) }
        let t = try SpaceTemp(["Page.md": "p", "Dossier/": "", "code.py": "x"], store: store)
        for n in ["Page.md", "Dossier", "code.py"] { store.pin(t.url.appendingPathComponent(n)) }
        let o = t.fenetre.sidebar.outline
        func cellule(_ nom: String) throws -> SidebarCell {
            let i = try #require(t.ligneEpinglee(nom))
            return try #require(o.view(atColumn: 0, row: o.row(forItem: i), makeIfNecessary: true) as? SidebarCell)
        }
        let page = try #require(try cellule("Page").imageView?.image)
        let dossier = try #require(try cellule("Dossier").imageView?.image)
        #expect(page !== dossier, "une icône par genre d'élément")
        #expect(page.accessibilityDescription == L("Page") || page.isTemplate, "symbole de page")
        #expect(try cellule("code.py").textField?.stringValue == "code.py", "nom avec l'extension")
        #expect(try cellule("Page").textField?.textColor == .labelColor)
        #expect(try cellule("Page").textField?.isEditable == false)
    }

    // MARK: Clic droit

    @Test func menuEpinglerEtRetirer() throws {
        defer { AppDefaults.erase(nom) }
        let t = try SpaceTemp(["Page.md": "p", "Dossier/Sous.md": "s", "notes.txt": "n", "code.swift": "x", "photo.png": "x"],
                              store: store)
        t.fenetre.setShowOtherFiles(true)
        func titres(_ i: SidebarItem) -> [String] {
            let menu = NSMenu()
            t.fenetre.sidebar.fill(menu, for: i)
            return menu.items.map(\.title)
        }
        for nom in ["Page", "Dossier", "notes.txt", "code.swift"] {
            #expect(titres(try #require(t.element(nom))).contains("Pin to All Spaces"), "\(nom)")
        }
        #expect(!titres(try #require(t.element("photo.png"))).contains("Pin to All Spaces"), "un autre fichier : non")
        let menu = NSMenu()
        t.fenetre.sidebar.fill(menu, for: try #require(t.element("Page")))
        menu.items.first { $0.title == "Pin to All Spaces" }?.performAction()
        #expect(store.isPinned(t.url.appendingPathComponent("Page.md")))
        #expect(titres(try #require(t.element("Page"))).contains("Unpin"))
        let ligne = try #require(t.ligneEpinglee("Page"))
        #expect(titres(ligne) == ["Unpin", "Show in Finder"])
    }

    // MARK: Clic sur un épinglé

    @Test func clicOuvreDansLeMemeSpace() throws {
        defer { AppDefaults.erase(nom) }
        let t = try SpaceTemp(["A.md": "texte a", "B.md": "texte b", "Dossier/Sous.md": "s"], store: store)
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        store.pin(t.url.appendingPathComponent("B.md"))
        store.pin(t.url.appendingPathComponent("Dossier"))
        t.fenetre.sidebar.activate(try #require(t.ligneEpinglee("B")), newTab: false)
        #expect(t.fenetre.editor.text == "texte b")
        #expect(t.lignes.contains("  Sous") == false)
        t.fenetre.sidebar.activate(try #require(t.ligneEpinglee("Dossier")), newTab: false)
        #expect(t.lignes.contains("  Sous"), "un dossier se déplie dans la barre de son Space")
        #expect(t.fenetre.editor.text == "texte b", "la page reste ouverte")
    }

    @Test func clicOuvreDansSonSpaceEnChangeantDeSpace() throws {
        defer { AppDefaults.erase(nom) }
        let a = try SpaceTemp(["A.md": "texte a"], store: store)
        let b = try SpaceTemp(["B.md": "texte b", "B2.md": "texte b2"], store: store)
        b.space.lastPage = b.url.appendingPathComponent("B.md")
        let fenetres = SpaceWindows()
        fenetres.bringToFront = { _ in }
        fenetres.register(a.fenetre)
        a.fenetre.open(a.url.appendingPathComponent("A.md"))
        store.pin(b.url.appendingPathComponent("B2.md"))
        a.fenetre.sidebar.activate(try #require(a.ligneEpinglee("B2")), newTab: false)
        #expect(a.fenetre.space.id == b.space.id, "la fenêtre passe au Space de l'élément")
        #expect(a.fenetre.editor.text == "texte b2", "et l'ouvre")
        #expect(a.lignesDe(a.fenetre).first == "[Pinned]")
    }

    @Test func clicAmeDevantLaFenetreQuiMontreDejaSonSpace() throws {
        defer { AppDefaults.erase(nom) }
        let a = try SpaceTemp(["A.md": "texte a"], store: store)
        let b = try SpaceTemp(["B.md": "texte b", "B2.md": "texte b2"], store: store)
        let fenetres = SpaceWindows()
        var devant: SpaceWindowController?
        fenetres.bringToFront = { devant = $0 }
        fenetres.register(a.fenetre)
        fenetres.register(b.fenetre)
        b.fenetre.open(b.url.appendingPathComponent("B.md"))
        store.pin(b.url.appendingPathComponent("B2.md"))
        a.fenetre.sidebar.activate(try #require(a.ligneEpinglee("B2")), newTab: false)
        #expect(devant === b.fenetre)
        #expect(a.fenetre.space.id == a.space.id, "pas deux fenêtres sur le même Space")
        #expect(b.fenetre.editor.text == "texte b2")
    }

    @Test func clicHorsSpaceOuvreCommeUnFichierHorsSpace() throws {
        defer { AppDefaults.erase(nom) }
        let t = try SpaceTemp(["A.md": "a"], store: store)
        let dehors = FileManager.default.temporaryDirectory.appendingPathComponent("hors-space-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dehors, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dehors) }
        let page = dehors.appendingPathComponent("Dehors.md")
        try Data("d".utf8).write(to: page)
        let fenetres = SpaceWindows()
        var ouvert: URL?
        fenetres.openOutsideSpaces = { ouvert = $0 }
        fenetres.register(t.fenetre)
        store.pin(page)
        t.fenetre.sidebar.activate(try #require(t.ligneEpinglee("Dehors")), newTab: false)
        #expect(chemin(ouvert) == chemin(page))
        #expect(t.fenetre.space.id == t.space.id)
    }

    // MARK: Glisser-déposer

    func glisser(_ urls: [URL], depuis source: Any?, pinnedRow: Int? = nil) -> FakeDraggingInfo {
        let pb = NSPasteboard.withUniqueName()
        let item = NSPasteboardItem()
        if let u = urls.first { item.setString(u.absoluteString, forType: .fileURL) }
        if let pinnedRow { item.setString(String(pinnedRow), forType: SidebarController.pinnedRowType) }
        pb.writeObjects([item] + urls.dropFirst().map { $0 as NSURL })
        let info = FakeDraggingInfo(source: source, pasteboard: pb)
        info.draggingSourceOperationMask = source == nil ? [.copy, .link, .generic] : .move
        return info
    }

    @Test func deposerDansLaSectionEpingle() throws {
        defer { AppDefaults.erase(nom) }
        let t = try SpaceTemp(["A.md": "a", "B.md": "b", "Dossier/": ""], store: store)
        let sb = t.fenetre.sidebar
        let o = sb.outline
        store.pin(t.url.appendingPathComponent("A.md"))
        let section = try #require(o.item(atRow: 0) as? SidebarItem)
        // Une page de la barre, déposée avant A : épinglée, sans bouger le fichier.
        let b = t.url.appendingPathComponent("B.md")
        let depot = glisser([b], depuis: o)
        #expect(sb.outlineView(o, validateDrop: depot, proposedItem: section, proposedChildIndex: 0) != [])
        #expect(sb.outlineView(o, acceptDrop: depot, item: section, childIndex: 0))
        #expect(store.pinned.map { chemin($0.url) } == [b, t.url.appendingPathComponent("A.md")].map(chemin))
        #expect(t.existe("B.md"), "le fichier ne bouge pas")
        // Un dossier venu du Finder, déposé sur la section : au bout.
        let dossier = t.url.appendingPathComponent("Dossier")
        let finder = glisser([dossier], depuis: nil)
        #expect(sb.outlineView(o, validateDrop: finder, proposedItem: section, proposedChildIndex: NSOutlineViewDropOnItemIndex) == .link)
        #expect(sb.outlineView(o, acceptDrop: finder, item: section, childIndex: NSOutlineViewDropOnItemIndex))
        #expect(chemin(store.pinned.last?.url) == chemin(dossier))
        // Un fichier qui n'est ni une page, ni un dossier, ni du texte ou du code : refusé.
        let image = t.url.appendingPathComponent("photo.png")
        try Data("x".utf8).write(to: image)
        #expect(sb.outlineView(o, validateDrop: glisser([image], depuis: nil), proposedItem: section, proposedChildIndex: 0) == [])
    }

    @Test func reordonnerEnGlissantDansLaSection() throws {
        defer { AppDefaults.erase(nom) }
        let t = try SpaceTemp(["A.md": "a", "B.md": "b", "C.md": "c", "Dossier/": ""], store: store)
        let sb = t.fenetre.sidebar
        let o = sb.outline
        let (a, b, c) = (t.url.appendingPathComponent("A.md"), t.url.appendingPathComponent("B.md"), t.url.appendingPathComponent("C.md"))
        for u in [a, b, c] { store.pin(u) }
        let section = try #require(o.item(atRow: 0) as? SidebarItem)
        let ligneA = try #require(t.ligneEpinglee("A"))
        let writer = try #require(sb.outlineView(o, pasteboardWriterForItem: ligneA) as? NSPasteboardItem)
        #expect(writer.string(forType: SidebarController.pinnedRowType) == "0")
        let depot = glisser([a], depuis: o, pinnedRow: 0)
        #expect(sb.outlineView(o, validateDrop: depot, proposedItem: section, proposedChildIndex: 3) == .move)
        #expect(sb.outlineView(o, acceptDrop: depot, item: section, childIndex: 3))
        #expect(store.pinned.map { chemin($0.url) } == [b, c, a].map(chemin))
        #expect(Array(t.lignes.prefix(4)) == ["[Pinned]", "📌 B", "📌 C", "📌 A"])
        // Une ligne épinglée glissée sur un dossier de la barre : refusée (le fichier ne doit pas bouger).
        let dossier = try #require(t.element("Dossier"))
        #expect(sb.outlineView(o, validateDrop: glisser([a], depuis: o, pinnedRow: 2), proposedItem: dossier,
                               proposedChildIndex: NSOutlineViewDropOnItemIndex) == [])
        #expect(t.existe("A.md"))
    }
}

extension SpaceTemp {
    /// La ligne épinglée de ce nom, dans la section « Pinned ».
    func ligneEpinglee(_ nom: String) -> SidebarItem? {
        let o = fenetre.sidebar.outline
        return (0..<o.numberOfRows).compactMap { o.item(atRow: $0) as? SidebarItem }.first {
            if case .pinned(let p) = $0.kind { return p.displayName == nom }
            return false
        }
    }
}

extension NSMenuItem {
    /// Lance l'action de l'article, comme un clic.
    func performAction() {
        guard let action else { return }
        NSApp.sendAction(action, to: target, from: self)
    }
}
