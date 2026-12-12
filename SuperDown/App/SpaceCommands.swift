import AppKit
import SuperDownCore
import SuperDownSpace

/// Les Spaces dans l'app : créer, ajouter un dossier, changer de Space, rouvrir au lancement, et ouvrir dans son
/// Space un fichier `.md` qui en fait partie.
enum SpaceCommands {
    static func setUp() {
        SpaceWindows.shared.theme = Preferences.theme
        SpaceWindows.shared.newPagePlacement = Preferences.newPagePlacement
        SpaceWindows.shared.updatesLinks = Preferences.updatesLinks
        SpaceWindows.shared.enabledViewers = Preferences.enabledViewers
        SpaceWindows.shared.savePolicy = Preferences.savePolicy
        // Un seul style de fenêtre de Space (les cartes) : les réglages de l'ancien choix Standard / Cards sont effacés.
        LegacySidebarKeys.erase(from: .standard)
        SpaceWindows.shared.spaceMenu = { controller in spaceMenu(current: controller) }
        setUpDocumentWindows()
        SpaceWindows.shared.closeCleanUntitledDocuments = {
            DocumentCloser.closeCleanDocuments(NSDocumentController.shared.documents.compactMap { $0 as? Document })
        }
    }

    /// Les fenêtres de documents hors Space et leurs onglets maison (Q202).
    private static func setUpDocumentWindows() {
        let fenetres = DocumentWindows.shared
        fenetres.theme = Preferences.theme
        // ⌘T et + : un document neuf, sans fichier (Untitled), comme ⌘N, mais dans un onglet de cette fenêtre.
        fenetres.nouveauDocument = {
            let dc = NSDocumentController.shared
            guard let type = dc.defaultType, let d = try? dc.makeUntitledDocument(ofType: type) as? Document else { return nil }
            dc.addDocument(d)
            return d
        }
        // Les onglets d'une fenêtre rouverte au lancement : le document du fichier, sans fenêtre à lui ; rien s'il est
        // déjà ouvert ailleurs.
        fenetres.ouvrirFichier = { url in
            let dc = NSDocumentController.shared
            guard dc.document(for: url) == nil, let type = try? dc.typeForContents(of: url),
                  let d = try? dc.makeDocument(withContentsOf: url, ofType: type) as? Document else { return nil }
            dc.addDocument(d)
            return d
        }
    }

    /// Rouvre les Spaces qui étaient ouverts, ou toujours le même (réglage). Rend `true` si au moins un l'a été.
    static func reopen() -> Bool {
        let spaces = SpaceStore.shared.spacesToOpen(always: Preferences.launchSpace)
        for s in spaces { SpaceWindows.shared.open(s) }
        return !spaces.isEmpty
    }

    /// Au lancement, si aucun Space ne se rouvre, ouvre le dernier Space utilisé (ou le plus récent disponible).
    @discardableResult
    static func openFallbackSpace() -> Bool {
        guard let space = SpaceStore.shared.lastUsedSpace() else { return false }
        SpaceWindows.shared.open(space)
        return true
    }

