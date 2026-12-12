import AppKit
import SuperDownCore

func L(_ key: String) -> String { NSLocalizedString(key, bundle: .module, comment: "") }

/// Un emplacement d'un Space : son dossier principal ou un dossier externe ajouté.
public struct SpaceLocation: Equatable {
    public var url: URL
    /// Signet : retrouve le dossier même renommé ou déplacé.
    var bookmark: Data?
    /// Le dossier est là (un disque débranché le rend absent).
    public var available: Bool { FileManager.default.fileExists(atPath: url.path) }
    public var name: String { url.lastPathComponent }
}

/// Un élément épinglé à tous les Spaces (issue #10) : une page, un dossier, un fichier texte ou de code.
public struct PinnedItem: Equatable {
    public var url: URL
    /// Signet : retrouve l'élément même renommé ou déplacé.
    var bookmark: Data?
    /// L'élément est là (supprimé, ou sur un disque débranché : grisé).
    public var available: Bool { FileManager.default.fileExists(atPath: url.path) }
    /// Le nom montré : une page sans `.md`, un dossier ou un autre fichier avec son nom complet.
    public var displayName: String { Library.isPage(url) ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent }
    /// C'est un dossier (et non un paquet comme `.app`).
    public var isFolder: Bool { PinnedItem.isFolder(url) }

    static func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map { $0.isDirectory == true && $0.isPackage != true } ?? false
    }

    /// Ce qui peut être épinglé : une page, un dossier, un fichier texte ou de code.
    public static func canPin(_ url: URL) -> Bool {
        isFolder(url) || Library.isPage(url) || DocumentKind(url: url) != nil
    }
}

/// Un Space : un dossier principal (qui porte `.superdown/space.json`) et des emplacements externes propres à ce Mac.
public final class Space: Identifiable {
    public let id: UUID
    public private(set) var root: SpaceLocation
    public private(set) var externals: [SpaceLocation]
    public private(set) var config: SpaceConfig
    /// Dossiers dépliés dans la barre latérale (chemins).
    public var expanded: Set<String>
    /// Ordre des sections de ce Space sur ce Mac, avec les sections momentanément cachées.
    public var sectionOrder: [String] = []
    /// Dernière page ouverte.
    public var lastPage: URL?
    /// Les pages des onglets laissés ouverts dans la fenêtre de ce Space, et l'onglet actif (Q190) : ils reviennent à
    /// la réouverture de la fenêtre.
    public var openTabs: [URL] = []
    public var activeTab = 0
    /// View › Show Other Files / Show Hidden Files : choix propre à ce Space, nil tant qu'il n'a jamais
    /// été réglé par le menu View (il suit alors les Réglages généraux).
    public var customShowOtherFiles: Bool?
    public var customShowHiddenFiles: Bool?
    /// Le type choisi dans le filtre de la barre latérale (issue #15), nil : tous.
    public var typeFilter: String?
    weak var store: SpaceStore?

    public var showOtherFiles: Bool {
        get {
            let def = store?.defaultShowOtherFiles ?? SpaceStore.shared.defaultShowOtherFiles
            return Self.effective(choice: customShowOtherFiles, defaultSetting: def)
        }
        set { customShowOtherFiles = newValue }
    }

    public var showHiddenFiles: Bool {
        get {
            let def = store?.defaultShowHiddenFiles ?? SpaceStore.shared.defaultShowHiddenFiles
            return Self.effective(choice: customShowHiddenFiles, defaultSetting: def)
        }
        set { customShowHiddenFiles = newValue }
    }

    /// Règle pure : valeur effective = choix du Space s'il existe, sinon Settings.
    public static func effective(choice: Bool?, defaultSetting: Bool) -> Bool {
        LibraryFilter.effective(choice: choice, defaultSetting: defaultSetting)
    }

    init(id: UUID, root: SpaceLocation, externals: [SpaceLocation], expanded: Set<String>, lastPage: URL?,
         showOtherFiles: Bool? = nil, showHiddenFiles: Bool? = nil) {
        self.id = id
        self.root = root
        self.externals = externals
        self.expanded = expanded
        self.lastPage = lastPage
        self.customShowOtherFiles = showOtherFiles
        self.customShowHiddenFiles = showHiddenFiles
        config = SpaceConfig.load(root: root.url)
    }

