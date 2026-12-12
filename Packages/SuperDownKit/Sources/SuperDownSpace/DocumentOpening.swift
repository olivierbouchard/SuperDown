import AppKit
import Foundation

public enum DocumentDestination: Equatable {
    case space(Space)
    case newTab(SpaceWindowController)
    case lastUsedSpace(Space)
    case standalone

    public static func == (lhs: DocumentDestination, rhs: DocumentDestination) -> Bool {
        switch (lhs, rhs) {
        case (.space(let a), .space(let b)): return a.id == b.id
        case (.newTab(let a), .newTab(let b)): return a === b
        case (.lastUsedSpace(let a), .lastUsedSpace(let b)): return a.id == b.id
        case (.standalone, .standalone): return true
        default: return false
        }
    }
}

public enum FolderDestination: Equatable {
    case existingSpace(Space)
    case createSpace(URL)

    public static func == (lhs: FolderDestination, rhs: FolderDestination) -> Bool {
        switch (lhs, rhs) {
        case (.existingSpace(let a), .existingSpace(let b)): return a.id == b.id
        case (.createSpace(let a), .createSpace(let b)): return a.standardizedFileURL == b.standardizedFileURL
        default: return false
        }
    }
}

public enum DocumentOpening {
    /// Détermine où ouvrir un fichier markdown d'après les règles de SuperDown :
    /// 1. Dans un Space → la fenêtre de ce Space ;
    /// 2. Hors Space + fenêtre de Space au premier plan → nouvel onglet dans cette fenêtre ;
    /// 3. Hors Space + aucune fenêtre de Space ouverte + un Space existe → dernier Space utilisé + onglet ;
    /// 4. Aucun Space n'existe → fenêtre simple (NSDocument).
    public static func destination(
        for url: URL,
        spaceContaining: Space?,
        foregroundController: SpaceWindowController?,
        lastUsedSpace: Space?
    ) -> DocumentDestination {
        if let space = spaceContaining {
            return .space(space)
        }
        if let foreground = foregroundController {
            return .newTab(foreground)
        }
        if let last = lastUsedSpace {
            return .lastUsedSpace(last)
        }
        return .standalone
    }

    /// Règle appliquée avec l'état courant de l'app.
    public static func destination(
        for url: URL,
        store: SpaceStore = .shared,
        windows: SpaceWindows = .shared
    ) -> DocumentDestination {
        destination(
            for: url,
            spaceContaining: store.space(containing: url),
            foregroundController: windows.frontController,
            lastUsedSpace: store.lastUsedSpace()
        )
    }

    /// Détermine l'action à réaliser sur un dossier demandé (ex. clic droit Finder « Open in SuperDown ») :
    /// - Si le dossier fait déjà partie d'un Space existant (racine ou sous-dossier), ouvrir ce Space existant ;
    /// - Sinon, créer un nouveau Space pour ce dossier.
    public static func destinationForDirectory(
        _ url: URL,
        store: SpaceStore = .shared
    ) -> FolderDestination {
        if let existing = store.space(containing: url) {
            return .existingSpace(existing)
        }
        return .createSpace(url)
    }

    /// Un dossier demandé par une adresse `superdown://open?path=…` (n'importe quelle page web ou app peut l'appeler,
    /// l'extension du Finder aussi) : un Space qui le contient s'ouvre tel quel ; un Space neuf n'est créé (puis
    /// parcouru et rouvert aux lancements suivants) qu'après `confirm` (décision Q107, audit SEC-3). La racine, le
    /// dossier personnel entier et les dossiers système sont refusés sans question, avec `reject` (décision Q117).
    /// `nil` : refusé.
    @MainActor public static func spaceForLink(
        _ url: URL,
        store: SpaceStore = .shared,
        reject: @MainActor (URL) -> Void = ProtectedFolderAlert.show,
        confirm: (URL) -> Bool
    ) -> Space? {
        switch destinationForDirectory(url, store: store) {
        case .existingSpace(let space): return space
        case .createSpace(let root):
            if isProtectedSpaceRoot(root) { reject(root); return nil }
            return confirm(root) ? store.space(forRoot: root) : nil
        }
    }

