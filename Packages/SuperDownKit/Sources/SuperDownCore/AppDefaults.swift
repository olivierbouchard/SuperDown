import Foundation

/// Les préférences de l'app. Dans l'app (ou son extension) : `UserDefaults.standard`. Sous `swift test` : un domaine
/// jetable propre au processus, effacé à la fin, pour ne plus remplir les préférences communes du lanceur de tests
/// (`swiftpm-testing-helper.plist` avait accumulé ~10 000 Spaces et autant de cadres de fenêtres).
public enum AppDefaults {
    /// Vrai dans l'app ou son extension (un paquet `.app` ou `.appex`), faux sous le lanceur de tests (un exécutable nu).
    public static let isApp = ["app", "appex"].contains(Bundle.main.bundleURL.pathExtension)

    /// Les préférences à lire et écrire.
    nonisolated(unsafe) public static let current: UserDefaults = {
        guard !isApp else { return .standard }
        let temp = temporary(name: testSuiteName)
        atexit { AppDefaults.erase(AppDefaults.testSuiteName) }
        return temp
    }()

    static let testSuiteName = "process-\(UUID().uuidString)"

    /// Des préférences jetables, rangées dans le dossier temporaire (un nom de domaine qui est un chemin y range le
    /// fichier, jamais dans `~/Library/Preferences`). Un nom neuf à chaque fois : elles partent vides.
    public static func temporary(name: String = UUID().uuidString) -> UserDefaults {
        try? FileManager.default.createDirectory(at: file(name).deletingLastPathComponent(), withIntermediateDirectories: true)
        return UserDefaults(suiteName: file(name).path)!
    }

    /// Efface le fichier de préférences jetables.
    public static func erase(_ name: String) {
        CFPreferencesAppSynchronize(file(name).path as CFString)
        try? FileManager.default.removeItem(at: file(name))
    }

    /// Le fichier de préférences jetables.
    static func file(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("superdown-tests/\(name).plist")
    }
}
