import AppKit
import CoreServices
import SuperDownCore
import UniformTypeIdentifiers

/// Une ligne de la barre latérale : un en-tête de section, une page ou un groupe, un favori ou un épinglé.
final class SidebarItem: NSObject {
    enum Kind {
        /// « Pinned » : les éléments épinglés à tous les Spaces (issue #10).
        case pinnedSection
        case pinned(PinnedItem)
        case favoritesSection
        case locationSection(SpaceLocation, isRoot: Bool)
        case node(LibraryNode)
        case favorite(URL)
    }

    var kind: Kind
    let key: String

    init(_ kind: Kind, key: String) {
        self.kind = kind
        self.key = key
    }

    var node: LibraryNode? { if case .node(let n) = kind { n } else { nil } }
    /// Le dossier que cette ligne déplie (chemin standardisé, celui des listes de la barre) : un emplacement, ou le
    /// dossier d'une page ou d'un groupe.
    var listedFolder: String? {
        switch kind {
        case .locationSection(let l, _): l.url.standardizedFileURL.path
        case .node(let n): n.folder.standardizedFileURL.path
        default: nil
        }
    }
    var pageURL: URL? {
        switch kind {
        case .node(let n):
            if let f = n.file { return f }
            if DocumentKind(url: n.url) != nil { return n.url }
            return nil
        case .favorite(let u): return u
        default: return nil
        }
    }
    var isSection: Bool {
        switch kind {
        case .pinnedSection, .favoritesSection, .locationSection: true
        default: false
        }
    }
    /// Tous les en-têtes se replient avec le même chevron à gauche (Q137).
    var isCollapsibleSection: Bool { isSection }
}

