import Foundation

/// Ce que fait ⌘-clic sur un lien (décision Q99, audit SEC-1).
public enum LinkAction: Equatable, Sendable {
    /// Ouvrir sans demander : `http`, `https`, `mailto`.
    case open(URL)
    /// Une page `.md` du Space : ouverte dans la fenêtre du Space.
    case openPage(URL)
    /// Tout le reste (autre schéma, autre fichier, dossier, page hors du Space) : demander d'abord, en montrant
    /// l'adresse entière.
    case confirm(URL)
    /// Une app, un script ou un fichier exécutable : jamais ouvert, un message le dit.
    case refuse(URL)
    /// Rien à ouvrir : lien vide, ancre `#titre`, page du Space introuvable, chemin relatif d'un document jamais
    /// enregistré.
    case none
}

/// Ce que l'on sait d'un fichier visé par un lien.
public struct LinkFileFacts: Equatable, Sendable {
    /// Le chemin, liens symboliques suivis.
    public var resolved: URL
    public var exists: Bool
    public var isDirectory: Bool
    /// Un fichier ordinaire (pas un dossier) marqué exécutable.
    public var isExecutable: Bool

    public init(resolved: URL, exists: Bool, isDirectory: Bool, isExecutable: Bool) {
        self.resolved = resolved
        self.exists = exists
        self.isDirectory = isDirectory
        self.isExecutable = isExecutable
    }
}

/// La lecture du disque dont la règle a besoin (remplacée par un faux disque dans les tests).
public struct LinkFileSystem: Sendable {
    public var facts: @Sendable (URL) -> LinkFileFacts

    public init(facts: @escaping @Sendable (URL) -> LinkFileFacts) { self.facts = facts }

    /// Le vrai disque.
    public static let disk = LinkFileSystem { url in
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        let fm = FileManager.default
        let exists = fm.fileExists(atPath: resolved.path, isDirectory: &isDir)
        return LinkFileFacts(resolved: resolved, exists: exists, isDirectory: isDir.boolValue,
                             isExecutable: exists && !isDir.boolValue && fm.isExecutableFile(atPath: resolved.path))
    }
}

/// La règle de ⌘-clic sur un lien `[texte](adresse)` : quoi ouvrir sans demander, quoi demander, quoi refuser.
/// Fonction pure : le disque n'est lu que par `fileSystem`.
public enum LinkPolicy {
    /// Schémas ouverts sans demander.
    static let trustedSchemes: Set<String> = ["http", "https", "mailto"]
    /// Pages ouvertes dans le Space.
    static let pageExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]
    /// Ce qui lance un programme quand macOS l'ouvre : apps et leurs morceaux, scripts, installeurs, raccourcis
    /// vers d'autres fichiers (`.fileloc`, `.inetloc`, `.webloc`).
    static let programExtensions: Set<String> = [
        "app", "appex", "xpc", "bundle", "plugin", "prefpane", "kext", "osax", "qlgenerator", "mdimporter", "saver",
        "command", "tool", "terminal", "sh", "bash", "zsh", "csh", "tcsh", "ksh", "fish",
        "workflow", "action", "scpt", "scptd", "applescript", "py", "pyw", "pl", "rb", "php", "jar",
        "pkg", "mpkg", "dylib", "so", "fileloc", "inetloc", "webloc",
    ]

    public static func action(for link: String, page: URL?, spaceRoots: [URL],
                              fileSystem: LinkFileSystem = .disk) -> LinkAction {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("#") else { return .none }
        if text.lowercased().hasPrefix("www.") {
            return URL(string: "https://" + text).map(LinkAction.open) ?? .none
        }
        if let scheme = scheme(of: text) {
            guard let url = URL(string: text) ?? text.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed)
                .flatMap(URL.init(string:)) else { return .none }
            if trustedSchemes.contains(scheme) { return .open(url) }
            guard scheme == "file" else { return .confirm(url) }
            return fileAction(URL(fileURLWithPath: url.path), page: page, spaceRoots: spaceRoots, fileSystem: fileSystem)
        }
        guard let url = pathURL(text, page: page) else { return .none }
        return fileAction(url, page: page, spaceRoots: spaceRoots, fileSystem: fileSystem)
    }

    /// Le fichier visé par un lien écrit comme un chemin (sans schéma) : sans `#ancre` ni `?requête`, `%20` décodé, lu
    /// depuis le dossier de la page ; `nil` pour un chemin vide ou relatif d'un document jamais enregistré.
    static func pathURL(_ text: String, page: URL?) -> URL? {
        var path = text
        if let cut = path.firstIndex(where: { $0 == "#" || $0 == "?" }) { path = String(path[..<cut]) }
        path = path.removingPercentEncoding ?? path
        guard !path.isEmpty else { return nil }
        let url: URL
        if path.hasPrefix("/") {
            url = URL(fileURLWithPath: path)
        } else if path.hasPrefix("~/") {
            url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        } else {
            guard let page else { return nil }
            url = page.deletingLastPathComponent().appendingPathComponent(path)
        }
        return url.standardizedFileURL
    }

    /// Le schéma d'une adresse (`https`, `file`, `x-apple.systempreferences`…), en minuscules ; `nil` pour un chemin.
    static func scheme(of text: String) -> String? {
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let s = text[..<colon]
        guard let first = s.first, first.isASCII, first.isLetter,
              s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) }) else { return nil }
        return s.lowercased()
    }

    static func fileAction(_ url: URL, page: URL?, spaceRoots: [URL], fileSystem: LinkFileSystem) -> LinkAction {
        let facts = fileSystem.facts(url)
        let ext = facts.resolved.pathExtension.lowercased()
        if isProgram(url) || isProgram(facts.resolved) { return .refuse(url) }
        if pageExtensions.contains(ext), !facts.isDirectory, isInside(facts.resolved, spaceRoots, fileSystem) {
            return facts.exists ? .openPage(url) : .none
        }
        if facts.isExecutable { return .refuse(url) }
        return .confirm(url)
    }

    /// Une app, un script, un installeur (par son extension ; le programme rangé dans une app est refusé comme
    /// fichier exécutable).
    static func isProgram(_ url: URL) -> Bool {
        programExtensions.contains(url.pathExtension.lowercased())
    }

    static func isInside(_ url: URL, _ roots: [URL], _ fileSystem: LinkFileSystem) -> Bool {
        let parts = url.standardizedFileURL.pathComponents
        return roots.contains { root in
            let r = fileSystem.facts(root).resolved.standardizedFileURL.pathComponents
            return parts.count > r.count && Array(parts.prefix(r.count)) == r
        }
    }
}

/// Réglage Editor › Remote Images (décision Q100, audit SEC-2) : quand télécharger les images du web.
public enum RemoteImages: String, CaseIterable, Sendable {
    /// Dans les pages d'un Space, pas dans une page ouverte seule (d'office).
    case inSpaces
    case always
    case never

    public static let key = "remoteImages"
    public static let `default` = RemoteImages.inSpaces

    public init(stored: String?) { self = stored.flatMap(RemoteImages.init(rawValue:)) ?? .default }

    public func allows(inSpace: Bool) -> Bool {
        switch self {
        case .inSpaces: inSpace
        case .always: true
        case .never: false
        }
    }
}