    public var name: String { config.name }
    /// Ce que la barre latérale de ce Space montre.
    public var libraryFilter: LibraryFilter { LibraryFilter(showOtherFiles: showOtherFiles, showHiddenFiles: showHiddenFiles) }
    public var locations: [SpaceLocation] { [root] + externals }

    /// L'emplacement qui contient `url`, s'il y en a un.
    public func location(containing url: URL) -> SpaceLocation? {
        let p = url.standardizedFileURL.resolvingSymlinksInPath().path
        return locations.first {
            let r = $0.url.standardizedFileURL.resolvingSymlinksInPath().path
            return p == r || p.hasPrefix(r + "/")
        }
    }

    public func contains(_ url: URL) -> Bool { location(containing: url) != nil }

    // MARK: Réglages qui voyagent avec le dossier

    public func rename(_ name: String) throws {
        guard let n = PageNames.validated(name) else { return }
        config.name = n
        try config.save(root: root.url)
    }

    /// L'icône SF Symbols du Space (celle par défaut s'il n'en a pas choisi).
    public var iconName: String { config.icon ?? SpaceIcons.defaultName }

    /// Change l'icône (`nil` ou l'icône par défaut : la clé est retirée). `space.json` n'est réécrit que si elle change.
    public func setIcon(_ name: String?) throws {
        let icon = name == SpaceIcons.defaultName || name?.isEmpty == true ? nil : name
        guard icon != config.icon else { return }
        config.icon = icon
        try config.save(root: root.url)
    }

    public func isFavorite(_ url: URL) -> Bool { favoriteKey(url).map(config.favorites.contains) ?? false }

    /// Favori : chemin relatif au dossier principal, ou chemin complet pour un emplacement externe.
    func favoriteKey(_ url: URL) -> String? {
        SpaceConfig.relativePath(of: url, root: root.url) ?? (contains(url) ? url.standardizedFileURL.path : nil)
    }

    public func setFavorite(_ url: URL, _ on: Bool) throws {
        guard let key = favoriteKey(url) else { return }
        config.favorites.removeAll { $0 == key }
        if on { config.favorites.append(key) }
        try config.save(root: root.url)
    }

    /// Un favori a changé de chemin (page renommée ou déplacée).
    public func favoriteMoved(from old: URL, to new: URL) {
        guard let a = favoriteKey(old), config.favorites.contains(a), let b = favoriteKey(new) else { return }
        config.favorites = config.favorites.map { $0 == a ? b : $0 }
        try? config.save(root: root.url)
    }

    /// Les pages favorites qui existent encore, dans l'ordre où elles ont été ajoutées.
    public var favoriteURLs: [URL] {
        config.favorites.compactMap { key in
            let url = key.hasPrefix("/") ? URL(fileURLWithPath: key) : root.url.appendingPathComponent(key)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    }

    func reloadConfig() { config = SpaceConfig.load(root: root.url) }

    // MARK: Emplacements (propres à ce Mac)

    /// Ajoute un dossier externe. Refusé s'il y est déjà, s'il est dans un emplacement ou en contient un.
    public func addExternal(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.resolvingSymlinksInPath().path
        for l in locations {
            let r = l.url.standardizedFileURL.resolvingSymlinksInPath().path
            if p == r || p.hasPrefix(r + "/") || r.hasPrefix(p + "/") { return false }
        }
        externals.append(SpaceLocation(url: url, bookmark: try? url.bookmarkData()))
        return true
    }

    public func removeExternal(_ url: URL) {
        externals.removeAll { $0.url.standardizedFileURL == url.standardizedFileURL }
    }
}

/// Les Spaces de ce Mac, gardés dans les préférences de l'app (signets des dossiers, état de la barre latérale).
public final class SpaceStore {
    public static let shared = SpaceStore(defaults: AppDefaults.current)
    public static let changed = Notification.Name("SuperDownSpacesChanged")
    let defaults: UserDefaults
    public private(set) var spaces: [Space] = []
    public var defaultShowOtherFiles: Bool {
        get { defaults.bool(forKey: "showOtherFiles") }
        set {
            defaults.set(newValue, forKey: "showOtherFiles")
            SpaceWindows.shared.defaultFilterChanged()
        }
    }
    public var defaultShowHiddenFiles: Bool {
        get { defaults.bool(forKey: "showHiddenFiles") }
        set {
            defaults.set(newValue, forKey: "showHiddenFiles")
            SpaceWindows.shared.defaultFilterChanged()
        }
    }
    /// Les Spaces dont la fenêtre était ouverte (rouverts au lancement).
    public var openSpaceIDs: [UUID] {
        get { (defaults.stringArray(forKey: "SuperDownOpenSpaces") ?? []).compactMap(UUID.init) }
        set { defaults.set(newValue.map(\.uuidString), forKey: "SuperDownOpenSpaces") }
    }
    /// Les Spaces par ordre d'utilisation récente (le plus récent en tête).
    public var recentSpaceIDs: [UUID] {
        get { (defaults.stringArray(forKey: "SuperDownRecentSpaces") ?? []).compactMap(UUID.init) }
        set { defaults.set(newValue.map(\.uuidString), forKey: "SuperDownRecentSpaces") }
    }

