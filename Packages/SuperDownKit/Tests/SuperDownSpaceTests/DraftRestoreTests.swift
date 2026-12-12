import Foundation
import Testing
@testable import SuperDownSpace

@Suite struct DraftRestoreTests {
    // MARK: Cas 1 — Texte vide : ne pas rouvrir

    @Test func texteVideNeDoitPasRouvrir() {
        #expect(DraftRestore.shouldReopen(text: "") == false)
    }

    // MARK: Cas 2 — Seulement espaces, tabulations et retours à la ligne : ne pas rouvrir

    @Test func espacesEtRetoursLigneNeDoiventPasRouvrir() {
        #expect(DraftRestore.shouldReopen(text: "   \n\t  \n  ") == false)
        #expect(DraftRestore.shouldReopen(text: "\n\n\n") == false)
        #expect(DraftRestore.shouldReopen(text: " \t ") == false)
    }

    // MARK: Cas 3 — Brouillon avec du texte : doit rouvrir

    @Test func texteNonVideDoitRouvrir() {
        #expect(DraftRestore.shouldReopen(text: "Mon brouillon") == true)
        #expect(DraftRestore.shouldReopen(text: "# Titre") == true)
    }

    // MARK: Cas 4 — Texte entouré d'espaces : doit rouvrir

    @Test func texteAvecEspacesEtContenuDoitRouvrir() {
        #expect(DraftRestore.shouldReopen(text: "\n  Du texte  \n") == true)
    }

    // MARK: Cas 5 — Présence éventuelle de BOM Unicode (U+FEFF) : ignoré si vide, rouvert si texte

    @Test func bomSeulNeDoitPasRouvrirMaisTexteApresBomDoitRouvrir() {
        #expect(DraftRestore.shouldReopen(text: "\u{FEFF}") == false)
        #expect(DraftRestore.shouldReopen(text: "\u{FEFF}   \n") == false)
        #expect(DraftRestore.shouldReopen(text: "\u{FEFF}Bonjour") == true)
    }
}
