import AppKit
import SuperDownCore
import Synchronization

/// Le filtre par type de la barre latérale (issue #15) : un petit bouton-menu à droite du nom du Space, visible
/// seulement si des pages du Space ont un type (`type`, ou `metadata.type`, dans leur en-tête YAML). Il propose
/// « All » et chaque type trouvé ; un type choisi ne laisse dans l'arborescence que les pages de ce type et les pages
/// sans type (règles dans `PageTypeIndex`). Le choix est retenu par Space (`Space.typeFilter`).
///
/// Le Space est parcouru en arrière-plan (les premiers Ko de chaque page) à l'ouverture, au changement de Space, au
/// choix d'un type et quand un changement sur le disque signalé par FSEvents (ici ou dans un autre programme) peut
/// changer les types (`PageTypeIndex.rescan(after:)`). Seuls la liste des types et, avec un type choisi, les chemins
/// cachés restent en mémoire.
///
/// Jamais plus d'un parcours à la fois (`ScanQueue`, 0.8.0 : une dizaine tournaient ensemble sur un grand Space où des
/// fichiers changeaient sans arrêt) : les événements sont regroupés (0,5 s), un événement pendant un parcours en
/// demande un seul de plus à la fin, et le parcours est arrêté au changement de Space ou à la fermeture.
final class SidebarTypeFilter: NSObject {
    let button = NSButton()
    /// Appelé quand le bouton paraît ou disparaît (le champ de recherche lui réserve alors sa place).
    var onVisibilityChange: (() -> Void)?
    /// Du texte est tapé dans la recherche, la croix d'effacement prend la place de l'icône (le type choisi, lui,
    /// reste appliqué).
    var isTyping = false {
        didSet { if isTyping != oldValue { updateButton() } }
    }
    private weak var sidebar: SidebarController?
    private(set) var index = PageTypeIndex()
    /// Ce que la barre montrait au dernier parcours (fichiers cachés, autres fichiers).
    private var scannedFilter: LibraryFilter?
    /// Ce que demandent les changements arrivés depuis le dernier départ : un parcours complet, ou seulement ces
    /// pages et ces dossiers.
    private var wantsFullScan = false
    private var pagesToCheck = Set<String>()
    private var foldersToCheck = Set<String>()
    /// `weak` : un parcours qui finit peut rendre son résultat juste après la fermeture de la barre.
    private lazy var queue = ScanQueue<(PageTypeIndex, String?)>(delay: Self.delay, make: { [weak self] in self?.nextScan() },
                                                                 apply: { [weak self] in self?.apply($0.0, type: $0.1) })

    /// Le regroupement des événements (raccourci par les tests).
    static var delay: Duration = .milliseconds(500)
    /// La limite d'un parcours (abaissée par les tests).
    static var scanLimit = PageTypeIndex.scanLimit

    /// Un parcours en arrière-plan est en cours ou attendu.
    var isScanning: Bool { queue.isBusy }

    /// Attend la fin des parcours en arrière-plan (pour les tests).
    func scanned() async { await queue.idle() }

    /// Le type choisi pour le Space affiché (`nil` : tous).
    var chosen: String? { sidebar?.space.typeFilter }

    /// Prépare le bouton (placé par la barre latérale, dans le champ de recherche) et lit les types du Space.
    func install(sidebar: SidebarController) {
        self.sidebar = sidebar
        button.bezelStyle = .accessoryBarAction
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(showMenu(_:))
        button.toolTip = L("Filter by Type")
        button.setAccessibilityLabel(L("Filter by Type"))
        button.setAccessibilityIdentifier("TypeFilter")
        button.translatesAutoresizingMaskIntoConstraints = false
        spaceChanged()
    }

    /// Un autre Space (ou ses dossiers ont changé) : rien du précédent n'est gardé, son parcours est arrêté, le nouveau
    /// est parcouru en arrière-plan, jamais sur le fil principal (un très grand Space gelait l'ouverture). Avec un type
    /// retenu, l'arborescence s'affiche d'abord entière, puis filtrée à l'arrivée du parcours ; le bouton montre déjà
    /// le filtre.
    func spaceChanged() {
        index = PageTypeIndex()
        updateButton()
        stop()
        rescan()
    }

    /// La fenêtre se ferme : le parcours en cours s'arrête, rien d'autre n'est lancé.
    func stop() {
        queue.cancel()
        wantsFullScan = false
        pagesToCheck = []
        foldersToCheck = []
    }

    /// Relit les types en arrière-plan, sans attendre si rien n'est en cours ; la barre se relit si les lignes cachées
    /// changent.
    func rescan() {
        wantsFullScan = true
        queue.request(immediately: true)
    }

    /// Le nombre de travaux lancés (parcours complets ou lectures des seuls changements), et de parcours complets
    /// (pour les tests).
    var scansStarted: Int { queue.started }
    var fullScans: Int { fullScanCount.value.load(ordering: .relaxed) }
    private final class Counter: Sendable { let value = Atomic<Int>(0) }
    private let fullScanCount = Counter()

