import Foundation
import Testing
@testable import SuperDownCore

/// Sous les tests, les préférences sont jetables : rangées dans le dossier temporaire, jamais dans
/// `~/Library/Preferences`, et effacées.
@Suite struct PreferencesTests {
    @Test func sousLesTestsLesPreferencesNeSontPasLesCommunes() {
        #expect(!AppDefaults.isApp)
        #expect(AppDefaults.current !== UserDefaults.standard)
    }

    @Test func jetablesDansLeDossierTemporaireEtEffacees() async throws {
        let nom = UUID().uuidString
        let d = AppDefaults.temporary(name: nom)
        d.set("x", forKey: "cle")
        CFPreferencesAppSynchronize(AppDefaults.file(nom).path as CFString)
        let fichier = AppDefaults.file(nom).path
        #expect(fichier.hasPrefix(FileManager.default.temporaryDirectory.path))
        #expect(FileManager.default.fileExists(atPath: fichier), "écrit dans le dossier temporaire")
        let communes = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences")
        let ailleurs = try FileManager.default.contentsOfDirectory(atPath: communes.path).filter { $0.contains(nom) }
        #expect(ailleurs.isEmpty, "rien dans ~/Library/Preferences")
        AppDefaults.erase(nom)
        try await Task.sleep(for: .seconds(1))
        #expect(!FileManager.default.fileExists(atPath: fichier), "fichier effacé (et pas réécrit après)")
    }
}
