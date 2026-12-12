import Foundation

/// Ce que la bibliothèque montre : par défaut les pages `.md` et les dossiers ; en option les autres fichiers et les
/// fichiers cachés (un nom qui commence par un point, ou l'attribut « caché » du Finder). Retenu pour chaque Space.
public struct LibraryFilter: Equatable, Sendable {
    public var showOtherFiles: Bool
    public var showHiddenFiles: Bool

    public init(showOtherFiles: Bool = false, showHiddenFiles: Bool = false) {
        self.showOtherFiles = showOtherFiles
        self.showHiddenFiles = showHiddenFiles
    }

    /// Règle pure : valeur effective = choix du Space s'il existe, sinon Settings.
    public static func effective(choice: Bool?, defaultSetting: Bool) -> Bool {
        choice ?? defaultSetting
    }
}

/// Une ligne de la bibliothèque : une page (`X.md`, avec ses sous-pages dans le dossier `X/` s'il existe), un
/// groupe (un dossier sans page du même nom) ou un autre fichier (ni `.md` ni dossier : une image, un PDF, un paquet…).
public struct LibraryNode: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case page
        case group
        case file
    }

    public let kind: Kind
    /// Le titre affiché : le nom du fichier sans `.md`, le nom du dossier, ou le nom complet (avec extension) d'un
    /// autre fichier.
    public let title: String
    /// Le fichier de la page (`nil` pour un groupe et pour un autre fichier).
    public let file: URL?
    /// Le dossier des sous-pages (il peut ne pas exister encore pour une page). Pour un autre fichier : le fichier
    /// lui-même, qui n'est jamais un dossier à ouvrir.
    public let folder: URL
    /// Le dossier des sous-pages contient au moins un enfant visible : la ligne se déplie.
    public let hasChildren: Bool
    /// Le nom commence par un point ou porte l'attribut « caché » : la ligne s'affiche plus pâle.
    public var isHidden = false

    /// L'élément qui représente la ligne sur le disque (le fichier d'une page, le dossier d'un groupe, un autre fichier).
    public var url: URL { file ?? folder }
}

/// Lecture de la bibliothèque : un dossier devient une liste de pages et de groupes (convention de l'export de
/// Notion : une page = un fichier `.md`, ses sous-pages dans un dossier du même nom, à côté).
public enum Library {
    public static let pageExtension = "md"
    static let pageExtensions: Set<String> = ["md", "markdown"]

    /// Ce fichier est une page (`.md`, `.markdown`) et non un autre fichier.
    public static func isPage(_ url: URL) -> Bool { pageExtensions.contains(url.pathExtension.lowercased()) }

    /// Une entrée d'un dossier retenue par le filtre.
    private enum Entry {
        case folder(hidden: Bool)
        case page(hidden: Bool)
        case file(hidden: Bool)
    }

    /// Ce que devient `url` (dans un dossier lu) selon le filtre, ou `nil` s'il est ignoré. Un fichier caché qui n'est
    /// pas une page demande les deux options.
    private static func entry(_ url: URL, filter: LibraryFilter) -> Entry? {
        let name = url.lastPathComponent
        let hidden = name.hasPrefix(".") || (try? url.resourceValues(forKeys: [.isHiddenKey]).isHidden) == true
        if hidden && !filter.showHiddenFiles { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return nil }
        if isDir.boolValue, !isPackage(url) { return .folder(hidden: hidden) }
        if !isDir.boolValue, pageExtensions.contains(url.pathExtension.lowercased()) { return .page(hidden: hidden) }
        if !isDir.boolValue, let kind = DocumentKind(url: url), !kind.isMarkdown { return .file(hidden: hidden) }
        return filter.showOtherFiles ? .file(hidden: hidden) : nil
    }