/// La barre latérale d'un Space : le sélecteur de Space en haut, puis les sections (Pinned, commune à tous les Spaces ;
/// Favorites, dossier principal, emplacements externes), et la rangée des Spaces en bas. Un dossier n'est lu qu'au
/// moment où on le déplie ; les changements sur le disque arrivent par FSEvents.
public final class SidebarController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate,
    NSTextFieldDelegate {
    public private(set) var space: Space
    let outline = SidebarOutlineView()
    private let scroll = NSScrollView()
    let spaceBar = SpaceBar()
    /// Le champ de recherche dans tout le Space et sa liste de résultats (issue #15, `SidebarSearch.swift`).
    let search = SidebarSearch()
    private var iconPopover: NSPopover?
    private var items: [String: SidebarItem] = [:]
    private var listings: [String: [SidebarItem]] = [:]
    private var stream: FSEventStreamRef?
    private var restoringExpansion = false
    private var didFirstReload = false
    /// Le filtre par type, en haut à droite (issue #15).
    let typeFilter = SidebarTypeFilter()

    /// Ouvrir une page (`newTab` : ⌘-clic).
    public var onOpen: ((URL, _ newTab: Bool) -> Void)?
    /// Ouvrir un élément épinglé (il peut être dans un autre Space, ou hors de tout Space).
    public var onOpenPinned: ((URL) -> Void)?
    /// Les familles de fichiers dont la visionneuse est active (Settings › Viewers).
    public var enabledViewers: () -> Set<ViewerFamily> = { SpaceWindows.shared.enabledViewers }
    /// Le menu du sélecteur de Space (fourni par l'app : la liste des Spaces, New Space…).
    public var spaceMenuProvider: (() -> NSMenu)?
    /// Une page a changé de chemin (renommée, déplacée) depuis la barre.
    public var onMoved: ((URL, URL) -> Void)?
    /// Une page, un dossier ou un autre fichier vient d'être renommé ou déplacé par la barre latérale (ou le titre) :
    /// avant, après. Appelé après `onMoved`.
    var onNodeMoved: ((LibraryNode, LibraryNode) -> Void)?
    /// Un clic sur une icône de la rangée du bas : passer à ce Space.
    public var onSelectSpace: ((Space) -> Void)?
    /// Montrer un autre fichier (visionneuse) à la place de la page.
    public var onOpenFile: ((URL) -> Void)?
    /// Un autre fichier a été mis à la corbeille depuis la barre.
    public var onFileTrashed: ((URL) -> Void)?
    /// La page affichée, surlignée dans la barre.
    public var currentPage: URL? { didSet { selectedFile = nil; selectCurrent(reveal: true) } }
    /// L'autre fichier choisi d'un clic : il est surligné à la place de la page, sans rien ouvrir.
    private(set) var selectedFile: URL?

    public init(space: Space) {
        self.space = space
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    public override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 600))

        let column = NSTableColumn(identifier: .init("main"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.rowSizeStyle = .default
        outline.floatsGroupRows = false
        outline.indentationPerLevel = 14
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(clicked(_:))
        outline.doubleAction = #selector(doubleClicked(_:))
        outline.registerForDraggedTypes([.fileURL, Self.sectionType])
        outline.setDraggingSourceOperationMask(.move, forLocal: true)
        outline.setDraggingSourceOperationMask(.copy, forLocal: false)
        outline.controller = self
        outline.setAccessibilityIdentifier("Sidebar")
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu

        scroll.documentView = outline
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled(_:)), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        spaceBar.translatesAutoresizingMaskIntoConstraints = false
        spaceBar.onSelect = { [weak self] id in
            guard let self, let s = self.store.space(id: id) else { return }
            self.onSelectSpace?(s)
        }
        spaceBar.onChangeIcon = { [weak self] id, anchor in
            guard let self, let s = self.store.space(id: id) else { return }
            self.showIconPicker(for: s, from: anchor)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(spacesChanged(_:)), name: SpaceStore.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(pinnedChanged(_:)), name: SpaceStore.pinnedChanged, object: nil)
        // La roue dentée du bas ouvre le menu du Space (plus de sélecteur en haut de la barre).
        spaceBar.gear.target = self
        spaceBar.gear.action = #selector(showSpaceMenu(_:))
        root.addSubview(scroll)
        root.addSubview(spaceBar)
        search.install(in: root, over: scroll, sidebar: self)
        typeFilter.install(sidebar: self)
        // En haut de la carte, la recherche sur toute la largeur ; l'icône de filtre par type est dans le champ, à droite
        // (bouton d'accessoire) ; le champ lui réserve sa place seulement quand elle est visible.
        let champ = search.field
        champ.addSubview(typeFilter.button)
        root.addSubview(champ)
        let reserver: () -> Void = { [weak champ, weak typeFilter] in
            guard let champ, let typeFilter else { return }
            champ.reserveADroite = typeFilter.button.isHidden ? 0 : 26
        }
        typeFilter.onVisibilityChange = reserver
        reserver()
        NSLayoutConstraint.activate([
            champ.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 8),
            champ.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            champ.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            typeFilter.button.trailingAnchor.constraint(equalTo: champ.trailingAnchor, constant: -6),
            typeFilter.button.centerYAnchor.constraint(equalTo: champ.centerYAnchor),
            typeFilter.button.widthAnchor.constraint(equalToConstant: 20),
            typeFilter.button.heightAnchor.constraint(equalToConstant: 20),
            scroll.topAnchor.constraint(equalTo: search.field.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: spaceBar.topAnchor),
            spaceBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            spaceBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            spaceBar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -4),
        ])
        view = root
        updateSpaceBar()
        store.refreshPinned()
        reload()
        startWatching()
    }

    /// La liste défile : les boutons suivent la ligne sous la souris.
    @objc func scrolled(_ note: Notification) { outline.updateHover() }

    isolated deinit {
        stopWatching()
    }

    /// Le Space a changé (dossier ajouté ou retiré, renommé) : relire et surveiller ses dossiers.
    public func spaceChanged() {
        typeFilter.spaceChanged()
        reload()
        startWatching()
    }

    func updateSpaceBar() {
        spaceBar.update(SpaceBarItem.items(spaces: store.spaces, current: space))
    }

    private var store: SpaceStore { space.store ?? .shared }

    /// Un Space a été ajouté, retiré, renommé ou a changé d'icône : la rangée du bas suit.
    @objc func spacesChanged(_ note: Notification) { updateSpaceBar() }

    /// Un élément a été épinglé, retiré ou déplacé (dans cette fenêtre ou une autre) : la section « Pinned » suit.
    @objc func pinnedChanged(_ note: Notification) {
        guard (note.object as? SpaceStore) === store, !foldingPinned else { return }
        reload()
    }

    /// Cette barre replie ou déplie elle-même « Pinned » : elle n'a pas à se relire, les autres oui.
    private var foldingPinned = false

    /// « Pinned » repliée ou dépliée : un seul état pour toute l'app (Q34), suivi par toutes les fenêtres.
    private func setPinnedCollapsed(_ collapsed: Bool) {
        foldingPinned = true
        store.pinnedCollapsed = collapsed
        foldingPinned = false
    }

    /// Passe la barre latérale à un autre Space (dans la même fenêtre, issue #11). Les lignes du Space quitté ne
    /// sont pas gardées en mémoire ; seuls ses dossiers dépliés, retenus par le Space, restent.
    public func setSpace(_ newSpace: Space) {
        guard newSpace.id != space.id else { return }
        iconPopover?.close()
        search.end()
        space = newSpace
        items.removeAll()
        listings.removeAll()
        selectedFile = nil
        typeFilter.spaceChanged()
        reload()
        startWatching()
    }

    /// Les lignes gardées en cache (pour vérifier qu'un changement de Space les libère).
    var cachedEntryCount: Int { items.count + listings.count }

    /// Où s'ouvre la bulle du sélecteur d'icône : sur `anchor` (une icône de la rangée du bas, clic droit), sinon sur la
    /// roue dentée (« Change Icon… » de son menu) ; au-dessus, dans les deux cas.
    func iconPickerAnchor(_ anchor: NSView?) -> (NSView, NSRectEdge) {
        (anchor ?? spaceBar.gear, .minY)
    }

    /// Le sélecteur d'icône de `target`, dans une bulle au-dessus de `anchor` (au-dessus de la roue dentée sinon).
    public func showIconPicker(for target: Space, from anchor: NSView? = nil) {
        iconPopover?.close()
        let picker = SpaceIconPicker(current: target.iconName)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = picker
        picker.onPick = { [weak self, weak popover] name in
            do {
                try target.setIcon(name)
                (target.store ?? .shared).save()
            } catch {
                NSSound.beep()
            }
            popover?.close()
            self?.iconPopover = nil
        }
        iconPopover = popover
        let (view, edge) = iconPickerAnchor(anchor)
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: edge)
        view.window?.makeFirstResponder(picker.search)
    }

    // MARK: Données

    func item(_ kind: SidebarItem.Kind, key: String) -> SidebarItem {
        if let i = items[key] {
            i.kind = kind
            return i
        }
        let i = SidebarItem(kind, key: key)
        items[key] = i
        return i
    }

    var sections: [SidebarItem] {
        var out: [SidebarItem] = []
        if !store.pinned.isEmpty { out.append(item(.pinnedSection, key: "section:pinned")) }
        if !space.favoriteURLs.isEmpty { out.append(item(.favoritesSection, key: "section:favorites")) }
        out.append(item(.locationSection(space.root, isRoot: true), key: "section:" + space.root.url.path))
        for l in space.externals { out.append(item(.locationSection(l, isRoot: false), key: "section:" + l.url.path)) }
        let byKey = Dictionary(uniqueKeysWithValues: out.map { ($0.key, $0) })
        return orderedSectionKeys.compactMap { byKey[$0] }
    }

    /// Inclut Pinned et Favorites même vides : leur position appartient au Space (Q136).
    private var orderedSectionKeys: [String] {
        let defaults = ["section:pinned", "section:favorites", "section:" + space.root.url.path]
            + space.externals.map { "section:" + $0.url.path }
        return SidebarSectionOrder.merged(saved: space.sectionOrder, present: defaults)
    }

    /// Le nombre de dossiers lus pour la barre (pour les tests).
    private(set) var listingsBuilt = 0

    func listing(_ folder: URL) -> [SidebarItem] {
        let key = folder.standardizedFileURL.path
        if let l = listings[key] { return l }
        listingsBuilt += 1
        let l = typeFilter.filtered(Library.children(of: folder, filter: space.libraryFilter)).map { item(.node($0), key: "node:" + $0.url.standardizedFileURL.path) }
        listings[key] = l
        return l
    }

    func children(of item: SidebarItem?) -> [SidebarItem] {
        guard let item else { return sections }
        switch item.kind {
        case .pinnedSection: return store.pinned.map { self.item(.pinned($0), key: "pin:" + $0.url.path) }
        case .pinned: return []
        case .favoritesSection: return space.favoriteURLs.map { self.item(.favorite($0), key: "fav:" + $0.path) }
        case .locationSection(let l, _): return l.available ? listing(l.url) : []
        case .node(let n): return n.hasChildren ? listing(n.folder) : []
        case .favorite: return []
        }
    }

    public func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        children(of: item as? SidebarItem).count
    }

    public func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        children(of: item as? SidebarItem)[index]
    }

    public func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let i = item as? SidebarItem else { return false }
        switch i.kind {
        case .pinnedSection, .favoritesSection: return true
        case .locationSection(let l, _): return l.available
        case .node(let n): return n.hasChildren
        case .favorite, .pinned: return false
        }
    }

    public func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        (item as? SidebarItem)?.isSection == true
    }

    /// Les sections suivent toutes le même repli (← et ⌘← passent aussi par ici).
    public func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool {
        guard let i = item as? SidebarItem, i.isSection else { return true }
        return i.isCollapsibleSection
    }

    /// Les en-têtes de section ont la hauteur de leur titre (plus gros que les lignes) ; les autres lignes gardent la
    /// leur (`rowHeight`).
    public func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        (item as? SidebarItem)?.isSection == true ? SidebarCell.headerRowHeight : outlineView.rowHeight
    }

    public func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        (item as? SidebarItem)?.isSection == false
    }

    // MARK: Lignes

    public func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let i = item as? SidebarItem else { return nil }
        let cell = (outlineView.makeView(withIdentifier: .init("cell"), owner: self) as? SidebarCell) ?? SidebarCell()
        cell.identifier = .init("cell")
        cell.textField?.delegate = self
        cell.configure(i, sidebar: self)
        return cell
    }

    public func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        SidebarRowView()
    }

    /// Une ligne apparaît (défilement, dépliage) peut-être sous la souris immobile.
    public func outlineView(_ outlineView: NSOutlineView, didAdd rowView: NSTableRowView, forRow row: Int) {
        self.outline.updateHover()
        self.outline.alignSectionHeaders()
    }

    // MARK: Dépliage (retenu par Space ; « Pinned » : pour toute l'app)

    public func outlineViewItemDidExpand(_ notification: Notification) {
        outline.alignSectionHeaders()
        guard !restoringExpansion, let i = notification.userInfo?["NSObject"] as? SidebarItem else { return }
        if case .pinnedSection = i.kind { return setPinnedCollapsed(false) }
        if i.isSection { space.expanded.remove("collapsed:" + i.key) } else { space.expanded.insert(i.key) }
        store.save()
        selectCurrent(reveal: false)
    }

    public func outlineViewItemDidCollapse(_ notification: Notification) {
        outline.alignSectionHeaders()
        guard !restoringExpansion, let i = notification.userInfo?["NSObject"] as? SidebarItem else { return }
        if case .pinnedSection = i.kind { return setPinnedCollapsed(true) }
        if i.isSection { space.expanded.insert("collapsed:" + i.key) } else { space.expanded.remove(i.key) }
        store.save()
    }

    /// Relit la barre (après un changement sur le disque) en gardant les dossiers dépliés et la page surlignée.
    public func reload() {
        listings.removeAll()
        restoringExpansion = true
        outline.reloadData()
        expandSaved(nil)
        restoringExpansion = false
        selectCurrent(reveal: !didFirstReload)
        didFirstReload = true
        updateSpaceBar()
        outline.updateHover()
    }

    private func expandSaved(_ parent: SidebarItem?) {
        for child in children(of: parent) {
            let expand = if case .pinnedSection = child.kind { !store.pinnedCollapsed }
                // Les sections utilisent le même état local de repli.
                else if child.isSection { !child.isCollapsibleSection || !space.expanded.contains("collapsed:" + child.key) }
                else { space.expanded.contains(child.key) }
            if outline.isExpandable(child), expand {
                outline.expandItem(child)
                expandSaved(child)
            } else if outline.isItemExpanded(child) {
                // Repliée ailleurs (« Pinned » dans une autre fenêtre) : la ligne gardée en cache se replie aussi.
                outline.collapseItem(child)
            }
        }
    }

    /// Surligne un autre fichier à la place de la page.
    func select(file: URL) {
        selectedFile = file
        selectCurrent(reveal: false)
    }

    /// Surligne la page affichée. Avec `reveal`, ses dossiers parents se déplient au besoin (une page vient d'être
    /// ouverte) ; sans, un dossier refermé par l'utilisateur reste fermé (rechargement de la liste).
    func selectCurrent(reveal: Bool) {
        guard isViewLoaded else { return }
        if let file = selectedFile, let i = items["node:" + file.standardizedFileURL.path], outline.row(forItem: i) >= 0 {
            outline.selectRowIndexes([outline.row(forItem: i)], byExtendingSelection: false)
            return
        }
        guard let page = currentPage else {
            outline.deselectAll(nil)
            return
        }
        let key = "node:" + page.standardizedFileURL.path
        if reveal, items[key] == nil || outline.row(forItem: items[key]) < 0 {
            // Déplier le chemin jusqu'à la page.
            var folders: [URL] = []
            var u = page.deletingLastPathComponent()
            while let l = space.location(containing: u), u.standardizedFileURL.path != l.url.standardizedFileURL.path {
                folders.insert(u, at: 0)
                u = u.deletingLastPathComponent()
            }
            for f in folders {
                if let node = Library.node(for: f, filter: space.libraryFilter), let i = items["node:" + node.url.standardizedFileURL.path] { outline.expandItem(i) }
            }
        }
        if let i = items[key] {
            let row = outline.row(forItem: i)
            if row >= 0 {
                outline.selectRowIndexes([row], byExtendingSelection: false)
                if reveal { outline.scrollRowToVisible(row) }
                return
            }
        }
        outline.deselectAll(nil)
    }

    // MARK: Clics

    @objc func clicked(_ sender: Any?) {
        let row = outline.clickedRow
        guard row >= 0, let i = outline.item(atRow: row) as? SidebarItem else { return }
        activate(i, newTab: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
    }

    /// Un clic sur une ligne : une page s'ouvre, un groupe se plie ou se déplie, un autre fichier s'affiche à la
    /// place de la page (visionneuse).
    func activate(_ i: SidebarItem, newTab: Bool) {
        if i.isCollapsibleSection {
            outline.isItemExpanded(i) ? outline.collapseItem(i) : outline.expandItem(i)
        } else if case .pinned(let p) = i.kind {
            openPinned(p)
        } else if let url = i.pageURL {
            selectedFile = nil
            onOpen?(url, newTab)
        } else if case .node(let n) = i.kind, n.kind == .file {
            if let onOpenFile { onOpenFile(n.url) } else { select(file: n.url) }
        } else if case .node(let n) = i.kind, n.kind == .group, n.hasChildren {
            outline.isItemExpanded(i) ? outline.collapseItem(i) : outline.expandItem(i)
        }
    }

    /// Un épinglé introuvable est d'abord cherché par son signet (renommé ou déplacé ailleurs que dans ce Space).
    func openPinned(_ p: PinnedItem) {
        var p = p
        if !p.available {
            store.refreshPinned()
            guard let found = store.pinned.first(where: { $0.bookmark == p.bookmark }), found.available else {
                NSSound.beep()
                return
            }
            p = found
        }
        selectedFile = nil
        onOpenPinned?(p.url)
    }

    /// Montre un dossier du Space : ses dossiers parents et lui-même dépliés, sa ligne choisie et visible.
    func reveal(_ folder: URL) {
        var chain: [URL] = []
        var u = folder
        while let l = space.location(containing: u), u.standardizedFileURL.path != l.url.standardizedFileURL.path {
            chain.insert(u, at: 0)
            u = u.deletingLastPathComponent()
        }
        var last: SidebarItem?
        for f in chain {
            guard let node = Library.node(for: f, filter: space.libraryFilter),
                  let i = items["node:" + node.url.standardizedFileURL.path] else { break }
            outline.expandItem(i)
            last = i
        }
        guard let last, case let row = outline.row(forItem: last), row >= 0 else { return }
        outline.selectRowIndexes([row], byExtendingSelection: false)
        outline.scrollRowToVisible(row)
    }

    /// Double-clic : une page ou un groupe se renomme seulement si le double-clic est sur le texte du nom,
    /// un autre fichier s'ouvre dans l'app par défaut de macOS.
    @objc func doubleClicked(_ sender: Any?) {
        let row = outline.clickedRow
        guard row >= 0 else { return }
        let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCell
        let pointInCell = NSApp.currentEvent.flatMap { cell?.convert($0.locationInWindow, from: nil) }
        let clickCount = NSApp.currentEvent?.clickCount ?? 2
        handleDoubleClick(row: row, pointInCell: pointInCell, clickCount: clickCount, interval: outline.clickInterval)
    }

    /// `interval` : durée mesurée entre les deux appuis de souris (nil : non mesurée, jamais de renommage).
    func handleDoubleClick(row: Int, pointInCell: NSPoint?, clickCount: Int, interval: TimeInterval?) {
        guard row >= 0, let i = outline.item(atRow: row) as? SidebarItem, let n = i.node else { return }
        if n.kind == .file {
            NSWorkspace.shared.open(n.url)
            return
        }
        guard let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCell else { return }
        if let pointInCell {
            guard cell.isPointOnName(pointInCell),
                  SidebarRenameRule.isDoubleClick(clickCount: clickCount, interval: interval) else { return }
        } else {
            guard SidebarRenameRule.isDoubleClick(clickCount: clickCount, interval: interval) else { return }
        }
        beginRename(row: row)
    }

    func beginRename(row: Int) {
        guard let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCell,
              let field = cell.textField, field.isEditable else { return }
        view.window?.makeFirstResponder(field)
        // Un autre fichier : seul le nom est choisi, l'extension reste.
        if let n = cell.item?.node, n.kind == .file, case let stem = (n.title as NSString).deletingPathExtension,
           !stem.isEmpty, stem != n.title {
            field.currentEditor()?.selectedRange = NSRange(location: 0, length: (stem as NSString).length)
        } else {
            field.currentEditor()?.selectAll(nil)
        }
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, let cell = field.superview as? SidebarCell,
              let i = cell.item, let node = i.node else { return }
        if !rename(node, to: field.stringValue) { field.stringValue = node.title }
    }

    /// Renomme une page (et son dossier de sous-pages) ou un autre fichier : depuis la barre latérale ou depuis le titre
    /// de la barre du haut, mêmes règles et mêmes erreurs. Rend faux (après un bip) si le nom est refusé.
    @discardableResult
    func rename(_ node: LibraryNode, to title: String) -> Bool {
        guard title != node.title else { return true }
        do {
            let renamed = try LibraryOperations.rename(node, to: title)
            moved(node, to: renamed)
            return true
        } catch {
            NSSound.beep()
            return false
        }
    }

    func moved(_ old: LibraryNode, to new: LibraryNode) {
        defer { store.refreshPinned() }
        if old.kind == .file, selectedFile?.standardizedFileURL == old.url.standardizedFileURL { selectedFile = new.url }
        if let a = old.file, let b = new.file {
            space.favoriteMoved(from: a, to: b)
            onMoved?(a, b)
            if currentPage?.standardizedFileURL == a.standardizedFileURL { currentPage = b }
        } else if old.kind == .file {
            onMoved?(old.url, new.url)
        }
        if old.folder.path != new.folder.path, space.expanded.contains("node:" + old.url.standardizedFileURL.path) {
            space.expanded.insert("node:" + new.url.standardizedFileURL.path)
        }
        reload()
        onNodeMoved?(old, new)
    }

    // MARK: Gestes (+, ⋯, menu contextuel)

    /// « + » d'une ligne : une sous-page ; « + » d'une section : une page à sa racine.
    func add(in item: SidebarItem) {
        do {
            let url: URL
            switch item.kind {
            case .node(let n): url = try LibraryOperations.createPage(in: n.folder)
            case .locationSection(let l, _): url = try LibraryOperations.createPage(in: l.url)
            default: return
            }
            space.expanded.insert(item.key)
            reload()
            if item.isSection { outline.expandItem(item) }
            onOpen?(url, false)
        } catch {
            NSSound.beep()
        }
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = outline.clickedRow
        guard row >= 0, let i = outline.item(atRow: row) as? SidebarItem else { return }
        fill(menu, for: i)
    }

    func fill(_ menu: NSMenu, for i: SidebarItem) {
        func add(_ title: String, _ action: @escaping () -> Void) {
            let m = NSMenuItem(title: L(title), action: #selector(SidebarMenuAction.run(_:)), keyEquivalent: "")
            let a = SidebarMenuAction(action)
            m.target = a
            m.representedObject = a
            menu.addItem(m)
        }
        switch i.kind {
        case .node(let n):
            if n.kind == .page { add("Add Subpage") { self.add(in: i) } }
            add("Rename") { if let r = Optional(self.outline.row(forItem: i)), r >= 0 { self.beginRename(row: r) } }
            if n.kind == .file {
                menu.addItem(openWithItem(for: n.url))
                addPinItem(for: n.url, add)
                add("Duplicate") { self.duplicate(n) }
                add("Move To…") { self.moveWithPanel(n) }
                add("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([n.url]) }
                menu.addItem(.separator())
                add("Move to Trash") { self.trash(n) }
                return
            }
            add("Duplicate") { self.duplicate(n) }
            add("Move To…") { self.moveWithPanel(n) }
            if let f = n.file {
                let fav = space.isFavorite(f)
                add(fav ? "Remove from Favorites" : "Add to Favorites") { try? self.space.setFavorite(f, !fav); self.reload() }
            }
            addPinItem(for: n.url, add)
            add("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([n.url]) }
            menu.addItem(.separator())
            add("Delete") { self.trash(n) }
        case .favorite(let url):
            add("Remove from Favorites") { try? self.space.setFavorite(url, false); self.reload() }
            add("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        case .locationSection(let l, let isRoot):
            if l.available { add("New Page") { self.add(in: i) } }
            add("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([l.url]) }
            if !isRoot {
                menu.addItem(.separator())
                add("Remove Folder from Space") {
                    self.space.removeExternal(l.url)
                    SpaceStore.shared.save()
                    self.reload()
                    self.startWatching()
                }
            }
        case .pinned(let p):
            add("Unpin") { self.store.unpin(p.url) }
            if p.available { add("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([p.url]) } }
        case .favoritesSection, .pinnedSection:
            break
        }
    }

    /// « Pin to All Spaces » ou « Unpin » : une page, un dossier, un fichier texte ou de code.
    private func addPinItem(for url: URL, _ add: (String, @escaping () -> Void) -> Void) {
        guard PinnedItem.canPin(url) else { return }
        if store.isPinned(url) { add("Unpin") { self.store.unpin(url) } } else { add("Pin to All Spaces") { self.store.pin(url) } }
    }

    /// « Open With » : l'app par défaut du fichier en premier, puis les autres qui savent l'ouvrir.
    func openWithItem(for url: URL) -> NSMenuItem {
        let sub = OpenWith.menu(for: url)
        let item = NSMenuItem(title: L("Open With"), action: nil, keyEquivalent: "")
        item.submenu = sub
        item.isEnabled = sub.numberOfItems > 0
        return item
    }

    func showMoreMenu(for i: SidebarItem, from button: NSView) {
        let menu = NSMenu()
        fill(menu, for: i)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 2), in: button)
    }

    func duplicate(_ n: LibraryNode) {
        do {
            let copy = try LibraryOperations.duplicate(n)
            reload()
            if let f = copy.file { onOpen?(f, false) }
        } catch { NSSound.beep() }
    }

    func trash(_ n: LibraryNode) {
        guard let onWillTrash else { return moveToTrash(n) }
        onWillTrash(n) { [weak self] go in if go { self?.moveToTrash(n) } }
    }

    private func moveToTrash(_ n: LibraryNode) {
        do {
            try LibraryOperations.trash(n, keeping: space.locations.map(\.url))
            if let f = n.file, space.isFavorite(f) { try? space.setFavorite(f, false) }
            store.unpin(n.url)
            if n.kind == .file { onFileTrashed?(n.url) }
            reload()
        } catch { NSSound.beep() }
    }

    /// Juste avant de mettre `node` à la Corbeille : la fenêtre met en sûreté et ferme la page ouverte qui en fait
    /// partie (une page enregistrée par ⌘S et modifiée pose d'abord la question, Q123). `false` : rien n'est mis à
    /// la Corbeille.
    var onWillTrash: ((LibraryNode, @escaping (Bool) -> Void) -> Void)?

    func moveWithPanel(_ n: LibraryNode) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = space.root.url
        panel.prompt = L("Move")
        panel.message = L("Choose where to move this page. Its subpages move with it.")
        guard let window = view.window else { return }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let dest = panel.url else { return }
            MainActor.assumeIsolated { self.move(n, into: dest) }
        }
    }

    func move(_ n: LibraryNode, into dest: URL) {
        do {
            let new = try LibraryOperations.move(n, into: dest, keeping: space.locations.map(\.url))
            moved(n, to: new)
        } catch { NSSound.beep() }
    }

    /// Montre un menu à ce point de `anchor` (remplacé dans les tests, pour ne rien ouvrir à l'écran).
    var presentMenu: (NSMenu, NSView, NSPoint) -> Void = { menu, anchor, point in
        menu.popUp(positioning: nil, at: point, in: anchor)
    }

    @objc func showSpaceMenu(_ sender: NSButton) {
        guard let menu = spaceMenuProvider?() else { return }
        // La roue dentée du bas ouvre le menu vers le haut, depuis le bord gauche de la rangée (à 8 pt) : il part vers la
        // droite et reste dans la fenêtre. Le coin haut-gauche du menu est au-dessus du bouton, de toute la hauteur du menu
        // (le bouton peut être dans une vue retournée, où « au-dessus » veut dire des y plus petits).
        let x = sender.convert(NSPoint(x: (sender.superview?.bounds.minX ?? 0) + 8, y: 0), from: sender.superview).x
        let point = NSPoint(x: x, y: sender.isFlipped ? -4 - menu.size.height : sender.bounds.maxY + 4 + menu.size.height)
        presentMenu(menu, sender, point)
    }

    // MARK: Glisser-déposer

    /// Préfixe des types glissés (l'identifiant de l'app, celui de Local.xcconfig ; neutre dans les tests).
    private static let appIdentifier = Bundle.main.bundleIdentifier ?? "com.example.superdown"

    static let sectionType = NSPasteboard.PasteboardType(appIdentifier + ".sidebar-section")

    /// Une ligne de « Pinned » glissée : sa place, pour la réordonner dans la section.
    static let pinnedRowType = NSPasteboard.PasteboardType(appIdentifier + ".pinned-row")

    public func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let i = item as? SidebarItem else { return nil }
        if i.isSection {
            let pb = NSPasteboardItem()
            pb.setString(i.key, forType: Self.sectionType)
            return pb
        }
        if case .pinned(let p) = i.kind, let index = store.pinned.firstIndex(of: p) {
            let pb = NSPasteboardItem()
            pb.setString(p.url.absoluteString, forType: .fileURL)
            pb.setString(String(index), forType: Self.pinnedRowType)
            return pb
        }
        if let n = i.node { return n.url as NSURL }
        if case .favorite(let u) = i.kind { return u as NSURL }
        return nil
    }

    /// Le dossier où tombe un dépôt sur `item` (une page reçoit dans son dossier de sous-pages).
    func dropFolder(_ item: SidebarItem?) -> URL? {
        guard let item else { return nil }
        switch item.kind {
        case .node(let n): return n.kind == .file ? nil : n.folder
        case .locationSection(let l, _): return l.available ? l.url : nil
        default: return nil
        }
    }

    /// La place dans « Pinned » d'un dépôt sur la section (`nil` : le dépôt n'est pas pour « Pinned »).
    func pinnedDropIndex(_ item: SidebarItem?, childIndex index: Int) -> Int? {
        switch item?.kind {
        case .pinnedSection?: return index == NSOutlineViewDropOnItemIndex ? store.pinned.count : index
        case .pinned(let p)?: return store.pinned.firstIndex(of: p)
        default: return nil
        }
    }

    /// Source, opération et section glissée valides dans cette barre.
    private func draggedSectionKey(_ info: NSDraggingInfo) -> (key: String, from: Int)? {
        guard (info.draggingSource as? NSOutlineView) === outline,
              info.draggingSourceOperationMask.contains(.move),
              let key = info.draggingPasteboard.string(forType: Self.sectionType),
              let from = sections.firstIndex(where: { $0.key == key }) else { return nil }
        return (key, from)
    }

    /// Ramène toute proposition pendant le glisser d'une section à une frontière de la racine.
    private func sectionDropBoundary(_ info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> Int? {
        let visible = sections
        guard let (_, from) = draggedSectionKey(info) else { return nil }
        guard let item else {
            return SidebarSectionOrder.dropBoundary(from: from, section: nil, index: index, count: visible.count)
        }
        var root: Any = item
        while let parent = outline.parent(forItem: root) { root = parent }
        guard let section = root as? SidebarItem,
              let s = visible.firstIndex(where: { $0.key == section.key }) else { return nil }
        let isHeader = (item as? SidebarItem)?.key == section.key
        return SidebarSectionOrder.dropBoundary(from: from, section: s, isSectionHeader: isHeader, index: index, count: visible.count)
    }

    /// Un en-tête ne se dépose qu'à une frontière de la racine, dans sa propre barre.
    private func sectionDrop(_ info: NSDraggingInfo, item: Any?, index: Int) -> String? {
        guard item == nil, (0...sections.count).contains(index),
              let (key, _) = draggedSectionKey(info) else { return nil }
        return key
    }

    public func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
                            proposedChildIndex index: Int) -> NSDragOperation {
        let pb = info.draggingPasteboard
        if pb.availableType(from: [Self.sectionType]) != nil {
            guard let boundary = sectionDropBoundary(info, proposedItem: item, proposedChildIndex: index) else { return [] }
            outline.setDropItem(nil, dropChildIndex: boundary)
            return .move
        }
        let pinnedRow = pb.availableType(from: [Self.pinnedRowType]) != nil
        if let at = pinnedDropIndex(item as? SidebarItem, childIndex: index) {
            // Dans « Pinned » : épingler (rien ne bouge sur le disque), ou réordonner une ligne de la section.
            let urls = pb.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
            guard pinnedRow || (!urls.isEmpty && urls.allSatisfy(PinnedItem.canPin)),
                  let section = items["section:pinned"] else { return [] }
            outline.setDropItem(section, dropChildIndex: at)
            let mask = info.draggingSourceOperationMask
            return [.link, .move, .copy, .generic].first { mask.contains($0) } ?? []
        }
        // Une ligne de « Pinned » ne se dépose pas dans un dossier : le fichier ne doit pas bouger.
        guard !pinnedRow, (info.draggingSource as? NSOutlineView) === outline else { return [] }
        var target = item as? SidebarItem
        if index != NSOutlineViewDropOnItemIndex {
            // Entre deux lignes : l'ordre est alphabétique, le dépôt va dans le dossier parent.
            outline.setDropItem(target, dropChildIndex: NSOutlineViewDropOnItemIndex)
        }
        if target == nil { return [] }
        guard let dest = dropFolder(target) else { return [] }
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        for u in urls {
            guard let n = Library.node(for: u, filter: space.libraryFilter) else { return [] }
            let own = n.folder.standardizedFileURL.path
            if dest.standardizedFileURL.path == own || dest.standardizedFileURL.path.hasPrefix(own + "/") { return [] }
        }
        target = nil
        return .move
    }

    public func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        if info.draggingPasteboard.availableType(from: [Self.sectionType]) != nil {
            guard let key = sectionDrop(info, item: item, index: index) else { return false }
            let visible = sections
            let all = orderedSectionKeys
            let boundary = index < visible.count ? all.firstIndex(of: visible[index].key)! : all.count
            space.sectionOrder = SidebarSectionOrder.moving(key, to: boundary, in: all)
            store.save()
            reload()
            return true
        }
        if let at = pinnedDropIndex(item as? SidebarItem, childIndex: index) {
            let pb = info.draggingPasteboard
            if let row = pb.string(forType: Self.pinnedRowType).flatMap(Int.init) {
                store.movePinned(from: row, to: at)
                return true
            }
            let urls = (pb.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []).filter(PinnedItem.canPin)
            for (n, u) in urls.enumerated() { store.pin(u, at: at + n) }
            return !urls.isEmpty
        }
        guard let dest = dropFolder(item as? SidebarItem) else { return false }
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        var ok = false
        for u in urls {
            guard let n = Library.node(for: u, filter: space.libraryFilter) else { continue }
            do {
                let new = try LibraryOperations.move(n, into: dest, keeping: space.locations.map(\.url))
                if let i = item as? SidebarItem { space.expanded.insert(i.key) }
                moved(n, to: new)
                ok = true
            } catch { NSSound.beep() }
        }
        return ok
    }

    // MARK: Surveillance du disque (FSEvents)

    func startWatching() {
        stopWatching()
        let paths = space.locations.map(\.url.path) as CFArray
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        // Un événement par fichier (et non par dossier) : le filtre par type ne relit que ce qui peut changer les types.
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let me = Unmanaged<SidebarController>.fromOpaque(info).takeUnretainedValue()
            let changes = SidebarController.changes(count: count, paths: paths, flags: flags)
            DispatchQueue.main.async { MainActor.assumeIsolated { me.diskChanged(changes) } }
        }
        let options = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents
        guard let s = FSEventStreamCreate(nil, callback, &context, paths, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
                                          FSEventStreamCreateFlags(options)) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        stream = s
    }

    func stopWatching() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }

    /// Les événements de FSEvents, lus dans le fil de FSEvents (chemins en `CFString` : `UseCFTypes`).
    nonisolated static func changes(count: Int, paths: UnsafeMutableRawPointer, flags: UnsafePointer<FSEventStreamEventFlags>) -> [DiskChange] {
        let list = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
        let all = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
            | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagEventIdsWrapped)
        let addedOrRemoved = FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved
            | kFSEventStreamEventFlagItemRenamed)
        return list.prefix(count).enumerated().map { i, path in
            let f = flags[i]
            return DiskChange(path: path, isDirectory: f & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir) != 0,
                              addedOrRemoved: f & addedOrRemoved != 0,
                              renamed: f & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed) != 0,
                              rescanAll: f & all != 0)
        }
    }

    /// Des fichiers ont changé dans un des dossiers du Space (ici ou dans un autre programme). `changes` : lesquels
    /// (`nil` : inconnus, tout est relu). Seuls les dossiers affichés dont la liste peut avoir changé sont relus : sur un
    /// Space où des fichiers changent sans arrêt, relire toute la barre à chaque lot prenait un tiers d'un cœur.
    func diskChanged(_ changes: [DiskChange]? = nil) {
        // Pas pendant un renommage en place : la ligne en cours d'édition serait recréée.
        if let editor = view.window?.firstResponder as? NSText, editor.isDescendant(of: outline) { return }
        store.refreshPinned()
        if let changes, let folders = touchedFolders(changes) {
            refresh(folders)
        } else {
            // Changements inconnus, événements perdus, ou réglages du Space (nom, favoris) : tout est relu.
            space.reloadConfig()
            reload()
        }
        typeFilter.diskChanged(changes)
    }

    /// Les dossiers (chemins standardisés) dont la liste a pu changer : celui où un élément a été ajouté, effacé ou
    /// renommé, le dossier renommé lui-même, et le dossier au-dessus quand le premier élément arrive dans un dossier vide
    /// ou que le dernier en part (sa ligne gagne ou perd son triangle). Un fichier seulement modifié ne change aucune
    /// liste. `nil` : tout relire (événements perdus, réglages du Space).
    func touchedFolders(_ changes: [DiskChange]) -> Set<String>? {
        // Les chemins de FSEvents sont réels (`/private/var/…`) ; ceux de la barre, ceux des emplacements.
        let roots = space.locations.map { ($0.url.standardizedFileURL.path, $0.url.resolvingSymlinksInPath().path) }
        let config = SpaceConfig.url(for: space.root.url).deletingLastPathComponent().standardizedFileURL.path
        var out = Set<String>()
        var byFolder: [String: SidebarItem]?
        /// Les lignes gardées, par le dossier qu'elles déplient (fait une fois par lot, seulement si besoin).
        func rows() -> [String: SidebarItem] {
            if let byFolder { return byFolder }
            var d: [String: SidebarItem] = [:]
            for i in items.values { if let f = i.listedFolder { d[f] = i } }
            byFolder = d
            return d
        }
        for c in changes {
            if c.rescanAll { return nil }
            var path = c.path
            for (shown, real) in roots where shown != real && (path == real || path.hasPrefix(real + "/")) {
                path = shown + path.dropFirst(real.count)
            }
            if path == config || path.hasPrefix(config + "/") { return nil }
            guard c.addedOrRemoved else { continue }
            let parent = (path as NSString).deletingLastPathComponent
            out.insert(parent)
            if c.isDirectory { out.insert(path) }
            // Le dossier a-t-il gagné son premier élément ou perdu son dernier ? Sa ligne, dans le dossier au-dessus
            // (seulement si celui-ci est affiché).
            let grand = (parent as NSString).deletingLastPathComponent
            if listings[grand] != nil, let row = rows()[parent]?.node,
               row.hasChildren != Library.hasVisibleChildren(URL(fileURLWithPath: parent), filter: space.libraryFilter) {
                out.insert(grand)
            }
        }
        return out
    }

    /// Relit seulement ces dossiers, s'ils sont affichés (leur liste est gardée) ; les dépliages et la page surlignée
    /// restent.
    func refresh(_ folders: Set<String>) {
        let stale = folders.filter { listings[$0] != nil }
        guard !stale.isEmpty else { return }
        for f in stale { listings[f] = nil }
        restoringExpansion = true
        // Du plus haut au plus bas : relire un dossier relit aussi les lignes de ses sous-dossiers dépliés.
        var byFolder: [String: SidebarItem] = [:]
        for i in items.values { if let f = i.listedFolder { byFolder[f] = i } }
        for f in stale.sorted(by: { $0.count < $1.count }) {
            guard let item = byFolder[f], outline.row(forItem: item) >= 0 else { continue }
            outline.reloadItem(item, reloadChildren: true)
            expandSaved(item)
        }
        restoringExpansion = false
        selectCurrent(reveal: false)
        outline.updateHover()
    }

    /// La fenêtre se ferme : plus de surveillance du disque ni de parcours en arrière-plan.
    public func close() {
        stopWatching()
        typeFilter.stop()
        if isViewLoaded { search.end() }
    }
}

