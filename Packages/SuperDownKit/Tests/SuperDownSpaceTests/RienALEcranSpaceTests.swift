import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// `swift test` ne montre rien sur l'écran où il tourne : `SpaceWindows.open` montre ses fenêtres par
/// `bringToFront`, que les tests remplacent.
@MainActor @Suite struct RienALEcranSpaceTests {
    @Test func ouvrirUnSpacePasseParBringToFront() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let fenetres = SpaceWindows()
        var montrees: [SpaceWindowController] = []
        fenetres.bringToFront = { montrees.append($0) }
        let c = fenetres.open(t.space)
        defer { fenetres.closed(c) }
        #expect(montrees.count == 1 && montrees.first === c)
        #expect(c.window?.isVisible == false)
        let onglet = fenetres.open(t.space, newTabFrom: c)
        defer { fenetres.closed(onglet) }
        #expect(montrees.count == 2 && montrees.last === onglet, "un nouvel onglet aussi")
        #expect(onglet.window?.isVisible == false)
    }
}