    /// Les pages, groupes et autres fichiers d'un dossier, dans l'ordre du Finder (tout mêlé, par nom affiché). Par
    /// défaut seuls les dossiers et les pages sont là ; `filter` ajoute les autres fichiers et les fichiers cachés.
    public static func children(of folder: URL, filter: LibraryFilter = LibraryFilter()) -> [LibraryNode] {
        let fm = FileManager.default
        // Les valeurs « caché » sont lues d'un coup avec la liste : pas un appel de plus par fichier.
        guard var urls = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isHiddenKey, .isPackageKey]) else { return [] }
        if urls.contains(where: { LibraryOperations.interruptedRenameOriginal($0.lastPathComponent) != nil }) {
            LibraryOperations.restoreInterruptedRenames(in: folder, listed: urls)
            urls = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isHiddenKey, .isPackageKey])) ?? []
        }
        var pages: [String: (url: URL, hidden: Bool)] = [:]
        var folders: [String: (url: URL, hidden: Bool)] = [:]
        var nodes: [LibraryNode] = []
        for listed in urls {
            let name = listed.lastPathComponent
            let url = folder.appendingPathComponent(name)
            switch entry(listed, filter: filter) {
            case .folder(let hidden)?: folders[name] = (url, hidden)
            case .page(let hidden)?: pages[url.deletingPathExtension().lastPathComponent] = (url, hidden)
            case .file(let hidden)?:
                nodes.append(LibraryNode(kind: .file, title: name, file: nil, folder: url, hasChildren: false, isHidden: hidden))
            case nil: break
            }
        }
        for (title, page) in pages {
            let sub = folder.appendingPathComponent(title, isDirectory: true)
            nodes.append(LibraryNode(kind: .page, title: title, file: page.url, folder: sub,
                                     hasChildren: folders[title] != nil && hasVisibleChildren(sub, filter: filter), isHidden: page.hidden))
        }
        for (name, f) in folders where pages[name] == nil {
            nodes.append(LibraryNode(kind: .group, title: name, file: nil, folder: f.url,
                                     hasChildren: hasVisibleChildren(f.url, filter: filter), isHidden: f.hidden))
        }
        return nodes.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            if order != .orderedSame { return order == .orderedAscending }
            // Même nom affiché (page « X » et fichier « X ») : les pages d'abord, toujours dans le même ordre.
            if ($0.kind == .file) != ($1.kind == .file) { return $1.kind == .file }
            return $0.url.path < $1.url.path
        }
    }

    /// Vrai si le dossier contient au moins un enfant visible (une page `.md`, un sous-dossier qui n'est pas un
    /// paquet, et selon `filter` un autre fichier ou un fichier caché), sans lire plus bas.
    public static func hasVisibleChildren(_ folder: URL, filter: LibraryFilter = LibraryFilter()) -> Bool {
        guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isHiddenKey, .isPackageKey]) else { return false }
        return urls.contains { entry($0, filter: filter) != nil }
    }

    /// La ligne d'un fichier `.md` (page) ou d'un dossier (la page du même nom à côté, sinon un groupe). Un autre
    /// fichier n'a de ligne que si `filter` les montre.
    public static func node(for url: URL, filter: LibraryFilter = LibraryFilter()) -> LibraryNode? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return nil }
        let parent = url.deletingLastPathComponent()
        let hidden = url.lastPathComponent.hasPrefix(".") || (try? url.resourceValues(forKeys: [.isHiddenKey]).isHidden) == true
        if isDir.boolValue && !isPackage(url) {
            let title = url.lastPathComponent
            let has = hasVisibleChildren(url, filter: filter)
            if let ext = pageExtensions.first(where: { fm.fileExists(atPath: parent.appendingPathComponent(title + "." + $0).path) }) {
                return LibraryNode(kind: .page, title: title, file: parent.appendingPathComponent(title + "." + ext), folder: url, hasChildren: has, isHidden: hidden)
            }
            return LibraryNode(kind: .group, title: title, file: nil, folder: url, hasChildren: has, isHidden: hidden)
        }
        guard !isDir.boolValue, pageExtensions.contains(url.pathExtension.lowercased()) else {
            if !isDir.boolValue, let kind = DocumentKind(url: url), !kind.isMarkdown {
                return LibraryNode(kind: .file, title: url.lastPathComponent, file: nil, folder: url, hasChildren: false, isHidden: hidden)
            }
            return filter.showOtherFiles
                ? LibraryNode(kind: .file, title: url.lastPathComponent, file: nil, folder: url, hasChildren: false, isHidden: hidden)
                : nil
        }
        let title = url.deletingPathExtension().lastPathComponent
        let folder = parent.appendingPathComponent(title, isDirectory: true)
        return LibraryNode(kind: .page, title: title, file: url, folder: folder, hasChildren: hasVisibleChildren(folder, filter: filter), isHidden: hidden)
    }

    /// Un paquet (`.app`, `.textbundle`…) s'affiche comme un fichier, pas comme un dossier à ouvrir.
    static func isPackage(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == true
    }

    /// Les pages sous ces dossiers, sans les dossiers cachés ni sautés (`SpaceWalk`) ni l'intérieur des paquets ; au plus `limit` éléments vus en
    /// tout (au-delà, les pages vues jusque-là). `nil` : arrêté par `shouldStop` (regardé au premier élément, puis tous
    /// les 64).
    public static func allPages(under roots: [URL], limit: Int, shouldStop: () -> Bool) -> [URL]? {
        var out: [URL] = []
        var seen = 0
        for root in roots {
            guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                         options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in e {
                if skipsFolder(url) { e.skipDescendants(); continue }
                seen += 1
                if seen > limit { return out }
                if seen % 64 == 1, shouldStop() { return nil }
                if pageExtensions.contains(url.pathExtension.lowercased()) { out.append(url) }
            }
        }
        return out
    }

    /// Toutes les pages sous un dossier (recherche par titre), sans les dossiers cachés ni sautés (`SpaceWalk`). `shouldStop`, regardé tous les
    /// 64 éléments, arrête la liste (rendue vide) : une recherche remplacée n'achève pas le parcours d'un grand Space.
    public static func allPages(under root: URL, shouldStop: () -> Bool = { false }) -> [URL] {
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [URL] = []
        var seen = 0
        for case let url as URL in e {
            if skipsFolder(url) { e.skipDescendants(); continue }
            seen += 1
            if seen % 64 == 0, shouldStop() { return [] }
            if pageExtensions.contains(url.pathExtension.lowercased()) { out.append(url) }
        }
        return out
    }

    /// Un dossier que les parcours sautent (`SpaceWalk`, Q192) : ni lui ni son contenu ne comptent (pas même dans la
    /// borne). Le nom d'abord : la plupart des éléments n'ont pas à lire `isDirectory`.
    static func skipsFolder(_ url: URL) -> Bool {
        SpaceWalk.skips(folderNamed: url.lastPathComponent) && (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            && SpaceWalk.skips(folderAt: url)
    }
}

