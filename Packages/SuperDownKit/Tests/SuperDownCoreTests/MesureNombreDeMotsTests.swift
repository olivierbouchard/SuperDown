import Foundation
import Testing
@testable import SuperDownCore

/// Mesure du nombre de mots sur une page de 2 Mo (Q152). Lancée seulement à la demande, de préférence compilée en
/// optimisé : `SUPERDOWN_MESURE=1 swift test -c release --filter MesureNombreDeMotsTests`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SUPERDOWN_MESURE"] == "1"))
struct MesureNombreDeMotsTests {
    static func page(octets: Int) -> String {
        let lignes = ["# Titre de section", "", "Un paragraphe avec du **gras**, de l'*italique* et [un lien](https://exemple.org/page).",
                      "- un élément de liste, l'été, porte-monnaie, 1,234.56", "", "| Nom | Âge |", "| --- | --- |", "| Ana | 31 |", "",
                      "> une citation 東京 😀", ""]
        var s = ""
        s.reserveCapacity(octets + 200)
        while s.utf8.count < octets { s += lignes.joined(separator: "\n") + "\n" }
        return s
    }

    static func temps(_ f: () -> Void) -> Double {
        let t = ContinuousClock.now
        f()
        let d = ContinuousClock.now - t
        return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }

    @Test func deuxMegaOctets() {
        let s = Self.page(octets: 2_000_000)
        let a = Analyzer.analyze(s as NSString)
        var compte = WordCount.zero
        let tTout = Self.temps { compte = WordCount.visible(a) }
        let sel = NSRange(location: 1_000_000, length: 2_000)
        let tSel = Self.temps { _ = WordCount.visible(a, in: sel) }
        let tBrut = Self.temps { _ = WordCount.count(s) }
        print(String(format: "MESURE 2 Mo (%d mots, %d caractères) : page markdown %.1f ms ; sélection de 2 000 caractères %.2f ms ; texte tel quel (code, .txt) %.1f ms",
                     compte.words, compte.characters, tTout, tSel, tBrut))
        #expect(compte.words > 100_000)
    }
}