    /// Les identifiants des Spaces connus par ordre de récence (du plus récent au plus ancien).
    /// Inclut les Spaces existants pas encore enregistrés dans les récents (les derniers créés en premier).
    public var orderedRecentSpaceIDs: [UUID] {
        var result: [UUID] = []
        let existingIDs = Set(spaces.map(\.id))
        for id in recentSpaceIDs where existingIDs.contains(id) {
            result.append(id)
        }
        for s in spaces.reversed() where !result.contains(s.id) {
            result.append(s.id)
        }
        return result
    }

    /// Enregistre l'utilisation d'un Space (le place en tête des récents).
    public func recordUsage(of id: UUID) {
        guard spaces.contains(where: { $0.id == id }) else { return }
        var ids = recentSpaceIDs.filter { $0 != id }
        ids.insert(id, at: 0)
        recentSpaceIDs = ids
    }

    /// Le dernier Space utilisé parmi ceux qui existent et dont le dossier est disponible.
    public func lastUsedSpace() -> Space? {
        orderedRecentSpaceIDs.lazy.compactMap { self.space(id: $0) }.first(where: { $0.root.available })
    }


    struct Record: Codable {
        var id: UUID
        var root: Loc
        var externals: [Loc]
        var expanded: [String]
        var sectionOrder: [String]?
        var lastPage: String?
        /// Absents des enregistrements d'avant la 0.4.0 : éteints.
        var showOtherFiles: Bool?
        var showHiddenFiles: Bool?
        /// Absent avant le filtre par type : tous.
        var typeFilter: String?
        /// Absents avant les onglets maison (Q190) : un seul onglet.
        var openTabs: [String]?
        var activeTab: Int?
        struct Loc: Codable {
            var path: String
            var bookmark: Data?
        }
    }

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        load()
        loadPinned()
    }

    static func resolve(_ loc: Record.Loc) -> SpaceLocation {
        if let (url, bookmark) = resolveBookmark(loc.bookmark) { return SpaceLocation(url: url, bookmark: bookmark) }
        return SpaceLocation(url: URL(fileURLWithPath: loc.path, isDirectory: true), bookmark: loc.bookmark)
    }

    /// L'élément d'un signet, et le signet à garder (refait s'il est périmé).
    static func resolveBookmark(_ data: Data?) -> (URL, Data)? {
        guard let data else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else { return nil }
        return (url, stale ? (try? url.bookmarkData()) ?? data : data)
    }