/// Les noms de pages : ce qui est permis, et un nom libre.
public enum PageNames {
    public static let untitled = "Untitled"

    /// Le nom tel qu'il sera écrit sur le disque, ou `nil` s'il n'est pas permis. Un point au début n'est permis que
    /// pour un autre fichier (`allowingDot`) : une page cachée n'a pas de sens.
    public static func validated(_ name: String, allowingDot: Bool = false) -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, allowingDot || !n.hasPrefix("."), !n.contains("/"), !n.contains(":"), (n as NSString).length <= 200 else { return nil }
        return n
    }

    /// Un nom de page libre dans `folder` (ni `nom.md` ni le dossier `nom/` n'existent) : `nom`, `nom 2`, `nom 3`…
    public static func available(_ base: String, in folder: URL, ignoring: URL? = nil) -> String {
        let fm = FileManager.default
        func taken(_ n: String) -> Bool {
            let file = folder.appendingPathComponent(n + "." + Library.pageExtension)
            let dir = folder.appendingPathComponent(n)
            if let ignoring, file.standardizedFileURL == ignoring.standardizedFileURL { return false }
            return fm.fileExists(atPath: file.path) || fm.fileExists(atPath: dir.path)
        }
        if !taken(base) { return base }
        var i = 2
        while taken("\(base) \(i)") { i += 1 }
        return "\(base) \(i)"
    }
}

