import AppKit
import Observation
import SwiftUI
import UserNotifications

/// L'autorisation des notifications de macOS, montrée dans Settings › Updates sous « Notify me when a new version is
/// available » (décision du propriétaire, 2026-12-20 : pas d'onglet à part, SuperDown n'annonce que ses mises à jour).
/// Comme `DefaultAppStatus`, macOS est interrogé hors du fil principal et SwiftUI lit la dernière réponse.
@Observable
public final class NotificationPermission {
    public nonisolated enum Status: Sendable {
        /// Jamais demandée : macOS posera sa question une seule fois.
        case notAsked
        /// Refusée : seul System Settings peut changer d'avis.
        case denied
        case allowed
        /// Autorisées, mais macOS n'affiche rien à l'écran (style d'alerte « None »).
        case silent
    }

    nonisolated static let testBody = "Notifications work. You will see one like this when a new version is available."

    nonisolated enum Action: Sendable { case request, openSettings, sendTest }

    /// Les appels à macOS (remplacés dans les tests), jamais sur le fil principal. `request` et `sendTest` rendent le
    /// message d'erreur, `nil` si tout s'est bien passé.
    public nonisolated struct Backend: Sendable {
        public var status: @Sendable () async -> Status
        public var request: @Sendable () async -> String?
        public var sendTest: @Sendable () async -> String?

        public init(status: @escaping @Sendable () async -> Status, request: @escaping @Sendable () async -> String?,
                    sendTest: @escaping @Sendable () async -> String?) {
            self.status = status
            self.request = request
            self.sendTest = sendTest
        }
    }

    /// Dernier état connu ; `nil` tant que la première réponse n'est pas arrivée.
    public private(set) var status: Status?
    /// macOS a posé sa question et attend la personne, sans limite de temps.
    public private(set) var isAsking = false
    /// La dernière demande ou le dernier envoi refusé par macOS.
    public private(set) var error: String?

    @ObservationIgnored private let backend: Backend
    @ObservationIgnored private var reading = false
    /// Une relecture demandée pendant une lecture : faite juste après, une seule fois.
    @ObservationIgnored private var again = false

    public init(backend: Backend) {
        self.backend = backend
    }

    public func refresh() {
        guard !reading else { again = true; return }
        reading = true
        let backend = backend
        Task.detached(priority: .userInitiated) {
            let status = await backend.status()
            await self.finishReading(status)
        }
    }

    private func finishReading(_ status: Status) {
        self.status = status
        reading = false
        if again {
            again = false
            refresh()
        }
    }

    func request() {
        guard !isAsking else { return }
        isAsking = true
        let backend = backend
        Task.detached(priority: .userInitiated) {
            let error = await backend.request()
            await self.finishRequest(error)
        }
    }

    private func finishRequest(_ error: String?) {
        isAsking = false
        self.error = error
        refresh()
    }

    /// Une vraie notification, tout de suite.
    func sendTest() {
        let backend = backend
        Task.detached(priority: .userInitiated) {
            let error = await backend.sendTest()
            await self.finishTest(error)
        }
    }

    private func finishTest(_ error: String?) {
        self.error = error
        refresh()
    }

    /// System Settings › Notifications › l'app.
    nonisolated static func settingsURL(bundleID: String) -> URL? {
        URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleID)")
    }

    func perform(_ action: Action) {
        switch action {
        case .request: request()
        case .sendTest: sendTest()
        case .openSettings:
            guard let id = Bundle.main.bundleIdentifier, let url = Self.settingsURL(bundleID: id) else { return }
            NSWorkspace.shared.open(url)
        }
    }
}

extension NotificationPermission.Status {
    var message: String {
        switch self {
        case .notAsked: "Notifications are not allowed yet."
        case .denied: "Notifications are turned off for SuperDown in System Settings."
        case .allowed: "Notifications are allowed."
        case .silent: "Notifications are allowed, but macOS does not show them on screen."
        }
    }

