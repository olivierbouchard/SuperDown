import Foundation
import Testing
@testable import SuperDownCore

/// Mesure de la lecture des titres sur une page de 2 Mo (Q152, 6/11). Lancée seulement à la demande, de préférence
/// compilée en optimisé : `SUPERDOWN_MESURE=1 swift test -c release --filter MesurePlanDuDocumentTests`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SUPERDOWN_MESURE"] == "1"))
struct MesurePlanDuDocumentTests {
    @Test func deuxMegaOctets() {
        let s = MesureNombreDeMotsTests.page(octets: 2_000_000)
        let a = Analyzer.analyze(s as NSString)
        var titres: [OutlineHeading] = []
        let t = MesureNombreDeMotsTests.temps { titres = Outline.headings(a) }
        let tSection = MesureNombreDeMotsTests.temps { _ = Outline.section(at: 1_000_000, in: titres) }
        print(String(format: "MESURE 2 Mo : %d titres lus en %.1f ms ; section courante %.3f ms", titres.count, t, tSection))
        #expect(titres.count > 5_000)
    }
}