    /// Des fichiers ont changé sur le disque (`nil` : on ne sait pas lesquels) : relit ce qui peut avoir changé.
    func diskChanged(_ changes: [DiskChange]?) {
        guard let sidebar else { return }
        let roots = sidebar.space.locations.filter(\.available).map(\.url)
        switch PageTypeIndex.rescan(after: changes, roots: roots, filter: sidebar.space.libraryFilter, typeChosen: chosen != nil) {
        case .none: return
        case .full: wantsFullScan = true
        case let .check(pages, folders):
            pagesToCheck.formUnion(pages)
            foldersToCheck.formUnion(folders)
        }
        queue.request()
    }

    /// Le parcours qui part maintenant, avec l'état du moment : complet, ou seulement les pages et dossiers changés
    /// (complet s'ils apportent un type nouveau). `nil` : rien à faire.
    private func nextScan() -> ScanQueue<(PageTypeIndex, String?)>.Work? {
        guard let sidebar else { return nil }
        let roots = sidebar.space.locations.filter(\.available).map(\.url)
        let filter = sidebar.space.libraryFilter
        let type = chosen
        let full = wantsFullScan || type != nil
        let pages = Array(pagesToCheck), folders = Array(foldersToCheck)
        let known = Set(index.types)
        wantsFullScan = false
        pagesToCheck = []
        foldersToCheck = []
        if full { scannedFilter = filter }
        guard full || !pages.isEmpty || !folders.isEmpty else { return nil }
        let counter = fullScanCount
        let limit = Self.scanLimit
        return { stop in
            if !full {
                guard PageTypeIndex.needsFullScan(pages: pages, folders: folders, known: known, filter: filter, shouldStop: stop) == true else { return nil }
            }
            counter.value.add(1, ordering: .relaxed)
            return PageTypeIndex.scan(roots, filter: filter, type: type, limit: limit, shouldStop: stop).map { ($0, type) }
        }
    }

    private func apply(_ found: PageTypeIndex, type: String?) {
        guard type == chosen else { return }
        // Parcours arrêté à la limite (Space énorme) : le type peut être plus loin, le choix est gardé.
        if let type, !found.truncated, !found.types.contains(type) {
            reset(found)
            sidebar?.reload()
            return
        }
        let changed = found.hidden != index.hidden
        index = found
        updateButton()
        if changed { sidebar?.reload() }
    }

    /// Plus aucune page du type choisi : retour à « All » (sinon le bouton pourrait disparaître avec un filtre actif).
    private func reset(_ found: PageTypeIndex) {
        if let space = sidebar?.space {
            space.typeFilter = nil
            (space.store ?? .shared).save()
        }
        index = PageTypeIndex(types: found.types)
        updateButton()
    }

    /// Les lignes d'un dossier, sans celles que le filtre cache. View › Show Other Files / Show Hidden Files a changé
    /// depuis le dernier parcours (la barre se relit) : les types sont relus en arrière-plan.
    func filtered(_ nodes: [LibraryNode]) -> [LibraryNode] {
        if let sidebar, sidebar.space.libraryFilter != scannedFilter { rescan() }
        return chosen == nil ? nodes : index.filtered(nodes)
    }

    func choose(_ type: String?) {
        guard let space = sidebar?.space, type != space.typeFilter else { return }
        space.typeFilter = type
        (space.store ?? .shared).save()
        // Parcouru en arrière-plan : l'arborescence reste entière (rien de caché selon l'ancien type) jusqu'à l'arrivée.
        index = PageTypeIndex(types: index.types)
        updateButton()
        stop()
        rescan()
        sidebar?.reload()
    }

    private func updateButton() {
        button.isHidden = (index.types.isEmpty && chosen == nil) || isTyping
        onVisibilityChange?()
        let symbol = chosen == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: L("Filter by Type"))
        button.setAccessibilityValue(chosen ?? L("All"))
    }

    /// Le menu du bouton : « All », puis les types trouvés ; le choix en cours est coché. Fait à chaque clic.
    func menu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ type: String?) {
            let item = NSMenuItem(title: title, action: #selector(picked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = type
            item.state = type == chosen ? .on : .off
            menu.addItem(item)
        }
        add(L("All"), nil)
        menu.addItem(.separator())
        // Pendant le premier parcours, le type retenu est déjà proposé (coché).
        for t in index.types { add(t, t) }
        if let c = chosen, !index.types.contains(c) { add(c, c) }
        // Parcours coupé à la limite : les types sont ceux des éléments vus, et rien n'est caché (Q29 à Q33).
        if index.truncated {
            menu.addItem(.separator())
            let note = NSMenuItem(title: L("Space too large to filter"), action: nil, keyEquivalent: "")
            note.isEnabled = false
            menu.addItem(note)
        }
        return menu
    }

    @objc func showMenu(_ sender: NSButton) {
        menu().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc func picked(_ sender: NSMenuItem) { choose(sender.representedObject as? String) }
}

/// La `description` de l'en-tête d'une page en info-bulle, lue seulement au moment où l'info-bulle s'affiche : rien
/// n'est lu pour les lignes qu'on ne survole pas, rien n'est gardé.
extension SidebarCell: NSViewToolTipOwner {
    func updateDescriptionToolTip() {
        removeAllToolTips()
        guard let url = item?.pageURL, Library.isPage(url) else { return }
        addToolTip(bounds, owner: self, userData: nil)
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let url = item?.pageURL, Library.isPage(url) else { return "" }
        return PageHeader.headerText(ofFileAt: url).flatMap(PageHeader.pageDescription(inHeader:)) ?? ""
    }
}