extension PageNames {
    /// Un nom de fichier libre dans `folder` : `photo.png`, `photo 2.png`, `photo 3.png`… (le numéro avant l'extension).
    static func availableFile(_ name: String, in folder: URL) -> String {
        let fm = FileManager.default
        if !fm.fileExists(atPath: folder.appendingPathComponent(name).path) { return name }
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var i = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem) \(i)" : "\(stem) \(i).\(ext)"
            if !fm.fileExists(atPath: folder.appendingPathComponent(candidate).path) { return candidate }
            i += 1
        }
    }
}

public enum LibraryError: Error, Equatable {
    case invalidName
    case nameTaken
    case intoItself
    case notFound
}

/// Les opérations sur les pages, coordonnées avec les autres programmes (iCloud, Nextcloud, un autre éditeur).
public enum LibraryOperations {
    /// Crée une page vide « Untitled » (ou un nom libre) dans `folder`, qu'il crée au besoin. Rend son fichier.
    @discardableResult
    public static func createPage(in folder: URL, title: String = PageNames.untitled) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = PageNames.available(PageNames.validated(title) ?? PageNames.untitled, in: folder)
        let url = folder.appendingPathComponent(name + "." + Library.pageExtension)
        try coordinateWriting(url) { try Data().write(to: $0, options: .withoutOverwriting) }
        return url
    }

    /// Le premier Space de l'assistant : le dossier `name` dans `parent` (Documents), et une page de départ dedans.
    /// Rien n'est réécrit : un dossier ou une page déjà là sont gardés tels quels. Rend le dossier et la page.
    public static func createStarterFolder(in parent: URL, named name: String, pageTitle: String,
                                           text: String) throws -> (folder: URL, page: URL) {
        let folder = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let page = folder.appendingPathComponent(pageTitle + "." + Library.pageExtension)
        if !FileManager.default.fileExists(atPath: page.path) {
            try coordinateWriting(page) { try Data(text.utf8).write(to: $0, options: .withoutOverwriting) }
        }
        return (folder, page)
    }

    /// Crée une sous-page de `page` (dans son dossier `X/`, créé au besoin).
    @discardableResult
    public static func createSubpage(of page: LibraryNode) throws -> URL {
        try createPage(in: page.folder)
    }

    /// Renomme une page (son fichier et son dossier de sous-pages) ou un groupe. Rend le nouveau nœud.
    @discardableResult
    public static func rename(_ node: LibraryNode, to newTitle: String) throws -> LibraryNode {
        guard let title = PageNames.validated(newTitle, allowingDot: node.kind == .file) else { throw LibraryError.invalidName }
        if title == node.title { return node }
        let parent = node.url.deletingLastPathComponent()
        let caseOnly = title.lowercased() == node.title.lowercased()
        if node.kind == .file {
            // Le nom entier est le titre (extension comprise) : ce que la personne tape est ce qui est écrit.
            var effectiveTitle = title
            if let kind = DocumentKind(url: node.url), !kind.isMarkdown, (effectiveTitle as NSString).pathExtension.isEmpty {
                effectiveTitle = effectiveTitle + "." + node.url.pathExtension
            }
            if effectiveTitle == node.title { return node }
            let newFile = parent.appendingPathComponent(effectiveTitle)
            if !caseOnly, FileManager.default.fileExists(atPath: newFile.path) { throw LibraryError.nameTaken }
            try move(node.url, to: newFile)
            return LibraryNode(kind: .file, title: effectiveTitle, file: nil, folder: newFile, hasChildren: false, isHidden: effectiveTitle.hasPrefix("."))
        }
        if !caseOnly, PageNames.available(title, in: parent) != title { throw LibraryError.nameTaken }
        let fm = FileManager.default
        let newFolder = parent.appendingPathComponent(title, isDirectory: true)
        if let file = node.file {
            let newFile = parent.appendingPathComponent(title + "." + file.pathExtension)
            try move(file, to: newFile)
            if fm.fileExists(atPath: node.folder.path) {
                try move(node.folder, to: newFolder)
                // Les images de la page vivent dans son dossier : ses liens suivent (`Page/a.png` → `Titre/a.png`).
                try ImageLinks.rewriteFile(newFile, folder: node.title, to: title)
            }
            return LibraryNode(kind: .page, title: title, file: newFile, folder: newFolder, hasChildren: node.hasChildren)
        }
        try move(node.folder, to: newFolder)
        return LibraryNode(kind: .group, title: title, file: nil, folder: newFolder, hasChildren: node.hasChildren)
    }

    /// Déplace une page (avec ses sous-pages) ou un groupe dans `destination`. Le nom est gardé, ou suivi d'un
    /// numéro s'il est pris.
    @discardableResult
    public static func move(_ node: LibraryNode, into destination: URL, keeping roots: [URL] = []) throws -> LibraryNode {
        let fm = FileManager.default
        let dest = destination.standardizedFileURL.resolvingSymlinksInPath()
        let own = node.folder.standardizedFileURL.resolvingSymlinksInPath()
        if dest.path == own.path || dest.path.hasPrefix(own.path + "/") { throw LibraryError.intoItself }
        let source = node.url.deletingLastPathComponent()
        if source.standardizedFileURL.resolvingSymlinksInPath().path == dest.path { return node }
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        if node.kind == .file {
            let name = PageNames.availableFile(node.title, in: destination)
            let newFile = destination.appendingPathComponent(name)
            try move(node.url, to: newFile)
            try trashEmptySubpageFolder(source, keeping: roots)
            return LibraryNode(kind: .file, title: name, file: nil, folder: newFile, hasChildren: false, isHidden: node.isHidden)
        }
        let title = PageNames.available(node.title, in: destination)
        let newFolder = destination.appendingPathComponent(title, isDirectory: true)
        if let file = node.file {
            let newFile = destination.appendingPathComponent(title + "." + file.pathExtension)
            try move(file, to: newFile)
            if fm.fileExists(atPath: node.folder.path) { try move(node.folder, to: newFolder) }
            try trashEmptySubpageFolder(source, keeping: roots)
            return LibraryNode(kind: .page, title: title, file: newFile, folder: newFolder, hasChildren: node.hasChildren)
        }
        try move(node.folder, to: newFolder)
        try trashEmptySubpageFolder(source, keeping: roots)
        return LibraryNode(kind: .group, title: title, file: nil, folder: newFolder, hasChildren: node.hasChildren)
    }

    /// Duplique une page (et ses sous-pages) à côté : « X copy ».
    @discardableResult
    public static func duplicate(_ node: LibraryNode) throws -> LibraryNode {
        let fm = FileManager.default
        let parent = node.url.deletingLastPathComponent()
        if node.kind == .file {
            // « photo.png » → « photo copy.png » (puis « photo copy 2.png »).
            let ext = (node.title as NSString).pathExtension
            let stem = (node.title as NSString).deletingPathExtension + " copy"
            let name = PageNames.availableFile(ext.isEmpty ? stem : stem + "." + ext, in: parent)
            let target = parent.appendingPathComponent(name)
            try coordinateReading(node.url) { src in try coordinateWriting(target) { try fm.copyItem(at: src, to: $0) } }
            return LibraryNode(kind: .file, title: name, file: nil, folder: target, hasChildren: false, isHidden: node.isHidden)
        }
        let title = PageNames.available(node.title + " copy", in: parent)
        let newFolder = parent.appendingPathComponent(title, isDirectory: true)
        var newFile: URL?
        if let file = node.file {
            let target = parent.appendingPathComponent(title + "." + file.pathExtension)
            try coordinateReading(file) { src in try coordinateWriting(target) { try fm.copyItem(at: src, to: $0) } }
            newFile = target
        }
        if fm.fileExists(atPath: node.folder.path) {
            try coordinateReading(node.folder) { src in try coordinateWriting(newFolder) { try fm.copyItem(at: src, to: $0) } }
            // La copie montre les images de son propre dossier, pas celles de l'original.
            if let newFile { try ImageLinks.rewriteFile(newFile, folder: node.title, to: title) }
        }
        return LibraryNode(kind: node.kind, title: title, file: newFile, folder: newFolder, hasChildren: node.hasChildren)
    }

    /// Envoie une page (et ses sous-pages) ou un groupe à la Corbeille de macOS : rien n'est effacé pour de bon.
    public static func trash(_ node: LibraryNode, keeping roots: [URL] = []) throws {
        let fm = FileManager.default
        let parent = node.url.deletingLastPathComponent()
        if node.kind == .file {
            try trashItem(node.url)
            try trashEmptySubpageFolder(parent, keeping: roots)
            return
        }
        if let file = node.file { try trashItem(file) }
        if fm.fileExists(atPath: node.folder.path) { try trashItem(node.folder) }
        try trashEmptySubpageFolder(parent, keeping: roots)
    }

    /// Si `folder` est le dossier de sous-pages d'une page (et non une racine protégée) et ne contient plus rien
    /// (hormis éventuellement `.DS_Store`), l'envoie aussi à la Corbeille. Un groupe vide est gardé.
    static func trashEmptySubpageFolder(_ folder: URL, keeping roots: [URL]) throws {
        let target = folder.standardizedFileURL.resolvingSymlinksInPath().path
        guard !roots.contains(where: { $0.standardizedFileURL.resolvingSymlinksInPath().path == target }),
              Library.node(for: folder)?.kind == .page,
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path),
              names.allSatisfy({ $0 == ".DS_Store" }) else { return }
        try trashItem(folder)
    }

    // MARK: Coordination

    /// Ce que « renommer » fait sur le disque (remplacé dans les tests, pour simuler une coupure).
    nonisolated(unsafe) static var moveItemAction: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }

    /// Le préfixe du nom temporaire d'un changement de casse : `.superdown-<UUID>-<ancien nom>`.
    static let renamePrefix = ".superdown-"

    /// L'ancien nom d'un fichier laissé sous son nom temporaire par un renommage interrompu, sinon `nil`.
    static func interruptedRenameOriginal(_ name: String) -> String? {
        guard name.hasPrefix(renamePrefix) else { return nil }
        let rest = name.dropFirst(renamePrefix.count)
        // Un UUID (36 signes), un tiret, puis l'ancien nom.
        guard rest.count > 37, UUID(uuidString: String(rest.prefix(36))) != nil,
              rest.dropFirst(36).first == "-" else { return nil }
        return String(rest.dropFirst(37))
    }

    /// Remet sous leur ancien nom les fichiers laissés par un renommage interrompu (ENR-3) ; un nom pris entre-temps
    /// donne un nom libre (`Nom 2.md`), sans rien écraser.
    static func restoreInterruptedRenames(in folder: URL, listed: [URL]) {
        for url in listed {
            guard let original = interruptedRenameOriginal(url.lastPathComponent) else { continue }
            let free = PageNames.availableFile(original, in: folder)
            do {
                try moveItemAction(url, folder.appendingPathComponent(free))
                NSLog("SuperDown : renommage interrompu, « %@ » retrouvé", free)
            } catch {
                NSLog("SuperDown : renommage interrompu, « %@ » pas retrouvé : %@", original, error.localizedDescription)
            }
        }
    }

    /// Vrai si les deux chemins désignent le même fichier (même identifiant), pas seulement des noms égaux.
    static func sameItem(_ a: URL, _ b: URL) -> Bool {
        let ia = try? URL(fileURLWithPath: a.path).resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        let ib = try? URL(fileURLWithPath: b.path).resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        guard let ia, let ib else { return false }
        return ia.isEqual(ib)
    }

    static func move(_ from: URL, to: URL) throws {
        var failure: Error?
        var coordError: NSError?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: from, options: .forMoving, writingItemAt: to,
                               options: .forReplacing, error: &coordError) { a, b in
            do {
                let fm = FileManager.default
                if a.path.lowercased() == b.path.lowercased(), a.path != b.path {
                    if !fm.fileExists(atPath: b.path) {
                        // Disque sensible à la casse, nouveau nom libre : un renommage simple.
                        try moveItemAction(a, b)
                    } else if !sameItem(a, b) {
                        // Disque sensible à la casse où l'autre nom est un autre fichier : on ne touche à rien (ENR-3).
                        throw LibraryError.nameTaken
                    } else {
                        // Changement de casse seule sur un disque insensible à la casse : passer par un nom temporaire
                        // qui garde l'ancien nom (retrouvé à l'affichage si tout s'arrête entre les deux) ; si le
                        // second renommage échoue, l'ancien nom revient.
                        let tmp = a.deletingLastPathComponent()
                            .appendingPathComponent(renamePrefix + UUID().uuidString + "-" + a.lastPathComponent)
                        try moveItemAction(a, tmp)
                        do {
                            try moveItemAction(tmp, b)
                        } catch {
                            try? moveItemAction(tmp, a)
                            throw error
                        }
                    }
                } else {
                    try moveItemAction(a, b)
                }
                // Les autres programmes qui suivent ce fichier (une page ouverte) apprennent son nouveau nom.
                coordinator.item(at: a, didMoveTo: b)
            } catch { failure = error }
        }
        if let e = coordError ?? failure { throw e }
    }

    /// Ce que « mettre à la Corbeille » fait d'un élément. Les tests le remplacent : ils ne doivent pas remplir la
    /// vraie Corbeille.
    nonisolated(unsafe) public static var trashAction: (URL) throws -> Void = {
        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }

    static func trashItem(_ url: URL) throws {
        var failure: Error?
        var coordError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { u in
            do { try trashAction(u) } catch { failure = error }
        }
        if let e = coordError ?? failure { throw e }
    }

    public static func coordinateReading<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T {
        var result: Result<T, Error>?
        var coordError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordError) { u in
            result = Result { try body(u) }
        }
        if let coordError { throw coordError }
        return try result!.get()
    }

    /// `options` : `.forReplacing` pour un nouveau fichier ou un remplacement ; `[]` pour modifier le texte d'une
    /// page qu'un autre (la page ouverte) suit : avec `.forReplacing`, il croirait son fichier effacé.
    public static func coordinateWriting(_ url: URL, options: NSFileCoordinator.WritingOptions = .forReplacing,
                                         _ body: (URL) throws -> Void) throws {
        var failure: Error?
        var coordError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: options, error: &coordError) { u in
            do { try body(u) } catch { failure = error }
        }
        if let e = coordError ?? failure { throw e }
    }
}