/// Une action de menu portée par un bloc.
final class SidebarMenuAction: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func run(_ sender: Any?) { action() }
}

/// La liste : Entrée renomme la ligne choisie.
final class SidebarOutlineView: NSOutlineView {
    weak var controller: SidebarController?

    /// Dernière cible posée par `setDropItem(_:dropChildIndex:)` (pour vérifier la redirection hors écran).
    private(set) var lastDropTarget: (item: SidebarItem?, index: Int)?

    override func setDropItem(_ item: Any?, dropChildIndex index: Int) {
        lastDropTarget = (item as? SidebarItem, index)
        super.setDropItem(item, dropChildIndex: index)
    }

    /// Où est la souris, dans le repère de la liste (nil : hors de la liste). Remplaçable par les tests.
    var mouseOverride: (() -> NSPoint?)?

    /// Montre « + » et « ⋯ » sur la seule ligne sous la souris, lue à l'instant (aucun sur les autres). Les événements
    /// « entré » et « sorti » des lignes ne suffisent pas : pendant un défilement, macOS ne les envoie qu'à la fin, et
    /// les cellules réutilisées gardent l'état d'une autre ligne.
    override func layout() {
        super.layout()
        alignSectionHeaders()
    }

    /// Le texte des en-têtes de section commence au bord gauche de l'icône des lignes de premier niveau (demande du
    /// propriétaire, 2026-11-10).
    func alignSectionHeaders() {
        guard numberOfRows > 0 else { return }
        // La place réelle des cellules (`frameOfCell` d'une liste à vues ne compte pas la flèche de dépliage) ; l'icône
        // est à `imageInset` du bord de la sienne.
        func cellX(_ r: Int) -> CGFloat? {
            view(atColumn: 0, row: r, makeIfNecessary: false).map { $0.convert($0.bounds, to: self).minX }
        }
        // Sans dossier dépliable visible, AppKit retire une partie de la réserve du chevron aux cellules feuilles
        // (favoris, épinglés…). Leur x ne représente alors plus la colonne des dossiers : garder notre référence.
        if let r = (0..<numberOfRows).first(where: {
            level(forRow: $0) == 1 && !frameOfOutlineCell(atRow: $0).isEmpty && cellX($0) != nil
        }), let x = cellX(r) {
            firstLevelIconX = x + SidebarCell.imageInset
            let f = frameOfOutlineCell(atRow: r)
            firstLevelChevron = (f.minX, f.width)
        }
        let visible = rows(in: visibleRect)
        for r in visible.location..<NSMaxRange(visible) {
            let rowView = rowView(atRow: r, makeIfNecessary: false) as? SidebarRowView
            guard let cell = view(atColumn: 0, row: r, makeIfNecessary: false) as? SidebarCell, cell.item?.isSection == true,
                  let x = cellX(r) else {
                rowView?.setSectionChevron(nil, expanded: false, outline: self)
                continue
            }
            // Q137 : tous les titres au bord des icônes, à droite du chevron.
            cell.headerTextX = cell.item?.isCollapsibleSection == true
                ? firstLevelIconX - x + SidebarCell.headerInkCorrection
                : firstLevelChevron.x - x + SidebarCell.chevronInkCorrection
            // Le chevron suit la capacité de repli de la section.
            if cell.item?.isCollapsibleSection != true {
                rowView?.setSectionChevron(nil, expanded: false, outline: self)
            } else if let rowView {
                let rect = rect(ofRow: r)
                let frame = NSRect(x: firstLevelChevron.x - rect.minX, y: 0, width: firstLevelChevron.width, height: rect.height)
                rowView.setSectionChevron(frame, expanded: isItemExpanded(item(atRow: r)), outline: self)
            }
        }
    }
    /// Le bord gauche de l'icône des lignes de premier niveau, dans le repère de la liste (gardé pour une section vide).
    private var firstLevelIconX: CGFloat = 27
    /// La colonne des chevrons de premier niveau (x, largeur), dans le repère de la liste.
    private var firstLevelChevron: (x: CGFloat, width: CGFloat) = (12, 13)

