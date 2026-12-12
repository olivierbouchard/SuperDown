import AppKit
import ServiceManagement
import SuperDownCore

/// Le passage à un nouvel identifiant d'app (Q225), côté app. Dans une version pont (`Successor.bundleID`), les
/// préférences sont recopiées dans le domaine de l'identifiant suivant au lancement et en quittant, donc aussi juste
/// avant « Install and Relaunch ». Dans toute version, ce que l'ancienne app a laissé est refait une fois au lancement :
/// app par défaut des fichiers Markdown, ouverture à la connexion (macOS les rattache à l'identifiant).
@MainActor enum SuccessorBridge {
    /// L'état que macOS rattache à l'identifiant, lu au lancement hors du fil principal (LaunchServices peut attendre).
    private static var carried: [String: Any] = [:]

    static func applicationDidFinishLaunching() {
        restoreCarriedOver()
        guard Successor.bundleID != nil else { return }
        handOver()
        Task.detached(priority: .utility) {
            let isDefault = DefaultApp.isDefault(
                defaultAppURL: NSWorkspace.shared.urlForApplication(toOpen: DefaultApp.markdownContentType),
                bundleURL: Bundle.main.bundleURL, bundleIdentifier: Bundle.main.bundleIdentifier)
            let isLoginItem = SMAppService.mainApp.status == .enabled
            await MainActor.run {
                carried = [Successor.wasDefaultMarkdownAppKey: isDefault, Successor.wasLoginItemKey: isLoginItem]
                handOver()
            }
        }
    }

    /// Recopie les préférences vers l'identifiant suivant (version pont seulement).
    static func handOver() {
        guard let successor = Successor.bundleID, let current = Bundle.main.bundleIdentifier else { return }
        CFPreferencesAppSynchronize(current as CFString)
        Successor.copyPreferences(from: current, to: successor, adding: carried)
    }

    /// Refait une fois ce que l'ancienne app a laissé.
    private static func restoreCarriedOver() {
        guard let done = Successor.takeCarriedOver(from: .standard) else { return }
        if done.wasLoginItem { try? SMAppService.mainApp.register() }
        if done.wasDefaultMarkdownApp {
            for type in DefaultApp.markdownContentTypes {
                NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) { _ in }
            }
        }
    }
}
