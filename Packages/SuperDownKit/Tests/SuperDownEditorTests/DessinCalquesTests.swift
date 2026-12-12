import Foundation
import Testing
@testable import SuperDownEditor

/// AppKit (macOS 26) rejoue le dessin des calques sur le GPU : un contexte Metal de ~50 Mo s'ajoute à l'empreinte de
/// l'app pendant les séances (défilé, glisser ; mesuré sur le second Mac, Q46). Sur un écran à 60 Hz, le dessin par le
/// processeur est aussi fluide et coûte moins de RAM ; à 120 Hz (MacBook Pro), il fait saccader la barre
/// d'insertion (Q45). L'app choisit donc d'après l'écran le plus rapide, et `defaults write
/// NSViewCanUseGPUAcceleration` l'emporte toujours (réglage posé, pas enregistré).
@Suite struct DessinCalquesTests {
    private func reglage(_ hz: Int, pose: Bool? = nil) throws -> Bool? {
        let nom = "DessinCalquesTests-\(hz)-\(String(describing: pose))"
        let d = try #require(UserDefaults(suiteName: nom))
        defer { d.removePersistentDomain(forName: nom) }
        if let pose { d.set(pose, forKey: "NSViewCanUseGPUAcceleration") }
        LayerDrawing.registerDefaults(d, fastestDisplayHz: hz)
        // AppKit ne lit la valeur que si c'est un booléen (une chaîne « NO » est ignorée).
        return d.object(forKey: "NSViewCanUseGPUAcceleration") as? Bool
    }

    @Test func processeurA60Hz() throws {
        #expect(try reglage(60) == false)
        #expect(try reglage(0) == false)   // écran inconnu : comme avant
    }

    @Test func carteGraphiqueAuDelaDe60Hz() throws {
        #expect(try reglage(120) == true)
        #expect(try reglage(61) == true)
    }

    @Test func leReglagePoseLEmporte() throws {
        #expect(try reglage(120, pose: false) == false)
        #expect(try reglage(60, pose: true) == true)
    }
}