    /// Les en-têtes de section n'ont pas le bouton ⌄ de macOS à droite : leur chevron est à gauche, comme celui des
    /// dossiers (demande du propriétaire du 2026-11-10). La liste garde « son » bouton, toujours caché : sans bouton
    /// (`shouldShowOutlineCellForItem` faux), elle refuse de replier la section, même par le code.
    override func makeView(withIdentifier identifier: NSUserInterfaceItemIdentifier, owner: Any?) -> NSView? {
        guard identifier == NSOutlineView.showHideButtonIdentifier else { return super.makeView(withIdentifier: identifier, owner: owner) }
        let b = BoutonToujoursCache()
        b.identifier = identifier
        return b
    }

    /// Le chevron d'un en-tête de section : replie ou déplie la section (retenu pour le Space, comme avant).
    @objc func toggleSection(_ sender: NSButton) {
        guard let rowView = sender.superview as? NSTableRowView else { return }
        let r = row(for: rowView)
        guard r >= 0, let item = item(atRow: r) else { return }
        if isItemExpanded(item) { collapseItem(item) } else { expandItem(item) }
        alignSectionHeaders()
    }

    func updateHover() {
        var hovered = -1
        if let p = (mouseOverride ?? mouseInList)(), visibleRect.contains(p) { hovered = row(at: p) }
        let visible = rows(in: visibleRect)
        for r in visible.location..<NSMaxRange(visible) {
            (view(atColumn: 0, row: r, makeIfNecessary: false) as? SidebarCell)?.setHover(r == hovered)
        }
    }