    func load() {
        guard let data = defaults.data(forKey: "SuperDownSpaces"),
              let records = try? JSONDecoder().decode([Record].self, from: data) else { return }
        spaces = records.map { r in
            let s = Space(id: r.id, root: Self.resolve(r.root), externals: r.externals.map(Self.resolve),
                          expanded: Set(r.expanded), lastPage: r.lastPage.map { URL(fileURLWithPath: $0) },
                          showOtherFiles: r.showOtherFiles, showHiddenFiles: r.showHiddenFiles)
            s.store = self
            s.typeFilter = r.typeFilter
            s.openTabs = (r.openTabs ?? []).map { URL(fileURLWithPath: $0) }
            s.activeTab = r.activeTab ?? 0
            // Un signet peut rendre /private/var pour /var, ou suivre un dossier renommé.
            // Les identifiants enregistrés suivent les emplacements résolus, sans perdre leur rang ni leur repli.
            let locations = zip([r.root] + r.externals, [s.root] + s.externals)
            let keys = Dictionary(locations.map { ("section:" + $0.0.path, "section:" + $0.1.url.path) },
                                  uniquingKeysWith: { first, _ in first })
            s.sectionOrder = (r.sectionOrder ?? []).map { keys[$0] ?? $0 }
            for (old, new) in keys where old != new {
                if s.expanded.remove("collapsed:" + old) != nil { s.expanded.insert("collapsed:" + new) }
            }
            return s
        }
    }