    /// Dossiers qu'une adresse ne peut pas ouvrir en Space (Q117) : la racine, `/Users`, le dossier personnel entier,
    /// `/Volumes` lui-même (un disque monté dessous reste permis), `~/Library` et tout ce qui est dessous ou sous un
    /// dossier système, sauf les sous-dossiers de CloudStorage et Mobile Documents. Le chemin
    /// est d'abord résolu par `realpath` : `/etc`, `/var` et `/tmp` sont des liens vers `/private/…`, et
    /// `/Volumes/Macintosh HD` vers `/` (`resolvingSymlinksInPath` de Foundation, lui, retire le `/private`).
    static func isProtectedSpaceRoot(_ url: URL) -> Bool {
        let path = realPath(url)
        let exact = ["/", "/Users", "/Volumes", "/private", realPath(FileManager.default.homeDirectoryForCurrentUser)]
        if exact.contains(path) { return true }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let synchronises = ["CloudStorage", "Mobile Documents"].map {
            realPath(home.appendingPathComponent("Library").appendingPathComponent($0))
        }
        if synchronises.contains(path) { return true }
        if synchronises.contains(where: { isInside(path, $0) }) { return false }
        // Le dossier temporaire de l'utilisateur (sous /private/var/folders) n'est pas un dossier système.
        if isInside(path, realPath(FileManager.default.temporaryDirectory)) { return false }
        let library = realPath(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library"))
        if isInside(path, library) { return true }
        let system = ["/System", "/Library", "/Applications", "/usr", "/bin", "/sbin", "/opt", "/cores", "/dev",
                      "/private/etc", "/private/var"]
        return system.contains { isInside(path, $0) }
    }

    private static func isInside(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder + "/")
    }

    /// Le chemin réel (liens résolus, `..` retirés, sans `/` final). Un dossier absent garde son chemin standardisé,
    /// avec `/etc`, `/var` et `/tmp` ramenés sous `/private` à la main.
    private static func realPath(_ url: URL) -> String {
        let standard = url.standardizedFileURL.path
        if let resolved = realpath(standard, nil) {
            defer { free(resolved) }
            return String(cString: resolved)
        }
        let trimmed = standard.count > 1 && standard.hasSuffix("/") ? String(standard.dropLast()) : standard
        for link in ["/etc", "/var", "/tmp"] where isInside(trimmed, link) { return "/private" + trimmed }
        return trimmed
    }
}

/// Le refus d'ouvrir en Space un dossier protégé, demandé par une adresse `superdown://` (décision Q117).
public struct ProtectedFolderAlert {
    public let path: String

    public init(_ folder: URL) { path = folder.path }

    public var message: String { localized("SuperDown can’t open this folder as a Space") }
    public var information: String {
        path + "\n\n" + localized("A link asked SuperDown to open this folder. For your safety, SuperDown never opens the whole disk, your whole home folder or a system folder as a Space. Choose a folder inside it instead.")
    }

    func localized(_ key: String) -> String { NSLocalizedString(key, bundle: .module, comment: "") }

    /// Montre le refus (l'app passe au premier plan : la demande vient d'ailleurs).
    @MainActor public static func show(_ folder: URL) {
        let r = ProtectedFolderAlert(folder)
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = r.message
        a.informativeText = r.information
        a.addButton(withTitle: r.localized("OK"))
        NSApp.activate()
        a.runModal()
    }
}

/// La question posée avant de créer un Space depuis une adresse `superdown://` (décision Q107).
public struct NewSpaceFromLinkAlert {
    public let path: String

    public init(_ folder: URL) { path = folder.path }

    public var message: String { localized("Create a Space for this folder?") }
    public var information: String {
        path + "\n\n" + localized("A link asked SuperDown to open this folder. As a Space, SuperDown reads all its files and opens it again at each launch.")
    }

    func localized(_ key: String) -> String { NSLocalizedString(key, bundle: .module, comment: "") }

    /// Pose la question (l'app passe au premier plan : la demande vient d'ailleurs). `true` : créer le Space.
    @MainActor public static func ask(_ folder: URL) -> Bool {
        let q = NewSpaceFromLinkAlert(folder)
        let a = NSAlert()
        a.messageText = q.message
        a.informativeText = q.information
        let create = a.addButton(withTitle: q.localized("Create Space"))
        let cancel = a.addButton(withTitle: q.localized("Cancel"))
        // Retour annule : créer demande un vrai choix.
        create.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
        NSApp.activate()
        return a.runModal() == .alertFirstButtonReturn
    }
}

extension SpaceWindows {
    /// La fenêtre de Space au premier plan (clé, ou la plus haute dans l'ordre z), si une est ouverte.
    public var frontController: SpaceWindowController? {
        (NSApp.keyWindow?.windowController as? SpaceWindowController)
            ?? (NSApp.orderedWindows.lazy.compactMap { $0.windowController as? SpaceWindowController }.first)
            ?? controllers.first
    }
}