    private func mouseInList() -> NSPoint? {
        guard let window, window.isKeyWindow else { return nil }
        return convert(window.mouseLocationOutsideOfEventStream, from: nil)
    }

    override func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : .copy
    }

    /// Horodatage du dernier appui de souris, et durée écoulée depuis l'appui précédent (celle du double-clic en cours).
    private var lastMouseDownTime: TimeInterval?
    private(set) var clickInterval: TimeInterval?

    @discardableResult
    func noteMouseDown(at timestamp: TimeInterval) -> TimeInterval? {
        clickInterval = lastMouseDownTime.map { timestamp - $0 }
        lastMouseDownTime = timestamp
        return clickInterval
    }

    /// Le suivi de la souris de `super` ne rend la main qu'au relâchement, après l'action de double-clic : l'intervalle
    /// doit donc être mesuré avant.
    override func mouseDown(with event: NSEvent) {
        noteMouseDown(at: event.timestamp)
        super.mouseDown(with: event)
    }

    /// Un clic ne donne jamais le focus au nom d'une ligne : l'édition « un clic sur une ligne déjà choisie » de
    /// NSTableView est refusée ; le renommage ne se lance que par `SidebarController.beginRename`.
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
        if let field = responder as? NSTextField, field.superview is SidebarCell { return false }
        return super.validateProposedFirstResponder(responder, for: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76, selectedRow >= 0 {
            controller?.beginRename(row: selectedRow)
            return
        }
        super.keyDown(with: event)
    }
}

