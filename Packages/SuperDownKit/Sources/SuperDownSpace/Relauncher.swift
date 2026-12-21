import AppKit
import SuperDownCore

/// Quitter SuperDown puis le rouvrir : après une mise à jour, et après un changement de langue. Une seule règle pour
/// les deux : **le travail de la personne passe avant la relance**.
///
/// 1. Les feuilles sans conséquence (recherche, historique d'une page, choix d'un fichier) sont fermées : une feuille
///    ouverte empêche macOS de quitter l'app.
/// 2. Une autre feuille ou une fenêtre modale attend une réponse (enregistrer ? page effacée ?) : on n'y répond jamais
///    à la place de la personne. La relance reprend quand elle a répondu.
/// 3. L'app quitte comme par ⌘Q : les textes sont mis en sûreté, et macOS pose ses questions d'enregistrement.
/// 4. Le script qui rouvre l'app n'est lancé qu'au tout dernier moment (`reopenIfRequested`, quand l'app quitte pour de
///    bon). Si la personne annule, il n'a donc jamais existé, et la demande est oubliée : le ⌘Q suivant quitte, sans rouvrir.
/// 5. La sortie forcée ne sert que si macOS a refusé de quitter sans rien demander : cinq secondes plus tard, plus rien
///    n'attend de réponse et aucun texte n'attend d'être enregistré.
public final class Relauncher {
    public static let shared = Relauncher()

    /// Une relance est demandée et n'a pas été abandonnée.
    public private(set) var isRequested = false
    /// Numéro de la demande en cours : ce qui était prévu pour une demande abandonnée ou remplacée est ignoré.
    private var request = 0

    /// Le délai avant la sortie forcée, et entre deux essais tant qu'une question est ouverte.
    static let forceDelay: TimeInterval = 5
    static let questionDelay: TimeInterval = 0.5

    // Remplacés dans les tests, où rien ne quitte ni ne s'ouvre.
    var closeSheets: () -> Void = { Relauncher.closeHarmlessSheets() }
    var awaitsAnswer: () -> Bool = { Relauncher.questionIsOpen() }
    var hasUnsavedWork: () -> Bool = { Relauncher.unsavedWork() }
    var terminate: () -> Void = { NSApp.terminate(nil) }
    var forceQuit: () -> Void = { Relauncher.quitWithoutAsking() }
    var launch: ([String]) -> Void = { Relauncher.runShell($0) }
    var after: (TimeInterval, @escaping @MainActor () -> Void) -> Void = { Relauncher.runLater($0, $1) }

    init() {}

    /// Demande la relance. Rien ne se passe avant que l'appelant ait fini : quitter depuis un `Task` bloquerait la file
    /// principale pendant les questions d'enregistrement.
    public func relaunch() {
        isRequested = true
        request += 1
        let n = request
        after(0) { [weak self] in self?.proceed(n) }
    }

    /// La personne a choisi de ne pas quitter : la relance est oubliée.
    public func cancel() { isRequested = false }

    /// L'app quitte pour de bon (`applicationWillTerminate`) : rouvrir dès que ce processus sera mort, si c'était demandé.
    public func reopenIfRequested() {
        guard isRequested else { return }
        isRequested = false
        launch(Updater.relaunchArguments(app: Bundle.main.bundlePath, pid: ProcessInfo.processInfo.processIdentifier))
    }

    private func isCurrent(_ n: Int) -> Bool { isRequested && n == request }

    private func proceed(_ n: Int) {
        guard isCurrent(n) else { return }
        closeSheets()
        guard !awaitsAnswer() else {
            after(Self.questionDelay) { [weak self] in self?.proceed(n) }
            return
        }
        terminate()
        // `terminate` ne revient que si l'app n'a pas quitté. Du travail pas enregistré : la personne a annulé.
        guard isCurrent(n) else { return }
        guard !awaitsAnswer(), !hasUnsavedWork() else { return cancel() }
        after(Self.forceDelay) { [weak self] in
            guard let self, self.isCurrent(n) else { return }
            guard !self.awaitsAnswer(), !self.hasUnsavedWork() else { return self.cancel() }
            self.forceQuit()
        }
    }

    // MARK: Dans l'app

    /// Ferme les feuilles qui ne demandent rien d'important. Les alertes et les panneaux d'enregistrement restent.
    static func closeHarmlessSheets() {
        for window in NSApp.windows { closeHarmlessSheets(of: window) }
    }

    static func closeHarmlessSheets(of window: NSWindow) {
        (window.windowController as? SpaceWindowController)?.closeLookupSheets()
        // Un choix de fichier vaut Cancel. NSOpenPanel seulement : un NSSavePanel enregistre un document.
        if let panel = window.attachedSheet as? NSOpenPanel { panel.cancel(nil) }
    }

    static func questionIsOpen() -> Bool {
        NSApp.modalWindow != nil || NSApp.windows.contains { $0.attachedSheet != nil }
    }

    /// Un document ou une page dont le texte n'est pas encore sur le disque (écriture en cours comprise : le document
    /// reste « modifié » jusqu'à la fin).
    static func unsavedWork(documents: [NSDocument] = NSDocumentController.shared.documents,
                            spaces: [SpaceWindowController] = SpaceWindows.shared.controllers) -> Bool {
        documents.contains { $0.isDocumentEdited || $0.hasUnautosavedChanges }
            || spaces.contains { $0.session.map { !$0.isSafe } ?? false }
    }

    /// Sortie forcée : les mêmes derniers gestes qu'en quittant (`applicationWillTerminate`, qui lance la réouverture).
    private static func quitWithoutAsking() {
        NSLog("SuperDown : macOS a refusé de quitter sans rien demander, sortie forcée pour la relance")
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: NSApp)
        exit(0)
    }

    private static func runShell(_ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = arguments
        do { try process.run() } catch { NSLog("SuperDown : relance impossible, %@", error.localizedDescription) }
    }

    /// Une minuterie, pas `DispatchQueue.main` : macOS peut poser ses questions dans une boucle imbriquée, où la file
    /// principale occupée par notre bloc n'avancerait plus.
    private static func runLater(_ delay: TimeInterval, _ block: @escaping @MainActor () -> Void) {
        let timer = Timer(timeInterval: delay, repeats: false) { _ in MainActor.assumeIsolated { block() } }
        RunLoop.main.add(timer, forMode: .default)
    }
}

extension SpaceWindowController {
    /// Ferme la recherche ⇧⌘F et l'historique de la page : rien n'y est en cours d'écriture.
    func closeLookupSheets() {
        if let finder = quickFindController, window?.attachedSheet === finder.panel { finder.close() }
        closePageHistory()
    }
}