    public func save() {
        let records = spaces.map { s in
            Record(id: s.id, root: .init(path: s.root.url.path, bookmark: s.root.bookmark ?? (try? s.root.url.bookmarkData())),
                   externals: s.externals.map { .init(path: $0.url.path, bookmark: $0.bookmark ?? (try? $0.url.bookmarkData())) },
                   expanded: Array(s.expanded).sorted(), sectionOrder: s.sectionOrder, lastPage: s.lastPage?.path,
                   showOtherFiles: s.customShowOtherFiles, showHiddenFiles: s.customShowHiddenFiles, typeFilter: s.typeFilter,
                   openTabs: s.openTabs.isEmpty ? nil : s.openTabs.map(\.path), activeTab: s.openTabs.isEmpty ? nil : s.activeTab)
        }
        defaults.set(try? JSONEncoder().encode(records), forKey: "SuperDownSpaces")
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    /// Le Space de ce dossier (créé s'il n'existe pas encore sur ce Mac).
    @discardableResult
    public func space(forRoot url: URL) -> Space {
        let p = url.standardizedFileURL.resolvingSymlinksInPath().path
        if let s = spaces.first(where: { $0.root.url.standardizedFileURL.resolvingSymlinksInPath().path == p }) { return s }
        let s = Space(id: UUID(), root: SpaceLocation(url: url, bookmark: try? url.bookmarkData()), externals: [],
                      expanded: [], lastPage: nil)
        s.store = self
        spaces.append(s)
        recordUsage(of: s.id)
        save()
        return s
    }

    public func space(id: UUID) -> Space? { spaces.first { $0.id == id } }

    /// Le Space qui contient ce fichier.
    public func space(containing url: URL) -> Space? { spaces.first { $0.contains(url) } }

    /// Les Spaces à ouvrir au lancement : `always` (Réglages › Spaces › When SuperDown opens) s'il existe encore et
    /// que son dossier est là, sinon ceux qui étaient ouverts.
    public func spacesToOpen(always: UUID?) -> [Space] {
        if let always, let s = space(id: always), s.root.available { return [s] }
        return openSpaceIDs.compactMap { space(id: $0) }.filter(\.root.available)
    }

    /// Retire un Space de ce Mac : ses fichiers restent.
    public func remove(_ space: Space) {
        spaces.removeAll { $0.id == space.id }
        openSpaceIDs.removeAll { $0 == space.id }
        recentSpaceIDs.removeAll { $0 == space.id }
        save()
    }

    // MARK: Épinglés à tous les Spaces (issue #10)

    /// Un élément a été épinglé, retiré ou déplacé : la section « Pinned » de chaque barre latérale suit.
    public static let pinnedChanged = Notification.Name("SuperDownPinnedChanged")
    /// Les éléments épinglés, dans l'ordre de la section « Pinned ». Rangés dans les préférences de l'app (communs à
    /// tous les Spaces, donc pas dans un `space.json`), en signets.
    public private(set) var pinned: [PinnedItem] = []
    /// La section « Pinned » est repliée : un seul état pour toute l'app, pas un par Space (Q34).
    public var pinnedCollapsed: Bool {
        get { defaults.bool(forKey: "SuperDownPinnedCollapsed") }
        set {
            guard newValue != pinnedCollapsed else { return }
            defaults.set(newValue, forKey: "SuperDownPinnedCollapsed")
            NotificationCenter.default.post(name: Self.pinnedChanged, object: self)
        }
    }

    private func loadPinned() {
        guard let data = defaults.data(forKey: "SuperDownPinned"),
              let records = try? JSONDecoder().decode([Record.Loc].self, from: data) else { return }
        pinned = records.map { r in
            if let (url, bookmark) = Self.resolveBookmark(r.bookmark), !Self.isInTrash(url) { return PinnedItem(url: url, bookmark: bookmark) }
            return PinnedItem(url: URL(fileURLWithPath: r.path), bookmark: r.bookmark)
        }
    }

    private func savePinned() {
        let records = pinned.map { Record.Loc(path: $0.url.path, bookmark: $0.bookmark) }
        defaults.set(try? JSONEncoder().encode(records), forKey: "SuperDownPinned")
        NotificationCenter.default.post(name: Self.pinnedChanged, object: self)
    }

    private func pinnedIndex(_ url: URL) -> Int? {
        let p = url.standardizedFileURL.resolvingSymlinksInPath().path
        return pinned.firstIndex { $0.url.standardizedFileURL.resolvingSymlinksInPath().path == p }
    }

    public func isPinned(_ url: URL) -> Bool { pinnedIndex(url) != nil }

    /// Épingle `url` à la place `index` (au bout sinon) ; déjà épinglé, il est déplacé à `index` s'il est donné.
    public func pin(_ url: URL, at index: Int? = nil) {
        if let i = pinnedIndex(url) {
            if let index { movePinned(from: i, to: index) }
            return
        }
        let item = PinnedItem(url: url, bookmark: try? url.bookmarkData())
        pinned.insert(item, at: min(max(index ?? pinned.count, 0), pinned.count))
        savePinned()
    }

    public func unpin(_ url: URL) {
        guard let i = pinnedIndex(url) else { return }
        pinned.remove(at: i)
        savePinned()
    }

    /// Déplace l'épinglé `from` avant celui qui est à la place `to` (`pinned.count` : au bout).
    public func movePinned(from: Int, to: Int) {
        guard pinned.indices.contains(from) else { return }
        let target = min(max(to > from ? to - 1 : to, 0), pinned.count - 1)
        guard target != from else { return }
        pinned.insert(pinned.remove(at: from), at: target)
        savePinned()
    }

    /// Retrouve par leur signet les épinglés qui ne sont plus à leur chemin (renommés ou déplacés, dans l'app ou
    /// ailleurs). Une page jetée à la corbeille n'y est pas suivie : elle reste introuvable.
    public func refreshPinned() {
        var changed = false
        for i in pinned.indices where !pinned[i].available {
            guard let (url, bookmark) = Self.resolveBookmark(pinned[i].bookmark), !Self.isInTrash(url),
                  FileManager.default.fileExists(atPath: url.path) else { continue }
            pinned[i] = PinnedItem(url: url, bookmark: bookmark)
            changed = true
        }
        if changed { savePinned() }
    }

    static func isInTrash(_ url: URL) -> Bool { url.pathComponents.contains(".Trash") }
}

/// Ordre local des sections : les identifiants restent indépendants des lignes visibles.
enum SidebarSectionOrder {
    static func merged(saved: [String], present: [String]) -> [String] {
        let available = Set(present)
        var seen = Set<String>()
        return (saved + present).filter { available.contains($0) && seen.insert($0).inserted }
    }
    /// `index` est une frontière dans l'ordre avant le déplacement (comme NSOutlineView).
    static func moving(_ key: String, to index: Int, in order: [String]) -> [String] {
        guard (0...order.count).contains(index), let from = order.firstIndex(of: key) else { return order }
        var result = order
        result.remove(at: from)
        result.insert(key, at: index > from ? index - 1 : index)
        return result
    }
}