/// Le bouton ⌄ que macOS met à droite des en-têtes : gardé pour la liste, jamais montré.
final class BoutonToujoursCache: NSButton {
    override var isHidden: Bool {
        get { true }
        set { super.isHidden = true }
    }
}

/// Une ligne qui montre ses boutons « + » et « ⋯ » au survol.
final class SidebarRowView: NSTableRowView {
    private var tracking: NSTrackingArea?
    static let sectionChevronIdentifier = NSUserInterfaceItemIdentifier("SectionDisclosure")
    /// Le chevron d'un en-tête de section, à gauche du titre : le bouton de dépliage de la liste elle-même (même symbole,
    /// même taille que celui des dossiers), avec notre identifiant pour que la liste ne le gère pas comme le sien.
    private(set) var sectionChevron: NSButton?

    func setSectionChevron(_ frame: NSRect?, expanded: Bool, outline: SidebarOutlineView) {
        guard let frame else {
            sectionChevron?.removeFromSuperview()
            sectionChevron = nil
            return
        }
        let b = sectionChevron ?? {
            let b = (outline.makeView(withIdentifier: NSOutlineView.disclosureButtonIdentifier, owner: nil) as? NSButton) ?? NSButton()
            b.identifier = Self.sectionChevronIdentifier
            b.translatesAutoresizingMaskIntoConstraints = true
            addSubview(b)
            sectionChevron = b
            return b
        }()
        b.frame = frame
        b.state = expanded ? .on : .off
        b.target = outline
        b.action = #selector(SidebarOutlineView.toggleSection(_:))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) { (superview as? SidebarOutlineView)?.updateHover() }
    override func mouseExited(with event: NSEvent) { (superview as? SidebarOutlineView)?.updateHover() }
}

/// Règles pures de validation de la zone et du délai pour le renommage par double-clic.
public enum SidebarRenameRule {
    /// Règle pure : un clic est sur le nom si son point (dans le repère de la cellule)
    /// est compris horizontalement dans le rectangle du texte, sans déborder sur la flèche (x < 0),
    /// l'icône (avant le texte) ni sur l'espace vide (après le texte).
    public static func isPointOnName(pointInCell: NSPoint, textFrame: NSRect, cellBounds: NSRect) -> Bool {
        guard !textFrame.isEmpty, cellBounds.contains(pointInCell) else { return false }
        let zone = NSRect(x: textFrame.minX, y: 0, width: textFrame.width, height: cellBounds.height)
        return zone.contains(pointInCell)
    }

