import Foundation
import Testing
@testable import SuperDownCore

/// La barre de mise en forme sur la sélection (Q152, 4/11) : quand elle a un sens, quels boutons sont enfoncés, le
/// type de bloc montré par « Turn into ». Rien ici ne dépend de l'interface.
@Suite struct BarreDeMiseEnFormeTests {
    func analyse(_ s: String) -> Analysis { Analyzer.analyze(s as NSString) }
    func r(_ s: String, _ cherche: String, _ n: Int = 0) -> NSRange {
        var debut = s.startIndex
        var trouve = s.range(of: cherche)!
        for _ in 0..<n {
            debut = trouve.upperBound
            trouve = s.range(of: cherche, range: debut..<s.endIndex)!
        }
        return NSRange(trouve, in: s)
    }

    @Test func pasDeBarreSansSelection() {
        let s = "Un mot ici\n"
        #expect(!FormattingBar.allows(NSRange(location: 3, length: 0), in: analyse(s)))
        #expect(FormattingBar.allows(r(s, "mot"), in: analyse(s)))
    }

    @Test func surDuTexteUnTitreUneListeUnTableau() {
        for s in ["# Un titre\n", "- un élément\n", "> une citation\n", "- [ ] une tâche\n"] {
            let mot = s.contains("titre") ? "titre" : "un"
            #expect(FormattingBar.allows(r(s, mot), in: analyse(s)), "\(s)")
        }
        let t = "| a | b |\n|---|---|\n| cellule | deux |\n"
        #expect(FormattingBar.allows(r(t, "cellule"), in: analyse(t)), "cellule de tableau : ⌘B y marche")
        // Sur deux paragraphes, la ligne cachée entre eux ne compte pas.
        let p = "Premier paragraphe.\n\nDeuxième paragraphe.\n"
        #expect(FormattingBar.allows(NSRange(location: 3, length: 25), in: analyse(p)))
    }

    @Test func jamaisDansLeCodeUneEquationUneImageOuLEnTete() {
        let code = "Avant\n\n```swift\nlet x = 1\n```\n\nAprès\n"
        #expect(!FormattingBar.allows(r(code, "let x"), in: analyse(code)), "bloc de code")
        #expect(!FormattingBar.allows(NSRange(location: 0, length: (code as NSString).length), in: analyse(code)),
                "une sélection qui prend un bloc de code : ⌘B entourerait aussi le code")
        let eq = "Avant\n\n$$\nx^2\n$$\n\nAprès\n"
        #expect(!FormattingBar.allows(r(eq, "x^2"), in: analyse(eq)), "équation en bloc")
        let enLigne = "Soit $x^2 + 1$ ici.\n"
        #expect(!FormattingBar.allows(r(enLigne, "x^2"), in: analyse(enLigne)), "dans une équation en ligne")
        #expect(FormattingBar.allows(r(enLigne, "Soit"), in: analyse(enLigne)), "à côté, oui")
        let image = "Texte\n\n![chat](chat.png)\n\nSuite\n"
        #expect(!FormattingBar.allows(r(image, "![chat](chat.png)"), in: analyse(image)), "image seule sur sa ligne")
        let entete = "---\ntitle: Page\n---\n\nTexte\n"
        #expect(!FormattingBar.allows(r(entete, "title"), in: analyse(entete)), "en-tête YAML")
        #expect(FormattingBar.allows(r(entete, "Texte"), in: analyse(entete)))
    }

    @Test func seulementDesBlancsOuDesSymbolesCaches() {
        let s = "Un  mot\n"
        #expect(!FormattingBar.allows(NSRange(location: 2, length: 2), in: analyse(s)), "deux espaces")
        let g = "x **gras** y\n"
        #expect(!FormattingBar.allows(NSRange(location: 2, length: 2), in: analyse(g)), "les ** cachés seuls")
    }

    /// Le bouton est enfoncé exactement quand un clic retirerait la mise en forme (même règle que ⌘B).
    @Test func boutonEnfonceCommeLaCommande() {
        let s = "un **mot gras** et *penché* ~~barré~~ `code` <u>souligné</u> ==fluo== fin\n"
        let a = analyse(s)
        #expect(FormattingBar.isActive(.strong, selection: r(s, "mot gras"), in: a))
        #expect(FormattingBar.isActive(.strong, selection: r(s, "gras"), in: a), "une partie : ⌘B la retire aussi")
        #expect(!FormattingBar.isActive(.emphasis, selection: r(s, "mot gras"), in: a))
        #expect(FormattingBar.isActive(.emphasis, selection: r(s, "penché"), in: a))
        #expect(FormattingBar.isActive(.strike, selection: r(s, "barré"), in: a))
        #expect(FormattingBar.isActive(.code, selection: r(s, "code", 0), in: a))
        #expect(FormattingBar.isActive(.underline, selection: r(s, "souligné"), in: a))
        #expect(FormattingBar.isActive(.highlight, selection: r(s, "fluo"), in: a))
        #expect(!FormattingBar.isActive(.strong, selection: r(s, "fin"), in: a))
        #expect(!FormattingBar.isActive(.strong, selection: r(s, "un **mot"), in: a), "déborde du gras")
        // Même verdict que la commande : enfoncé ⇔ ⌘B retire les symboles.
        for (style, mot) in [(InlineStyle.strong, "mot gras"), (.strong, "fin"), (.emphasis, "penché"), (.highlight, "fluo")] {
            let sel = r(s, mot)
            let edit = EditRules.toggleInline(style, selection: sel, in: a)!
            let retire = edit.changes.contains { $0.range.length > 0 }
            #expect(FormattingBar.isActive(style, selection: sel, in: a) == retire, "\(mot)")
        }
    }

    @Test func lienEnfonce() {
        let s = "Voir [le site](https://exemple.com) et [[Page]] ou rien.\n"
        let a = analyse(s)
        #expect(FormattingBar.hasLink(selection: r(s, "le site"), in: a))
        #expect(FormattingBar.hasLink(selection: r(s, "site"), in: a))
        #expect(FormattingBar.hasLink(selection: r(s, "Page"), in: a), "lien entre pages")
        #expect(!FormattingBar.hasLink(selection: r(s, "rien"), in: a))
        #expect(!FormattingBar.hasLink(selection: r(s, "Voir [le"), in: a), "déborde du lien")
    }

    @Test func typeDuBlocPourTurnInto() {
        let s = "Texte\n\n# Un\n\n## Deux\n\n### Trois\n\n#### Quatre\n\n- puce\n\n1. numéro\n\n- [ ] tâche\n\n> citation\n"
        let a = analyse(s)
        let attendu: [(String, BlockType)] = [("Texte", .text), ("Un", .heading1), ("Deux", .heading2), ("Trois", .heading3),
            ("Quatre", .heading4), ("puce", .bulleted), ("numéro", .numbered), ("tâche", .todo), ("citation", .quote)]
        for (mot, type) in attendu {
            #expect(FormattingBar.blockType(at: r(s, mot).location, in: a) == type, "\(mot)")
        }
        #expect(FormattingBar.turnIntoTypes == [.text, .heading1, .heading2, .heading3, .bulleted, .numbered, .todo, .quote])
    }
}
