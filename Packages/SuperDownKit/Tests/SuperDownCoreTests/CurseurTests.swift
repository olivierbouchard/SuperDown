import Foundation
import Testing
@testable import SuperDownCore

@Suite struct CurseurTests {
    @Test func symbolesDansLeTexte() {
        let h = analyse("x**b**y").hidden
        #expect(h.normalize(2) == 1 && h.normalize(3) == 1 && h.normalize(6) == 4)
        #expect(h.position(after: 1) == 4) // après b
        #expect(h.position(after: 4) == 7) // après y
        #expect(h.position(before: 7) == 4)
        #expect(h.position(before: 4) == 1)
    }

    @Test func debutDeLigneCache() {
        let h = analyse("# Titre").hidden
        #expect(h.normalize(0) == 2)
        #expect(h.position(before: 2) == 2)
    }

    @Test func ligneVideCachee() {
        let h = analyse("abc\n\ndef").hidden
        #expect(h.normalize(4) == 5)
        #expect(h.position(after: 3) == 5)
        #expect(h.position(before: 5) == 3)
    }

    @Test func finDeTexte() {
        let h = analyse("abc\n").hidden
        #expect(h.normalize(4) == 3)
        let code = analyse("```\nx\n```").hidden
        #expect(code.normalize(9) == 5) // après x, pas sur la ligne de clôture
    }

    @Test func indiceVisible() {
        let h = analyse("x**b**y").hidden
        #expect(h.visibleIndex(0) == 0 && h.visibleIndex(1) == 1 && h.visibleIndex(3) == 1)
        #expect(h.visibleIndex(4) == 2 && h.visibleIndex(7) == 3)
    }

    @Test func selection() {
        let h = analyse("x**b**y").hidden
        #expect(h.snap(NSRange(location: 2, length: 3)) == NSRange(location: 1, length: 5))
        #expect(h.snap(NSRange(location: 3, length: 1)) == NSRange(location: 3, length: 1))
    }
}
