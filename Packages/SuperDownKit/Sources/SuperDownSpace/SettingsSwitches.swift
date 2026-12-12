import Foundation
import Observation

// Suite du gel de la 0.8.0 (Q27) : comme `FinderExtensionSwitch`, ces réglages posent leur question à un autre
// processus (`SMAppService` à `smd`, `NSWorkspace.urlForApplication` à LaunchServices), qui peut tarder. Les appels
// se font hors du fil principal, un à la fois ; SwiftUI ne lit que la dernière valeur connue.

/// L'interrupteur « Open SuperDown when you log in » (`SMAppService.mainApp`).
@Observable
public final class LoginItemSwitch {
    /// Les états de `SMAppService.Status`, sans dépendre de ServiceManagement ici.
    public enum Status: Sendable { case enabled, requiresApproval, notRegistered, notFound }

    /// Les appels à macOS (remplacés dans les tests), jamais sur le fil principal.
    public nonisolated struct Backend: Sendable {
        public var status: @Sendable () -> Status
        /// Inscrit (`true`) ou retire l'app ; rend le message d'erreur, `nil` si tout s'est bien passé.
        public var setEnabled: @Sendable (Bool) -> String?

        public init(status: @escaping @Sendable () -> Status, setEnabled: @escaping @Sendable (Bool) -> String?) {
            self.status = status
            self.setEnabled = setEnabled
        }
    }

    /// Dernier état connu ; `nil` tant que la première réponse n'est pas arrivée.
    public private(set) var status: Status?
    /// Le message de la dernière écriture refusée.
    public private(set) var error: String?
    /// Une lecture ou une écriture attend macOS.
    public private(set) var busy = false
    /// Le choix demandé, montré pendant l'écriture.
    private var requested: Bool?

    @ObservationIgnored private let backend: Backend
    @ObservationIgnored private let queue = DispatchQueue(label: "SuperDown.LoginItemSwitch", qos: .userInitiated)

    public init(backend: Backend) {
        self.backend = backend
    }

    /// Éteint tant que l'état n'est pas connu (ou attend l'accord du propriétaire), le choix demandé pendant une
    /// écriture. Le changer lance l'écriture et rend la main tout de suite.
    public var isOn: Bool {
        get { requested ?? (status == .enabled) }
        set { request(newValue) }
    }

    /// Interrupteur désactivé : état pas encore connu, ou réponse de macOS attendue.
    public var isUnavailable: Bool { status == nil || busy }

    /// macOS attend l'accord du propriétaire (System Settings › General › Login Items).
    public var requiresApproval: Bool { status == .requiresApproval }

    /// Relit l'état (à l'ouverture des réglages) ; rien de nouveau tant qu'une opération attend.
    public func refresh() {
        guard !busy else { return }
        busy = true
        let backend = backend
        queue.async {
            let status = backend.status()
            DispatchQueue.main.async { MainActor.assumeIsolated { self.finish(status, error: self.error) } }
        }
    }

    private func request(_ enabled: Bool) {
        guard !busy, status != nil, enabled != isOn else { return }
        busy = true
        requested = enabled
        let backend = backend
        queue.async {
            let error = backend.setEnabled(enabled)
            let status = backend.status()
            DispatchQueue.main.async { MainActor.assumeIsolated { self.finish(status, error: error) } }
        }
    }

    private func finish(_ status: Status, error: String?) {
        self.status = status
        self.error = error
        requested = nil
        busy = false
    }
}

/// « SuperDown is the default app for .md files » ou le bouton « Make SuperDown the Default for .md Files ».
@Observable
public final class DefaultAppStatus {
    /// L'appel à macOS (remplacé dans les tests), jamais sur le fil principal.
    public nonisolated struct Backend: Sendable {
        public var isDefault: @Sendable () -> Bool
        public init(isDefault: @escaping @Sendable () -> Bool) { self.isDefault = isDefault }
    }

    /// Dernier état connu ; `nil` tant que la première réponse n'est pas arrivée.
    public private(set) var isDefault: Bool?

    @ObservationIgnored private let backend: Backend
    @ObservationIgnored private let queue = DispatchQueue(label: "SuperDown.DefaultAppStatus", qos: .userInitiated)
    @ObservationIgnored private var busy = false
    /// Une relecture demandée pendant une lecture : faite juste après, une seule fois.
    @ObservationIgnored private var again = false

    public init(backend: Backend) {
        self.backend = backend
    }

    /// Relit l'état. Pendant une lecture, la demande est retenue et faite à la fin (une seule fois), pour qu'un
    /// changement fait entre-temps (Make SuperDown the Default…) ne soit pas perdu.
    public func refresh() {
        guard !busy else { again = true; return }
        busy = true
        let backend = backend
        queue.async {
            let value = backend.isDefault()
            DispatchQueue.main.async { MainActor.assumeIsolated { self.finish(value) } }
        }
    }

    private func finish(_ value: Bool) {
        isDefault = value
        busy = false
        if again {
            again = false
            refresh()
        }
    }
}
