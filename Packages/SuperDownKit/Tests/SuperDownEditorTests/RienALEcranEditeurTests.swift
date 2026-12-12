import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// `swift test` ne montre rien sur l'écran où il tourne : le menu « / » d'un éditeur dans une fenêtre jamais affichée
/// reste ouvert pour le test, sans faire apparaître ni son panneau ni la fenêtre (un panneau enfant l'afficherait).
@MainActor @Suite struct RienALEcranEditeurTests {
    @Test func menuSlashDansUneFenetreJamaisAffichee() throws {
        let e = editeur("")
        let w = e.dansUneFenetre()
        e.taper("/h")
        let menu = try #require(e.slash, "le menu est ouvert pour le test")
        #expect(!menu.panel.isVisible)
        #expect(!w.isVisible, "la fenêtre du test reste cachée")
        e.taper("2\n")
        #expect(e.slash == nil && e.text == "## ")
    }
}