    /// Délai fixe entre les deux appuis (secondes), plus court que le délai de double-clic de macOS (choix du
    /// propriétaire, 2026-10-29 : retour à 0,3 s) : un double-clic plus lent ne renomme pas.
    public static let maxDoubleClickInterval: TimeInterval = 0.3

    /// Règle pure sur le délai : le double-clic n'est valide que si clickCount >= 2 et si l'intervalle mesuré entre
    /// les deux appuis est inférieur ou égal à `maxDoubleClickInterval`. Intervalle inconnu : refusé.
    public static func isDoubleClick(clickCount: Int, interval: TimeInterval?) -> Bool {
        guard clickCount >= 2, let interval else { return false }
        return interval <= maxDoubleClickInterval
    }
}

/// Le titre d'une ligne. `fixedFont` : une police (avec la couleur du champ) que macOS ne remplace pas. Il impose aux
/// lignes de groupe d'une liste « source » son style d'en-tête (11 pt) en donnant à la cellule du champ un nouveau texte
/// attribué, sans toucher à `font` ; l'en-tête des cartes garde la taille des lignes.
final class SidebarTextField: NSTextField {
    override class var cellClass: AnyClass? { get { SidebarTextFieldCell.self } set {} }
    private var fixedCell: SidebarTextFieldCell? { cell as? SidebarTextFieldCell }
    var fixedFont: NSFont? {
        get { fixedCell?.fixedFont }
        set {
            fixedCell?.fixedFont = newValue
            fixedCell?.fixedColor = newValue == nil ? nil : textColor
        }
    }
    override var textColor: NSColor? {
        didSet { if fixedFont != nil { fixedCell?.fixedColor = textColor } }
    }
}

final class SidebarTextFieldCell: NSTextFieldCell {
    var fixedFont: NSFont? { didSet { reapply() } }
    var fixedColor: NSColor? { didSet { reapply() } }
    override var font: NSFont? {
        get { super.font }
        set { super.font = fixedFont ?? newValue }
    }
    override var attributedStringValue: NSAttributedString {
        get { fixed(super.attributedStringValue) }
        set { super.attributedStringValue = fixed(newValue) }
    }
    private func fixed(_ value: NSAttributedString) -> NSAttributedString {
        guard let fixedFont, value.length > 0 else { return value }
        let a = NSMutableAttributedString(attributedString: value)
        let all = NSRange(location: 0, length: a.length)
        a.addAttribute(.font, value: fixedFont, range: all)
        if let fixedColor { a.addAttribute(.foregroundColor, value: fixedColor, range: all) }
        return a
    }
    private func reapply() {
        guard let fixedFont else { return }
        super.font = fixedFont
        super.attributedStringValue = fixed(super.attributedStringValue)
    }
}

/// Le contenu d'une ligne : icône, titre (modifiable pour une page ou un groupe), boutons au survol.
final class SidebarCell: NSTableCellView {
    /// Les icônes de page et de dossier, au jaune du logo de SuperDown plutôt qu'au bleu de macOS (demande du propriétaire,
    /// 2026-11-14). Mesurés dans `AppIcon.icon` : en clair, le jaune le plus foncé du logo (le bas du fond de l'icône
    /// claire, #9C7A00 : contraste 3,8 sur #F8F8F7, plus que le bleu d'avant) ; en sombre, le jaune le plus foncé du
    /// glyphe de l'icône sombre (#E0AE00 : #9C7A00 n'y faisait que 2,5 sur la sélection). Une constante par mode (Q88).
    /// L'étoile des Favoris aussi (Q89).
    static let iconeClaire = NSColor(srgbRed: 0x9C / 255, green: 0x7A / 255, blue: 0x00 / 255, alpha: 1)
    static let iconeSombre = NSColor(srgbRed: 0xE0 / 255, green: 0xAE / 255, blue: 0x00 / 255, alpha: 1)
    static let couleurIcone = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? iconeSombre : iconeClaire
    }
    /// L'icône est à ce retrait du bord gauche de la cellule.
    static let imageInset: CGFloat = 2
    /// Hors survol, le nom va jusqu'à cette marge du bout de la ligne (là où finit le bouton +).
    static let margeDroite: CGFloat = 4
    /// Ce qui se voit doit être aligné, pas les cadres : l'encre du symbole de dossier commence 1,5 pt dans son cadre de
    /// 16 pt, alors que celle du texte tombe juste sur la contrainte de son champ (marge d'alignement de 2 pt, moins
    /// l'approche de la lettre). Mesuré sur le rendu (test `EnTeteSectionCartesTests`).
    static let headerInkCorrection: CGFloat = 1.5
    /// Même chose pour le bord des chevrons des dossiers : l'encre du chevron commence 4,5 pt dans son cadre de 13 pt,
    /// celle du texte 0,5 pt après sa contrainte. Mesuré sur le rendu (test `EnTeteSectionCartesTests`).
    static let chevronInkCorrection: CGFloat = 4
    /// La taille du titre des en-têtes de section : plus gros que les lignes (13 pt), demi-gras (demande du
    /// propriétaire, 2026-11-10).
    static let headerFontSize: CGFloat = 20
    /// La hauteur des lignes d'en-tête : celle d'une ligne de leur titre, plus 10 pt d'air.
    static let headerRowHeight: CGFloat = {
        let police = NSFont.systemFont(ofSize: headerFontSize, weight: .semibold)
        return (NSLayoutManager().defaultLineHeight(for: police) + 10).rounded(.up)
    }()
    /// En cartes, pour un en-tête de section : la place du texte depuis le bord gauche de la cellule (nil : après l'icône).
    var headerTextX: CGFloat? {
        didSet {
            guard headerTextX != oldValue else { return }
            textAfterImage.isActive = headerTextX == nil
            textAtX.constant = headerTextX ?? 0
            textAtX.isActive = headerTextX != nil
        }
    }
    private var textAfterImage: NSLayoutConstraint!
    private var textAtX: NSLayoutConstraint!
    var nameFrame: NSRect {
        guard let tf = textField else { return .zero }
        if tf.frame.isEmpty { layoutSubtreeIfNeeded() }
        let intrinsic = tf.intrinsicContentSize
        let width = intrinsic.width > 0 ? min(tf.frame.width, intrinsic.width) : tf.frame.width
        return NSRect(x: tf.frame.minX, y: tf.frame.minY, width: width, height: tf.frame.height)
    }