    /// Le menu du sélecteur en haut de la barre latérale. ⌃⌘1 à ⌃⌘9 suivent l'ordre des icônes de la rangée du bas.
    static func spaceMenu(current: SpaceWindowController?) -> NSMenu {
        let menu = NSMenu()
        let numbered = SpaceBarItem.shown(SpaceStore.shared.spaces, current: current?.space).map(\.id)
        for s in SpaceStore.shared.spaces {
            let i = numbered.firstIndex(of: s.id) ?? 9
            let item = NSMenuItem(title: s.name, action: #selector(SpaceMenuTarget.openSpace(_:)), keyEquivalent: i < 9 ? "\(i + 1)" : "")
            item.keyEquivalentModifierMask = [.command, .control]
            item.image = NSImage(systemSymbolName: s.iconName, accessibilityDescription: nil)
            item.target = SpaceMenuTarget.shared
            item.representedObject = s.id
            item.state = current?.space.id == s.id ? .on : .off
            menu.addItem(item)
        }
        if !SpaceStore.shared.spaces.isEmpty { menu.addItem(.separator()) }
        let new = NSMenuItem(title: L("New Space…"), action: #selector(SpaceMenuTarget.newSpace(_:)), keyEquivalent: "")
        new.target = SpaceMenuTarget.shared
        menu.addItem(new)
        if let current {
            for (title, action) in [("Add Folder to Space…", #selector(SpaceMenuTarget.addFolder(_:))),
                                    ("Rename Space…", #selector(SpaceMenuTarget.renameSpace(_:))),
                                    ("Change Icon…", #selector(SpaceMenuTarget.changeIcon(_:))),
                                    ("Remove Space from SuperDown…", #selector(SpaceMenuTarget.removeSpace(_:)))] {
                let item = NSMenuItem(title: L(title), action: action, keyEquivalent: "")
                item.target = SpaceMenuTarget.shared
                item.representedObject = current
                menu.addItem(item)
            }
        }
        return menu
    }
}

/// Les actions des menus de Spaces.
final class SpaceMenuTarget: NSObject {
    static let shared = SpaceMenuTarget()

    /// La fenêtre de Space au premier plan, s'il y en a une.
    private var currentController: SpaceWindowController? {
        (NSApp.keyWindow ?? NSApp.mainWindow)?.windowController as? SpaceWindowController
    }

    /// Un Space choisi au menu (ou ⌃⌘1-9) : il passe dans la fenêtre au premier plan, comme un clic sur son icône.
    @objc func openSpace(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let s = SpaceStore.shared.space(id: id) else { return }
        SpaceWindows.shared.switchSpace(of: currentController, to: s)
    }

    @objc func newSpace(_ sender: Any?) { newSpace(in: currentController) }

    /// Choisir un dossier : il devient un Space (ou rouvre le sien), montré dans `controller` s'il y en a une.
    func newSpace(in controller: SpaceWindowController?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("Create Space")
        panel.message = L("Choose the main folder of the new Space. Its pages are the .md files inside.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        SpaceWindows.shared.switchSpace(of: controller, to: SpaceStore.shared.space(forRoot: url))
    }

    @objc func changeIcon(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? SpaceWindowController else { return }
        c.sidebar.showIconPicker(for: c.space)
    }

    @objc func addFolder(_ sender: NSMenuItem) {
        guard let c = (sender.representedObject as? SpaceWindowController) ?? (NSApp.keyWindow?.windowController as? SpaceWindowController) else { return }
        addFolder(to: c.space)
    }

    /// Ajoute un dossier externe à `space` (menu du sélecteur, ou Réglages › Spaces).
    func addFolder(to space: Space) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = L("Add Folder")
        panel.message = L("This folder joins the Space as a separate section. Its files stay where they are.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard space.addExternal(url) else {
            let alert = NSAlert()
            alert.messageText = L("This folder is already part of the Space.")
            alert.informativeText = L("A folder can't be added twice, or inside a folder of the Space.")
            alert.runModal()
            return
        }
        SpaceStore.shared.save()
        SpaceWindows.shared.spaceChanged(space)
    }

    @objc func renameSpace(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? SpaceWindowController else { return }
        let alert = NSAlert()
        alert.messageText = L("Rename Space")
        let field = NSTextField(string: c.space.name)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: L("Rename"))
        alert.addButton(withTitle: L("Cancel"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        try? c.space.rename(field.stringValue)
        SpaceStore.shared.save()
        for w in SpaceWindows.shared.controllers where w.space.id == c.space.id { w.sidebar.spaceChanged() }
    }

    @objc func removeSpace(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? SpaceWindowController else { return }
        remove(c.space)
    }

    /// Retire `space` de SuperDown après confirmation (ses fichiers restent).
    func remove(_ space: Space) {
        let alert = NSAlert()
        alert.messageText = String(format: L("Remove “%@” from SuperDown?"), space.name)
        alert.informativeText = L("The Space disappears from this Mac. Its folders and pages stay on disk.")
        alert.addButton(withTitle: L("Remove"))
        alert.addButton(withTitle: L("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        for w in SpaceWindows.shared.controllers where w.space.id == space.id { w.close() }
        SpaceStore.shared.remove(space)
    }
}

/// Un `.md` ouvert depuis le Finder (ou Open…) qui fait partie d'un Space s'ouvre dans la fenêtre de ce Space ;
/// les autres gardent leur fenêtre simple.
final class SuperDownDocumentController: NSDocumentController {
    /// Un fichier hors Space s'enregistre tout seul ou par ⌘S selon Editor › Saving (Q93, Q96) : le code, le texte
    /// brut et les fichiers d'un volume réseau ouvrent un `ManualDocument` (d'office).
    private func documentClass(for url: URL) -> Document.Type {
        let policy = Preferences.savePolicy
        let auto = policy.autosaves(kind: DocumentKind.forOpening(url: url), onNetworkVolume: SavePolicy.isOnNetworkVolume(url))
        return auto ? Document.self : ManualDocument.self
    }

    override func makeDocument(withContentsOf url: URL, ofType typeName: String) throws -> NSDocument {
        try documentClass(for: url).init(contentsOf: url, ofType: typeName)
    }

    override func makeDocument(for urlOrNil: URL?, withContentsOf contentsURL: URL, ofType typeName: String) throws -> NSDocument {
        try documentClass(for: urlOrNil ?? contentsURL).init(for: urlOrNil, withContentsOf: contentsURL, ofType: typeName)
    }

    override func reopenDocument(for urlOrNil: URL?, withContentsOf contentsURL: URL, display displayDocument: Bool,
                               completionHandler: @escaping (NSDocument?, Bool, (any Error)?) -> Void) {
        if urlOrNil == nil {
            let data = (try? Data(contentsOf: contentsURL)) ?? Data()
            let bom = data.starts(with: [0xEF, 0xBB, 0xBF])
            let text = String(data: bom ? data.dropFirst(3) : data, encoding: .utf8) ?? ""
            if !DraftRestore.shouldReopen(text: text) {
                try? FileManager.default.removeItem(at: contentsURL)
                completionHandler(nil, false, nil)
                return
            }
        }
        super.reopenDocument(for: urlOrNil, withContentsOf: contentsURL, display: displayDocument, completionHandler: completionHandler)
    }

    override func openDocument(withContentsOf url: URL, display displayDocument: Bool,
                               completionHandler: @escaping (NSDocument?, Bool, (any Error)?) -> Void) {
        let destination = DocumentOpening.destination(for: url)
        switch destination {
        case .space(let space):
            // Dans son onglet s'il est ouvert, sinon dans un nouvel onglet de la fenêtre du Space (Q190).
            SpaceWindows.shared.openInTab(space, page: url)
            completionHandler(nil, false, nil)
        case .newTab(let controller):
            SpaceWindows.shared.open(controller.space, page: url, newTabFrom: controller)
            completionHandler(nil, false, nil)
        case .lastUsedSpace(let space):
            let base = SpaceWindows.shared.open(space)
            SpaceWindows.shared.open(space, page: url, newTabFrom: base)
            completionHandler(nil, false, nil)
        case .standalone:
            super.openDocument(withContentsOf: url, display: displayDocument, completionHandler: completionHandler)
        }
    }
}
