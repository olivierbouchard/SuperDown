import Foundation
import Observation
import SuperDownCore

/// L'interrupteur « Show “Open in SuperDown” in Finder » des réglages.
///
/// Dans la 0.8.0, `FIFinderSyncController.isExtensionEnabled` (une question à un autre processus, sans limite de
/// temps) était lu par SwiftUI sur le fil principal à chaque mise en page : plus de 2 min de gel à l'ouverture des
/// réglages. Ici, tous les appels à macOS se font hors du fil principal ; ce que lit SwiftUI (`isOn`,
/// `isUnavailable`, `otherCopy`) n'est qu'une valeur gardée. Depuis Q34, l'état est celui de la copie élue de
/// l'extension (`pluginkit`), celle que le Finder utilise, même quand c'est une autre copie de SuperDown.
@Observable
public final class FinderExtensionSwitch {
    /// Les appels à macOS (remplacés dans les tests). Ils peuvent attendre longtemps : jamais sur le fil principal.
    public nonisolated struct Backend: Sendable {
        /// L'état de la copie élue de l'extension, celle que le Finder utilise (`pluginkit -m -v -i <id>`).
        public var state: @Sendable () -> FinderExtensionState
        public var setEnabled: @Sendable (Bool) -> Void
        /// Ouvre les réglages de macOS où l'on active l'extension (quand l'écriture n'a pas pris).
        public var showManagement: @Sendable () -> Void

        public init(state: @escaping @Sendable () -> FinderExtensionState, setEnabled: @escaping @Sendable (Bool) -> Void,
                    showManagement: @escaping @Sendable () -> Void) {
            self.state = state
            self.setEnabled = setEnabled
            self.showManagement = showManagement
        }
    }

    /// Dernier état connu ; `nil` tant que la première réponse n'est pas arrivée.
    public private(set) var known: Bool?
    /// Une lecture ou une écriture attend macOS.
    public private(set) var busy = false
    /// L'app d'une autre copie de SuperDown dont l'extension est celle que le Finder utilise ; `nil` sinon.
    public private(set) var otherCopy: String?

    @ObservationIgnored private let backend: Backend
    @ObservationIgnored private let queue = DispatchQueue(label: "SuperDown.FinderExtensionSwitch", qos: .userInitiated)

    public init(backend: Backend) {
        self.backend = backend
    }

    /// Ce que montre l'interrupteur : éteint tant que l'état n'est pas connu, le choix demandé pendant une
    /// écriture. Le changer lance l'écriture et rend la main tout de suite.
    public var isOn: Bool {
        get { known ?? false }
        set { request(newValue) }
    }

    /// Interrupteur désactivé : état pas encore connu, ou réponse de macOS attendue.
    public var isUnavailable: Bool { known == nil || busy }

    /// Relit l'état (à l'ouverture des réglages). Rien de nouveau tant qu'une lecture ou une écriture attend :
    /// si macOS ne répond jamais, un seul fil attend, pas un par ouverture.
    public func refresh() {
        guard !busy else { return }
        busy = true
        let backend = backend
        queue.async {
            let state = backend.state()
            DispatchQueue.main.async { MainActor.assumeIsolated { self.finish(state) } }
        }
    }

    private func request(_ enabled: Bool) {
        guard !busy, let known, known != enabled else { return }
        busy = true
        self.known = enabled
        let backend = backend
        queue.async {
            backend.setEnabled(enabled)
            let now = backend.state()
            if now.enabled != enabled { backend.showManagement() }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.finish(now) } }
        }
    }

    private func finish(_ state: FinderExtensionState) {
        known = state.enabled
        otherCopy = state.otherCopy
        busy = false
    }
}
