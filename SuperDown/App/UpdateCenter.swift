import AppKit
import SuperDownCore
import UserNotifications

/// Les réglages des mises à jour (onglet Updates).
enum UpdatePreferences {
    private static var d: UserDefaults { .standard }
    /// Une seule vérification, au lancement.
    static let atLaunch = -1

    /// En heures : 1, 24 (d'office), 168 ; `atLaunch` ; 0 = jamais.
    static var interval: Int {
        get { d.object(forKey: "updateInterval") as? Int ?? 24 }
        set { d.set(newValue, forKey: "updateInterval") }
    }

    static var notify: Bool {
        get { d.object(forKey: "updateNotify") as? Bool ?? true }
        set { d.set(newValue, forKey: "updateNotify") }
    }

    static var lastCheck: Double {
        get { d.double(forKey: "lastUpdateCheck") }
        set { d.set(newValue, forKey: "lastUpdateCheck") }
    }
}

extension UpdateError: @retroactive LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .checksum: L("The downloaded file does not match the announced checksum.")
        case .signature(let detail): String(format: L("The new version is not signed by the same developer: %@"), detail)
        case .notNewer: L("The downloaded version is not newer than this one.")
        case .notFound: L("No SuperDown app in the downloaded file.")
        case .unsigned: L("This copy of SuperDown is not signed: it cannot update itself.")
        case .failed(let detail): detail
        case .notConfigured: L("This copy of SuperDown was built without an update address.")
        }
    }
}

/// Quand vérifier, et quoi montrer (modèle : une autre app) : à la fréquence des réglages (une fois par jour d'office), et
/// à la demande (SuperDown › Check for Updates…, « Check Now »). Une version trouvée en arrière-plan est signalée
/// par une notification (un clic propose l'installation) et dans le menu SuperDown (« Update to SuperDown x… »).
@Observable
final class UpdateCenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = UpdateCenter()

    /// La version annoncée, si elle est plus récente.
    private(set) var available: UpdateManifest?
    private(set) var busy = false
    private(set) var lastCheck = UpdatePreferences.lastCheck
    @ObservationIgnored private var started = false

    func start() {
        guard !started else { return }
        started = true
        UNUserNotificationCenter.current().delegate = self
        Task.detached(priority: .utility) { Updater.cleanUp() }
        // Compilée sans adresse (Local.xcconfig sans SUPERDOWN_UPDATE_URL) : aucune vérification automatique.
        guard Updater.isConfigured else { return }
        Task {
            try? await Task.sleep(for: .seconds(60))
            if UpdatePreferences.interval == UpdatePreferences.atLaunch { await check(interactive: false) }
            while !Task.isCancelled {
                let interval = UpdatePreferences.interval
                // Un quart d'heure de marge : « toutes les heures » ne doit pas glisser à deux heures.
                if interval > 0, Date().timeIntervalSince1970 - UpdatePreferences.lastCheck > Double(interval) * 3600 - 900 {
                    await check(interactive: false)
                }
                try? await Task.sleep(for: .seconds(900))
            }
        }
    }

    /// SuperDown › Check for Updates… : relire avant de proposer une version déjà trouvée.
    @objc static func checkFromMenu(_ sender: Any?) {
        if let available = shared.available { Task { await shared.offerRefreshed(available) } }
        else { Task { await shared.check(interactive: true) } }
    }

    /// Une version gardée depuis une vérification automatique ou une notification peut être périmée.
    private func offerRefreshed(_ saved: UpdateManifest) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        available = await Updater.manifestForOffer(saved)
        if let available {
            offer(available)
        } else {
            alert(L("SuperDown is up to date"), String(format: L("Version %@ is the latest."), Updater.currentVersion))
        }
    }

    /// Le titre de l'article du menu : « Update to SuperDown x… » quand une version a été trouvée.
    @objc static func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(checkFromMenu(_:)) {
            item.title = shared.available.map { String(format: L("Update to SuperDown %@…"), $0.version) }
                ?? L("Check for Updates…")
            return Updater.isConfigured
        }
        return true
    }

    /// `interactive` : demandé par l'utilisateur ; on dit aussi quand il n'y a rien, et les erreurs.
    func check(interactive: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            available = try await Updater.check()
            lastCheck = Date().timeIntervalSince1970
            UpdatePreferences.lastCheck = lastCheck
            if let available {
                if interactive { offer(available) } else { await notify(available) }
            } else if interactive {
                alert(L("SuperDown is up to date"), String(format: L("Version %@ is the latest."), Updater.currentVersion))
            }
        } catch {
            if interactive { alert(L("Could not check for updates"), error.localizedDescription) }
        }
    }

    /// « SuperDown 0.2.1 is available » : installer maintenant ou plus tard.
    func offer(_ manifest: UpdateManifest) {
        let alert = NSAlert()
        alert.messageText = String(format: L("SuperDown %@ is available"), manifest.version)
        alert.informativeText = String(format: L("You have version %@."), Updater.currentVersion) + "\n\n" + manifest.notes
        alert.addButton(withTitle: L("Install and Relaunch"))
        alert.addButton(withTitle: L("Later"))
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            busy = true
            defer { busy = false }
            do {
                let newApp = try await Updater.prepare(manifest)
                installAndRelaunch(newApp)
            } catch {
                self.alert(L("The update was not installed"), error.localizedDescription)
            }
        }
    }

    /// Remplace l'app qui tourne par la nouvelle, puis relance. Les pages ouvertes sont enregistrées en quittant.
    private func installAndRelaunch(_ newApp: URL) {
        do {
            _ = try FileManager.default.replaceItemAt(Bundle.main.bundleURL, withItemAt: newApp)
        } catch {
            alert(L("The update was not installed"), error.localizedDescription)
            return
        }
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? relaunch.run()
        NSApp.terminate(nil)
    }

    /// Notification d'une version trouvée en arrière-plan, une seule fois par version.
    private func notify(_ manifest: UpdateManifest) async {
        guard UpdatePreferences.notify, UserDefaults.standard.string(forKey: "updateNotified") != manifest.version else { return }
        UserDefaults.standard.set(manifest.version, forKey: "updateNotified")
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = String(format: L("SuperDown %@ is available"), manifest.version)
        content.body = L("Click to install it.")
        content.userInfo = ["update": manifest.version]
        let previous = await center.deliveredNotifications().map(\.request.identifier)
        // Un identifiant neuf à chaque fois : sinon macOS n'affiche pas de bannière (leçon d’une autre app).
        try? await center.add(UNNotificationRequest(identifier: "superdown:" + UUID().uuidString, content: content, trigger: nil))
        Task.detached {
            try? await Task.sleep(for: .seconds(8))
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: previous)
        }
    }

    /// Clic sur la notification : proposer l'installation.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.notification.request.content.userInfo["update"] != nil else { return }
        if let available = await self.available { await self.offerRefreshed(available) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    private func alert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate()
        alert.runModal()
    }
}
