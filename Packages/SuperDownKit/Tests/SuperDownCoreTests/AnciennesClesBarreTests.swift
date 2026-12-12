import Foundation
import Testing
@testable import SuperDownCore

/// Il n'y a plus qu'un style de fenêtre de Space (les cartes, décision du propriétaire du 2026-11-10, remplace Q58) :
/// au lancement, les clés du réglage Sidebar Style, de la maquette et de l'ancienne barre Standard sont effacées.
@Suite struct AnciennesClesBarreTests {
    @Test func lesClesDuStyleEtDeLaMaquetteSontEffacees() {
        let d = AppDefaults.temporary()
        for cle in ["sidebarStyle", "SuperDownEssaiBarreFlottante", "SuperDownEssaiRepli", "NSSplitView Subview Frames SuperDownSpaceSplit"] {
            d.set("x", forKey: cle)
        }
        d.set(300.0, forKey: "cardsSidebarWidth")
        d.set("dark", forKey: "appearance")
        LegacySidebarKeys.erase(from: d)
        for cle in LegacySidebarKeys.keys { #expect(d.object(forKey: cle) == nil, "\(cle) effacée") }
        #expect(LegacySidebarKeys.keys.count == 4)
        // Rien d'autre : la largeur des cartes et les autres réglages restent.
        #expect(d.double(forKey: "cardsSidebarWidth") == 300)
        #expect(d.string(forKey: "appearance") == "dark")
        // Sans rien à effacer, rien ne change (appelé à chaque lancement).
        LegacySidebarKeys.erase(from: d)
        #expect(d.double(forKey: "cardsSidebarWidth") == 300)
    }
}