    var symbol: String {
        switch self {
        case .notAsked: "bell.badge"
        case .denied: "bell.slash"
        case .allowed: "checkmark.circle.fill"
        case .silent: "bell.badge.slash"
        }
    }

    var actions: [NotificationPermission.Action] {
        switch self {
        case .notAsked: [.request]
        case .denied: [.openSettings]
        case .allowed: [.sendTest]
        case .silent: [.sendTest, .openSettings]
        }
    }
}

extension NotificationPermission.Action {
    var title: String {
        switch self {
        case .request: "Allow Notifications…"
        case .openSettings: "Open System Settings"
        case .sendTest: "Send Test Notification"
        }
    }
}

/// La ligne de l'onglet Updates : l'état donné par macOS et ce qu'on peut y faire. Relue à l'ouverture, au retour dans
/// l'app (de System Settings, par exemple) et quand une de ses fenêtres redevient active.
public struct NotificationPermissionRow: View {
    let permission: NotificationPermission
    /// Remplacé dans les tests, pour dessiner la ligne en français.
    var text: @MainActor (String) -> String = L

    static let askingHint = "Answer the question macOS is asking at the top right of the screen."

    public init(permission: NotificationPermission) {
        self.permission = permission
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let status = permission.status {
                HStack {
                    Label {
                        Text(text(status.message))
                    } icon: {
                        Image(systemName: status.symbol).foregroundStyle(color(status))
                    }
                    Spacer()
                    if status.actions.count == 1 { buttons(status) }
                }
                if status.actions.count > 1 {
                    HStack {
                        Spacer()
                        buttons(status)
                    }
                }
                if permission.isAsking {
                    Text(text(Self.askingHint))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                ProgressView().controlSize(.small)
            }
            // Refusée : la ligne le dit déjà.
            if let error = permission.error, permission.status != .denied {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .onAppear { permission.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permission.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            permission.refresh()
        }
    }

    private func buttons(_ status: NotificationPermission.Status) -> some View {
        ForEach(status.actions, id: \.self) { action in
            Button(text(action.title)) { permission.perform(action) }
                .disabled(action == .request && permission.isAsking)
        }
    }

    private func color(_ status: NotificationPermission.Status) -> Color {
        switch status {
        case .allowed: .green
        case .denied, .silent: .orange
        case .notAsked: .secondary
        }
    }
}

extension NotificationPermission.Backend {
    /// Le vrai macOS. Un essai ne remplace que les essais d'avant, jamais l'annonce d'une version.
    public static let system = NotificationPermission.Backend(
        status: {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            return switch settings.authorizationStatus {
            case .notDetermined: .notAsked
            case .denied: .denied
            default: settings.alertStyle == .none ? .silent : .allowed
            }
        },
        request: {
            do {
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                return nil
            } catch {
                return error.localizedDescription
            }
        },
        sendTest: {
            let content = UNMutableNotificationContent()
            content.title = "SuperDown"
            content.body = NSLocalizedString(NotificationPermission.testBody, bundle: .module, comment: "")
            content.userInfo = ["test": true]
            do {
                try await NotificationSender.send(content, replacing: { $0["test"] != nil })
                return nil
            } catch {
                return error.localizedDescription
            }
        }
    )
}

/// L'envoi commun à l'essai et à l'annonce d'une version.
public nonisolated enum NotificationSender {
    /// Identifiant neuf à chaque envoi et anciennes notifications retirées 8 s après : sinon macOS n'affiche pas de
    /// bannière. `replacing` choisit, d'après leur `userInfo`, celles que la nouvelle remplace.
    public static func send(_ content: UNNotificationContent, replacing: @Sendable ([AnyHashable: Any]) -> Bool) async throws {
        let center = UNUserNotificationCenter.current()
        let previous = await center.deliveredNotifications()
            .filter { replacing($0.request.content.userInfo) }.map(\.request.identifier)
        try await center.add(UNNotificationRequest(identifier: "superdown:" + UUID().uuidString, content: content, trigger: nil))
        Task.detached {
            try? await Task.sleep(for: .seconds(8))
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: previous)
        }
    }
}
