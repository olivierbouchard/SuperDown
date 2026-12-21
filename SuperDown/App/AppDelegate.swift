import AppKit
import SuperDownCore
import SuperDownEditor
import SuperDownSpace

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private static let shared = AppDelegate()

    static func main() {
        // Avant tout dessin : AppKit lit ce réglage une seule fois. Carte graphique au-delà de 60 Hz, processeur
        // sinon (moins de RAM) ; `defaults write … NSViewCanUseGPUAcceleration` l'emporte.
        let hz = LayerDrawing.fastestDisplayHz()
        LayerDrawing.registerDefaults(fastestDisplayHz: hz)
        NSLog("SuperDown : calques dessinés par %@ (écran le plus rapide : %d Hz%@)",
              UserDefaults.standard.bool(forKey: "NSViewCanUseGPUAcceleration") ? "la carte graphique" : "le processeur", hz,
              UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["NSViewCanUseGPUAcceleration"] != nil ? ", réglage posé par defaults" : "")
        let app = NSApplication.shared
        app.delegate = shared
        app.run()
    }

    private var reopenedSpaces = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Notre contrôleur de documents doit être créé le premier : il ouvre dans leur Space les fichiers qui en font partie.
        _ = SuperDownDocumentController()
        // Avant la première fenêtre, pour qu'elle s'ouvre déjà dans la bonne apparence.
        AppAppearance.apply()
        NSApp.mainMenu = MainMenu.build()
        // La mise en page (Page Setup) du dernier lancement (Q142).
        PageSetupMemory.restore()
        SpaceCommands.setUp()
        // Ici et pas au lancement terminé : macOS décide d'ouvrir un document vide avant celui-ci.
        reopenedSpaces = SpaceCommands.reopen()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if AppIconStyle.current != .automatic { AppIconStyle.apply() }
        if !WelcomeModel.isDone { WelcomeWindow.show(nil) }
        UpdateCenter.shared.start()
        SuccessorBridge.applicationDidFinishLaunching()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Version pont (Q225) : les préférences du moment passent à l'identifiant suivant.
        SuccessorBridge.handOver()
        // Mise à jour ou changement de langue : rouvrir l'app, maintenant qu'il est sûr qu'elle quitte.
        Relauncher.shared.reopenIfRequested()
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        // Au premier lancement, l'assistant tout seul : pas de document vide derrière.
        guard !reopenedSpaces && SpaceWindows.shared.controllers.isEmpty && WelcomeModel.isDone else {
            return false
        }
        // Au lancement, si aucun Space ne se rouvre, ouvrir le dernier Space utilisé au lieu d'une page « Untitled ».
        if SpaceCommands.openFallbackSpace() {
            return false
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Le texte de chaque page doit être en sûreté avant de quitter (ENR-1, Q94) : sinon une alerte, et l'app
        // attend la réponse.
        // La personne reste : une relance demandée est oubliée (le ⌘Q suivant ne rouvrira pas l'app).
        let reply = SpaceWindows.shared.shouldTerminate { ok in
            if !ok { Relauncher.shared.cancel() }
            sender.reply(toApplicationShouldTerminate: ok)
        }
        if reply == .terminateCancel { Relauncher.shared.cancel() }
        return reply
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.scheme == "superdown" {
                openCustomURL(url)
            } else if url.isFileURL {
                NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
            }
        }
    }

    private func openCustomURL(_ url: URL) {
        guard let paths = FinderSyncLogic.parseOpenURL(url) else { return }
        for path in paths {
            let fileURL = URL(fileURLWithPath: path)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir), isDir.boolValue {
                // Un Space neuf seulement après confirmation (Q107, SEC-3).
                if let space = DocumentOpening.spaceForLink(fileURL, confirm: NewSpaceFromLinkAlert.ask) {
                    SpaceWindows.shared.open(space)
                }
            } else {
                NSDocumentController.shared.openDocument(withContentsOf: fileURL, display: true) { _, _, _ in }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// View › Full Width : le réglage Editor › Width, pour toutes les pages.
    @objc func toggleFullWidth(_ sender: Any?) {
        SettingsModel.shared.fullWidth.toggle()
    }

    /// View › Show Word Count (Q152) : le nombre de mots en bas de chaque page, retenu d'un lancement à l'autre.
    @objc func toggleWordCount(_ sender: Any?) {
        WordCountSettings.shared.isShown.toggle()
    }

    /// View › Show Outline (Q152, 6/11) : le plan du document au bord droit de chaque page, retenu d'un lancement à
    /// l'autre.
    @objc func toggleOutline(_ sender: Any?) {
        OutlineSettings.shared.isShown.toggle()
    }

    /// View › Show Formatting Bar (Q152, 4/11) : la barre au-dessus d'une sélection, retenu d'un lancement à l'autre.
    @objc func toggleFormattingBar(_ sender: Any?) {
        FormattingBarSettings.shared.isShown.toggle()
    }

    /// ⌘N hors d'une fenêtre de Space : un document simple.
    @objc func newPage(_ sender: Any?) {
        NSDocumentController.shared.newDocument(sender)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(SpaceWindowController.showPageHistory(_:)) {
            PageHistoryVisibility.updateVisibility(of: menuItem, isSpace: false)
            return false
        }
        if menuItem.action == #selector(toggleFullWidth(_:)) { menuItem.state = Preferences.fullWidth ? .on : .off }
        if menuItem.action == #selector(toggleWordCount(_:)) { menuItem.state = WordCountSettings.shared.isShown ? .on : .off }
        if menuItem.action == #selector(toggleOutline(_:)) { menuItem.state = OutlineSettings.shared.isShown ? .on : .off }
        if menuItem.action == #selector(toggleFormattingBar(_:)) { menuItem.state = FormattingBarSettings.shared.isShown ? .on : .off }
        return true
    }
}