/// Les réglages d'un Space qui voyagent avec son dossier principal : `.superdown/space.json`.
public struct SpaceConfig: Codable, Equatable, Sendable {
    public var name: String
    /// Pages favorites, en chemins relatifs au dossier principal.
    public var favorites: [String]
    /// Icône SF Symbols du Space (issue #11) ; absente : l'icône par défaut, et la clé n'est pas écrite.
    public var icon: String?

    public init(name: String, favorites: [String] = [], icon: String? = nil) {
        self.name = name
        self.favorites = favorites
        self.icon = icon
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        favorites = (try? c.decode([String].self, forKey: .favorites)) ?? []
        icon = (try? c.decodeIfPresent(String.self, forKey: .icon)).flatMap { $0.isEmpty ? nil : $0 }
    }

    public static func url(for root: URL) -> URL {
        root.appendingPathComponent(".superdown", isDirectory: true).appendingPathComponent("space.json")
    }

    /// Lit les réglages du Space ; sans fichier, le nom du dossier.
    public static func load(root: URL) -> SpaceConfig {
        let url = url(for: root)
        if let data = try? LibraryOperations.coordinateReading(url, { try Data(contentsOf: $0) }),
           var c = try? JSONDecoder().decode(SpaceConfig.self, from: data) {
            if c.name.isEmpty { c.name = root.lastPathComponent }
            return c
        }
        return SpaceConfig(name: root.lastPathComponent)
    }

    public func save(root: URL) throws {
        let url = Self.url(for: root)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        try LibraryOperations.coordinateWriting(url) { try data.write(to: $0, options: .atomic) }
    }

    /// Chemin relatif d'un fichier du dossier principal, ou `nil` s'il est ailleurs.
    public static func relativePath(of url: URL, root: URL) -> String? {
        let r = root.standardizedFileURL.resolvingSymlinksInPath().path
        let p = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard p.hasPrefix(r + "/") else { return nil }
        return String(p.dropFirst(r.count + 1))
    }
}
