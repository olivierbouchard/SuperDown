import Foundation
import Testing
@testable import SuperDownCore

@Suite struct EquationsTests {
    @Test func prixEnDollarsSansEquation() {
        let s = "ça coûte $5 et $10"
        let a = analyse(s)
        #expect(a.equations.isEmpty)
        #expect(!a.spans.contains { if case .math = $0.style { true } else { false } })
        #expect(visible(s) == "ça coûte $5 et $10")
    }

    @Test func equationDansLeTexte() {
        let s = "$x^2$"
        let a = analyse(s)
        #expect(a.equations.count == 1)
        #expect(a.equations[0].latex == "x^2")
        #expect(a.equations[0].blockLines == nil)
        #expect(a.equations[0].range == NSRange(location: 0, length: 5))
        #expect(a.equations[0].latexRange == NSRange(location: 1, length: 3))
        #expect(a.spans.contains(InlineSpan(range: NSRange(location: 1, length: 3), style: .math("x^2"))))
        #expect(a.elements.contains(InlineElement(whole: NSRange(location: 0, length: 5), content: NSRange(location: 1, length: 3))))
        #expect(visible(s) == "x^2", "les $ sont cachés")
    }

    @Test func equationEnBlocMultiligneEtSurUneLigne() {
        let s = "$$\n\\frac{a}{b}\n$$"
        let a = analyse(s)
        #expect(a.equations.count == 1)
        #expect(a.equations[0].latex == "\\frac{a}{b}")
        #expect(a.equations[0].blockLines == 0...2)
        #expect(a.styles[0].kind == .equation)
        #expect(a.styles[1].isHidden && a.styles[2].isHidden)
        #expect(visible("Avant\n\n$$\n\\frac{a}{b}\n$$\n\nAprès") == "Avant\n\nAprès")

        let uneLigne = analyse("$$x = 1$$")
        #expect(uneLigne.equations.count == 1)
        #expect(uneLigne.equations[0].latex == "x = 1")
        #expect(uneLigne.equations[0].blockLines == 0...0)
        #expect(uneLigne.styles[0].kind == .equation)

        let videDeuxLignes = analyse("$$\n$$")
        #expect(videDeuxLignes.equations.count == 1)
        #expect(videDeuxLignes.equations[0].latex == "")
        #expect(videDeuxLignes.equations[0].blockLines == 0...1)
        #expect(videDeuxLignes.styles[0].kind == .equation)

        let videUneLigne = analyse("$$$$")
        #expect(videUneLigne.equations.count == 1)
        #expect(videUneLigne.equations[0].latex == "")
        #expect(videUneLigne.equations[0].blockLines == 0...0)
        #expect(videUneLigne.styles[0].kind == .equation)
    }

    @Test func reglesAntiFauxPositifsDePandoc() {
        for faux in ["$ x$", "$\tx$", "$x $", "$x\t$", "$x$5", "($5) et ($10)", "Texte $$ milieu", "$$$"] {
            let a = analyse(faux)
            #expect(a.equations.isEmpty, "faux positif dans : \(faux)")
        }
        // Un prix en dollars avant une vraie équation sur la même ligne ne l'avale pas.
        let mixte = analyse("Ça coûte $5 pour $x^2$ aujourd'hui")
        #expect(mixte.equations.map(\.latex) == ["x^2"])
    }

    @Test func dollarEchappe() {
        let s = "Un \\$5 et \\$x$ normal"
        let a = analyse(s)
        #expect(a.equations.isEmpty)
        #expect(visible(s) == "Un $5 et $x$ normal")

        let dansEquation = analyse("$x = \\$5$")
        #expect(dansEquation.equations.map(\.latex) == ["x = \\$5"])
        #expect(dansEquation.escapes.isEmpty, "le \\ dans LaTeX n'est pas un échappement markdown")
    }

    @Test func signesLatexNonPrisPourDuMarkdown() {
        let s = "Soit $x_1 + x_2$ et $\\frac{a}{b}$ et *italique*"
        let a = analyse(s)
        #expect(a.equations.map(\.latex) == ["x_1 + x_2", "\\frac{a}{b}"])
        #expect(a.spans.filter { $0.style == .emphasis }.count == 1)
        #expect(a.escapes.isEmpty)
        #expect(visible(s) == "Soit x_1 + x_2 et \\frac{a}{b} et italique")
    }

    @Test func rienDansLeCodeNiLesLiensOuURL() {
        let code = "`$x^2$` et ``$y^2$``\n\n```\n$a$\n$$\nb\n$$\n```\n\n    $c$\n\n    $$\n    d\n    $$"
        #expect(analyse(code).equations.isEmpty)

        let liens = "[lien](https://example.com/$a$/$b$) et <https://example.com/$c$/$d$> et https://example.com/$e$/$f$"
        #expect(analyse(liens).equations.isEmpty)
    }

