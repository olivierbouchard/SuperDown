import Cocoa
import FinderSync
import SuperDownCore

private func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }

final class FinderSync: FIFinderSync {

    override init() {
        super.init()
        // Surveiller tout le système de fichiers pour que le menu apparaisse dans tout dossier du Finder.
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    // MARK: - Menu contextuel

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        let controller = FIFinderSyncController.default()
        var targetURLs: [URL] = []

        switch menuKind {
        case .contextualMenuForItems, .contextualMenuForSidebar:
            guard let selected = controller.selectedItemURLs(), !selected.isEmpty else {
                return nil
            }
            targetURLs = selected
        case .contextualMenuForContainer:
            guard let targeted = controller.targetedURL() else { return nil }
            targetURLs = [targeted]
        default:
            return nil
        }

        // Vérifier que la sélection ne contient QUE des éléments éligibles
        let items = targetURLs.map { url -> FinderSyncItem in
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            return FinderSyncItem(url: url, isDirectory: exists && isDir.boolValue)
        }

        guard FinderSyncLogic.isEligibleSelection(items) else {
            return nil
        }

        let menu = NSMenu(title: "")
        let item = NSMenuItem(
            title: L("Open in SuperDown"),
            action: #selector(openInSuperDown(_:)),
            keyEquivalent: ""
        )
        item.target = self

        if let image = Bundle.main.image(forResource: "MenuIcon")
            ?? Bundle.main.url(forResource: "MenuIcon", withExtension: "png").flatMap({ NSImage(contentsOf: $0) }) {
            image.size = NSSize(width: 16, height: 16)
            image.isTemplate = false
            item.image = image
        }

        menu.addItem(item)
        return menu
    }

    @objc private func openInSuperDown(_ sender: Any?) {
        let controller = FIFinderSyncController.default()
        let urls = (controller.selectedItemURLs()?.isEmpty == false ? controller.selectedItemURLs() : nil)
            ?? controller.targetedURL().map { [$0] }
            ?? []
        let items = urls.map { url -> FinderSyncItem in
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            return FinderSyncItem(url: url, isDirectory: isDir.boolValue)
        }
        guard FinderSyncLogic.isEligibleSelection(items) else { return }

        let paths = urls.map(\.path)
        guard let openURL = FinderSyncLogic.makeOpenURL(paths: paths) else { return }

        NSWorkspace.shared.open(openURL)
    }
}