    func isPointOnName(_ pointInCell: NSPoint) -> Bool {
        SidebarRenameRule.isPointOnName(pointInCell: pointInCell, textFrame: nameFrame, cellBounds: bounds)
    }

    /// Faible : la ligne appartient au cache de la barre latérale ; une cellule en attente de réutilisation ne garde pas
    /// en mémoire les lignes d'un Space quitté.
    private(set) weak var item: SidebarItem?
    private weak var sidebar: SidebarController?
    private let plus = NSButton()
    private let more = NSButton()
    /// Le nom s'arrête avant les boutons ··· et + seulement quand ils se montrent (au survol) ; sinon, il va jusqu'à
    /// `margeDroite` du bout de la ligne (2026-11-14 : avant, la place des boutons, 42 pt, était toujours prise, et les
    /// noms étaient coupés très tôt à 180 pt).
    private var texteAvantBoutons: NSLayoutConstraint!
    private var texteAuBord: NSLayoutConstraint!

    init() {
        super.init(frame: .zero)
        let image = NSImageView()
        let text = SidebarTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingTail
        text.cell?.usesSingleLineMode = true
        for v in [image, text, plus, more] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        imageView = image
        textField = text
        for (b, symbol, label) in [(plus, "plus", "Add Subpage"), (more, "ellipsis", "More")] {
            b.isBordered = false
            b.bezelStyle = .accessoryBarAction
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: L(label))
            b.title = ""
            b.isHidden = true
            b.target = self
            b.setAccessibilityLabel(L(label))
        }
        plus.action = #selector(plusClicked(_:))
        more.action = #selector(moreClicked(_:))
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.imageInset),
            image.centerYAnchor.constraint(equalTo: centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 16),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            plus.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            plus.centerYAnchor.constraint(equalTo: centerYAnchor),
            plus.widthAnchor.constraint(equalToConstant: 18),
            more.trailingAnchor.constraint(equalTo: plus.leadingAnchor, constant: -2),
            more.centerYAnchor.constraint(equalTo: centerYAnchor),
            more.widthAnchor.constraint(equalToConstant: 18),
        ])
        texteAvantBoutons = text.trailingAnchor.constraint(lessThanOrEqualTo: more.leadingAnchor, constant: -2)
        texteAuBord = text.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Self.margeDroite)
        texteAuBord.isActive = true
        textAfterImage = text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6)
        textAtX = text.leadingAnchor.constraint(equalTo: leadingAnchor)
        textAfterImage.isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    func configure(_ i: SidebarItem, sidebar: SidebarController) {
        item = i
        self.sidebar = sidebar
        let field = textField!
        field.isEditable = false
        field.textColor = .labelColor
        (field as? SidebarTextField)?.fixedFont = nil
        headerTextX = nil
        field.font = .systemFont(ofSize: 13)
        if i.isSection {
            // L'en-tête est plus gros que les lignes (20 pt, demi-gras), dans la même couleur que les noms des pages et
            // dossiers (`.labelColor`, demande du propriétaire du 2026-11-18) ; sa place est posée par la liste (`alignSectionHeaders`).
            (field as? SidebarTextField)?.fixedFont = .systemFont(ofSize: SidebarCell.headerFontSize, weight: .semibold)
        }
        imageView?.isHidden = false
        imageView?.alphaValue = 1
        imageView?.contentTintColor = nil
        switch i.kind {
        case .pinnedSection:
            field.stringValue = L("Pinned")
            imageView?.isHidden = true
        case .pinned(let p):
            field.stringValue = p.available ? p.displayName : p.displayName + " — " + L("missing")
            if p.isFolder || !p.available && p.url.pathExtension.isEmpty {
                imageView?.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
                imageView?.contentTintColor = Self.couleurIcone
            } else if Library.isPage(p.url) {
                imageView?.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
                imageView?.contentTintColor = Self.couleurIcone
            } else {
                let icon = NSWorkspace.shared.icon(for: UTType(filenameExtension: p.url.pathExtension) ?? .data)
                icon.size = NSSize(width: 16, height: 16)
                imageView?.image = icon
            }
            if !p.available {
                field.textColor = .tertiaryLabelColor
                imageView?.alphaValue = 0.5
            }
        case .favoritesSection:
            field.stringValue = L("Favorites")
            imageView?.isHidden = true
        case .locationSection(let l, _):
            field.stringValue = l.available ? l.name : l.name + " — " + L("missing")
            if !l.available { field.textColor = .tertiaryLabelColor }
            imageView?.isHidden = true
        case .node(let n):
            field.stringValue = n.title
            field.isEditable = true
            if n.kind == .file {
                // L'icône de son type, et le nom avec l'extension.
                // Ordinaire pour texte/code ou si la visionneuse est cochée dans Settings › Viewers, pâle sinon.
                let type = UTType(filenameExtension: n.url.pathExtension) ?? .data
                let icon = NSWorkspace.shared.icon(for: type)
                icon.size = NSSize(width: 16, height: 16)
                imageView?.image = icon
                let enabled = sidebar.enabledViewers()
                if DocumentKind(url: n.url) != nil {
                    field.textColor = .labelColor
                } else {
                    field.textColor = ViewerFamily.isPale(url: n.url, enabled: enabled) ? .secondaryLabelColor : .labelColor
                }
            } else {
                imageView?.image = NSImage(systemSymbolName: n.kind == .page ? "doc.text" : "folder", accessibilityDescription: nil)
                imageView?.contentTintColor = Self.couleurIcone
            }
            if n.isHidden {
                field.textColor = .tertiaryLabelColor
                imageView?.alphaValue = 0.5
            }
        case .favorite(let u):
            field.stringValue = u.deletingPathExtension().lastPathComponent
            imageView?.image = NSImage(systemSymbolName: "star", accessibilityDescription: nil)
            imageView?.contentTintColor = Self.couleurIcone
        }
        setAccessibilityLabel(field.stringValue)
        setHover(false)
        updateDescriptionToolTip()
    }

    /// L'info-bulle suit la taille de la ligne.
    override func layout() {
        super.layout()
        updateDescriptionToolTip()
    }

    /// Les boutons « + » ou « ⋯ » sont affichés.
    var buttonsShown: Bool { !plus.isHidden || !more.isHidden }

    func setHover(_ on: Bool) {
        guard let i = item else { return }
        var showPlus = false
        var showMore = false
        switch i.kind {
        case .node(let n): showPlus = n.kind != .file; showMore = true
        case .locationSection(let l, _): showPlus = l.available; showMore = true
        case .favorite, .pinned: showMore = true
        case .favoritesSection, .pinnedSection: break
        }
        plus.isHidden = !(on && showPlus)
        more.isHidden = !(on && showMore)
        // D'abord retirer, puis poser : les deux ne sont jamais actives ensemble.
        if buttonsShown {
            texteAuBord.isActive = false
            texteAvantBoutons.isActive = true
        } else {
            texteAvantBoutons.isActive = false
            texteAuBord.isActive = true
        }
    }

    @objc func plusClicked(_ sender: Any?) { if let i = item { sidebar?.add(in: i) } }
    @objc func moreClicked(_ sender: NSButton) { if let i = item { sidebar?.showMoreMenu(for: i, from: sender) } }
}

extension SidebarSectionOrder {
    /// Ramène toute proposition de `NSOutlineView` pendant le glisser de la section `from` (parmi `count` sections)
    /// à une frontière de la racine (`0...count`).
    static func dropBoundary(from: Int, section: Int?, isSectionHeader: Bool = false, index: Int, count: Int) -> Int? {
        guard (0..<count).contains(from) else { return nil }
        guard let s = section else {
            return (0...count).contains(index) ? index : nil
        }
        guard (0..<count).contains(s), index >= 0 || index == NSOutlineViewDropOnItemIndex else { return nil }
        if isSectionHeader && index == NSOutlineViewDropOnItemIndex {
            return from > s ? s : s + 1
        }
        return s + 1
    }
}