    @Test func equationsDansTitresRepliablesTableauxEtCitations() {
        let s = "# Titre $a$\n\n<details open>\n<summary>Sommaire $b$</summary>\n\n| $c_1$ | $d_2$ |\n| - | - |\n| $e$ | $f$ |\n\n</details>\n\n> $$\n> g + h\n> $$"
        let a = analyse(s)
        #expect(a.equations.map(\.latex) == ["a", "b", "c_1", "d_2", "e", "f", "g + h"])
        #expect(a.equations.last?.blockLines == 11...13)
        #expect(a.styles[11].kind == .equation && a.styles[11].quote == 1)
    }

    @Test func gestesSurUnBlocDEquation() {
        let doc = "Avant\n\n$$\n\\frac{a}{b}\n$$\n\nAprès"
        let surEq = ("Avant\n\n$$" as NSString).length
        let a = analyse(doc)
        #expect(a.hidden.normalize(7) == surEq)
        #expect(a.hidden.position(after: 5) == surEq)
        #expect(geste(doc) { EditRules.backspace(at: surEq, in: $0) }! == ("Avant\n\nAprès", 5))
        #expect(geste(doc) { EditRules.deleteForward(at: surEq, in: $0) }! == ("Avant\n\nAprès", 7))
        #expect(geste(doc) { EditRules.newline(at: surEq, in: $0) }! == ("Avant\n\n$$\n\\frac{a}{b}\n$$\n\n\n\nAprès", ("Avant\n\n$$\n\\frac{a}{b}\n$$\n\n" as NSString).length))
    }

    @Test func menuSlashEquations() {
        for q in ["equation", "math", "latex", "block equation", "formule", "$$"] {
            #expect(SlashMenu.filter(q).first?.action == .equation, "/\(q)")
        }
        for q in ["inline-equation", "inline math", "inline latex", "math en ligne", "$"] {
            #expect(SlashMenu.filter(q).first?.action == .inlineEquation, "/\(q)")
        }
        let all = SlashMenu.filter("")
        #expect(all.contains { $0.action == .equation && $0.group == "Advanced" && $0.hint == "$$" })
        #expect(all.contains { $0.action == .inlineEquation && $0.group == "Advanced" && $0.hint == "$" })
    }

    @Test func reglesDInsertionDEquation() {
        let vide = analyse("")
        let insVide = EditRules.insertBlockEquation(at: 0, in: vide)
        #expect(insVide.changes.count == 1)
        #expect(insVide.changes[0].replacement == "$$\n$$")

        let doc = analyse("Un paragraphe existant.")
        let insApres = EditRules.insertBlockEquation(at: 5, in: doc)
        #expect(insApres.changes.count == 1)
        #expect(insApres.changes[0].replacement.contains("$$\n$$"))
    }

    @Test func reglesDeModificationEtSuppressionDEquation() {
        // 1. Équation dans le texte : modification et suppression
        let texte = "Soit $x^2$ ici"
        let aTexte = analyse(texte)
        let eqInline = try! #require(aTexte.equations.first)
        let modifInline = EditRules.updateEquation(eqInline, latex: "y^3", in: aTexte)
        #expect(modifInline.changes.count == 1)
        #expect(modifInline.changes[0].range == eqInline.range)
        #expect(modifInline.changes[0].replacement == "$y^3$")

        let supprInline = EditRules.updateEquation(eqInline, latex: "   ", in: aTexte)
        #expect(supprInline.changes.count == 1)
        #expect(supprInline.changes[0].range == eqInline.range)
        #expect(supprInline.changes[0].replacement == "")

        // 2. Équation en bloc : modification et suppression
        let bloc = "Avant\n\n$$\n\\frac{a}{b}\n$$\n\nAprès"
        let aBloc = analyse(bloc)
        let eqBloc = try! #require(aBloc.equations.first)
        let modifBloc = EditRules.updateEquation(eqBloc, latex: "\\sqrt{x}", in: aBloc)
        #expect(modifBloc.changes.count == 1)
        #expect(modifBloc.changes[0].range == eqBloc.range)
        #expect(modifBloc.changes[0].replacement == "$$\n\\sqrt{x}\n$$")

        let supprBloc = EditRules.updateEquation(eqBloc, latex: "", in: aBloc)
        #expect(supprBloc.changes.count == 1)
        #expect(supprBloc.changes[0].replacement == "")
    }
}
