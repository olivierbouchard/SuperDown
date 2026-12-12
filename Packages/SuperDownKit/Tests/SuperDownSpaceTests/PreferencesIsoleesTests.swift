import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Les tests ne remplissent plus les préférences communes du lanceur de tests (`swiftpm-testing-helper.plist`, qui
/// avait accumulé ~10 000 Spaces et autant de cadres de fenêtres) : le registre des Spaces et les fenêtres d'un test
/// écrivent dans un domaine jetable.
@MainActor
@Suite struct PreferencesIsoleesTests {
    @Test func unSpaceDeTestNEstPasEcritDansLesPreferencesCommunes() throws {
        let t = try SpaceTemp(["A.md": "a"])
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        SpaceStore.shared.openSpaceIDs = SpaceStore.shared.openSpaceIDs + [t.space.id]
        defer { SpaceStore.shared.openSpaceIDs.removeAll { $0 == t.space.id } }
        let id = t.space.id.uuidString
        let communes = UserDefaults.standard
        #expect(SpaceStore.shared.defaults !== communes)
        for cle in ["SuperDownSpaces", "SuperDownOpenSpaces", "SuperDownRecentSpaces"] {
            let valeur = communes.object(forKey: cle)
            let texte = (valeur as? Data).map { String(decoding: $0, as: UTF8.self) } ?? (valeur as? [String])?.joined(separator: ",") ?? ""
            #expect(!texte.contains(id), "\(cle) des préférences communes")
        }
        #expect(communes.object(forKey: "NSWindow Frame SuperDownSpace-" + id) == nil, "cadre de la fenêtre")
    }
}
