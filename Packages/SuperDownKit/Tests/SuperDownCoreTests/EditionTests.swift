import Foundation
import Testing
@testable import SuperDownCore

/// Applique un geste et rend le texte d'après et le curseur.
func geste(_ s: String, _ f: (Analysis) -> Edit?) -> (String, Int)? {
    guard let e = f(analyse(s)) else { return nil }
    return (e.applied(to: s), e.caret)
}

@Suite struct EditionTests {
    @Test func retourArriereFusionneLesBlocs() {
        #expect(geste("abc\n\ndef") { EditRules.backspace(at: 5, in: $0) }! == ("abcdef", 3))
    }

    @Test func retourArriereTitreDevientTexte() {
        #expect(geste("# Titre") { EditRules.backspace(at: 2, in: $0) }! == ("Titre", 0))
    }

    @Test func retourArriereElementDeListeDevientTexte() {
        #expect(geste("- a\n- b") { EditRules.backspace(at: 6, in: $0) }! == ("- a\n\nb", 5))
    }

    @Test func effacerToutLeGrasEffaceSesSymboles() {
        #expect(geste("a **b** c") { EditRules.backspace(at: 5, in: $0) }! == ("a  c", 2))
    }

    @Test func effacerUnCaractereProtege() {
        #expect(geste("a\\*") { EditRules.backspace(at: 3, in: $0) }! == ("a", 1))
    }

    @Test func symbolesProtegesSurUnEffacementPartiel() {
        let a = analyse("a**bc**")
        #expect(EditRules.adjustDeletion(NSRange(location: 1, length: 3), in: a) == [NSRange(location: 3, length: 1)])
    }

    @Test func retourArriereApresUnSeparateur() {
        #expect(geste("a\n\n---\n\nb") { EditRules.backspace(at: 8, in: $0) }! == ("a\n\nb", 3))
    }

    @Test func entreeCoupeUnParagraphe() {
        #expect(geste("abcdef") { EditRules.newline(at: 3, in: $0) }! == ("abc\n\ndef", 5))
    }

    @Test func entreeAuDebutInsereUnBlocVideAuDessus() {
        #expect(geste("# Titre") { EditRules.newline(at: 2, in: $0) }! == ("\n\n# Titre", 4))
    }

    @Test func entreeDansUneListe() {
        #expect(geste("- a") { EditRules.newline(at: 3, in: $0) }! == ("- a\n- ", 6))
        #expect(geste("1. a") { EditRules.newline(at: 4, in: $0) }! == ("1. a\n2. ", 8))
        #expect(geste("- [x] a") { EditRules.newline(at: 7, in: $0) }! == ("- [x] a\n- [ ] ", 14))
        #expect(geste("  - b") { EditRules.newline(at: 5, in: $0) }! == ("  - b\n  - ", 10))
        #expect(geste("- # Titre") { EditRules.newline(at: 9, in: $0) }! == ("- # Titre\n- ", 12))
        #expect(geste("* ## Sous-titre") { EditRules.newline(at: 15, in: $0) }! == ("* ## Sous-titre\n* ", 18))
        #expect(geste("1. # Titre") { EditRules.newline(at: 10, in: $0) }! == ("1. # Titre\n2. ", 14))
    }

    @Test func entreeSurUnElementVideSortDeLaListe() {
        #expect(geste("- a\n- ") { EditRules.newline(at: 6, in: $0) }! == ("- a\n\n", 5))
    }

    @Test func entreeCoupeUnGras() {
        #expect(geste("**bold**") { EditRules.newline(at: 4, in: $0) }! == ("**bo**\n\n**ld**", 10))
    }

    @Test func entreeGardeLesFinsDeLigneDuFichier() {
        #expect(geste("a\r\nb") { EditRules.newline(at: 1, in: $0) }! == ("a\r\n\r\n\r\nb", 5))
    }

    @Test func entreeDansUnBlocDeCode() {
        #expect(geste("```\nx\n```") { EditRules.newline(at: 5, in: $0) }! == ("```\nx\n\n```", 6))
    }

    @Test func entreeEtRetourArriereDansUnBlocRepliable() {
        let vide = "<details>\n<summary>Titre</summary>\n\n</details>"
        let apresTitre = EditRules.newline(at: 24, in: analyse(vide, open: true))
        let corpsVide = apresTitre.applied(to: vide)
        #expect(analyse(corpsVide, open: true).styles[3].kind == .empty)

        let sortie = EditRules.newline(at: apresTitre.caret, in: analyse(corpsVide, open: true))
        #expect(sortie.applied(to: corpsVide) == "<details>\n<summary>Titre</summary>\n\n</details>\n\n")

        let auDebut = EditRules.newline(at: 19, in: analyse(vide, open: true))
        #expect(auDebut.applied(to: vide) == "\n\n" + vide)

        let retourTitre = EditRules.backspace(at: 19, in: analyse(vide, open: true))!
        #expect(retourTitre.applied(to: vide) == "Titre" && retourTitre.caret == 0)

        let avecCorps = "<details>\n<summary>Titre</summary>\n\n Suite\n\n</details>"
        let fusion = EditRules.backspace(at: 36, in: analyse(avecCorps, open: true))!
        #expect(fusion.applied(to: avecCorps) == "<details>\n<summary>Titre Suite</summary>\n\n</details>")
    }

    @Test func entreeEtMajEntreeDansEtAuBordDesMisesEnForme() {
        // 1. Fin de ligne barrée (curseur avant les ~~ de fermeture cachés) : le nouveau bloc commence après ~~.
        let barree = "~~5. Sort des notes … avec un toggle.~~"
        let aBarree = analyse(barree)
        let finVisible = aBarree.hidden.normalize((barree as NSString).length)
        #expect(finVisible == (barree as NSString).length - 2)
        let apresFin = EditRules.newline(at: finVisible, in: aBarree).applied(to: barree)
        #expect(apresFin == "~~5. Sort des notes … avec un toggle.~~\n\n")
        #expect(visible(apresFin + "Suite") == "5. Sort des notes … avec un toggle.\nSuite")
        let avantSuite = EditRules.newline(at: 4, in: analyse("~~ab~~ cd")).applied(to: "~~ab~~ cd")
        #expect(avantSuite == "~~ab~~\n\n cd" && visible(avantSuite) == "ab\n cd")

        // 2. Milieu d'un passage mis en forme (barré, gras, italique, code, lien, souligné, imbriqués).
        let milBarre = EditRules.newline(at: 4, in: analyse("~~abcd~~")).applied(to: "~~abcd~~")
        #expect(milBarre == "~~ab~~\n\n~~cd~~" && visible(milBarre) == "ab\ncd")
        let milItalique = EditRules.newline(at: 3, in: analyse("*abcd*")).applied(to: "*abcd*")
        #expect(milItalique == "*ab*\n\n*cd*" && visible(milItalique) == "ab\ncd")
        let milCode = EditRules.newline(at: 3, in: analyse("`abcd`")).applied(to: "`abcd`")
        #expect(milCode == "`ab`\n\n`cd`" && visible(milCode) == "ab\ncd")
        let milLien = EditRules.newline(at: 3, in: analyse("[abcd](https://x.y)")).applied(to: "[abcd](https://x.y)")
        #expect(milLien == "[ab](https://x.y)\n\n[cd](https://x.y)" && visible(milLien) == "ab\ncd")
        let milSouligne = EditRules.newline(at: 5, in: analyse("<u>abcd</u>")).applied(to: "<u>abcd</u>")
        #expect(milSouligne == "<u>ab</u>\n\n<u>cd</u>" && visible(milSouligne) == "ab\ncd")
        let imbrique = "**a *bc* d**"
        let milImbrique = EditRules.newline(at: 6, in: analyse(imbrique)).applied(to: imbrique)
        #expect(milImbrique == "**a *b***\n\n***c* d**" && visible(milImbrique) == "a b\nc d")

        // 3. Début d'un passage mis en forme : bloc vide inséré avant les symboles d'ouverture.
        let debutBarre0 = EditRules.newline(at: 0, in: aBarree).applied(to: barree)
        let debutBarre2 = EditRules.newline(at: 2, in: aBarree).applied(to: barree)
        #expect(debutBarre0 == "\n\n" + barree && debutBarre2 == "\n\n" + barree)
        #expect(visible(debutBarre2) == "\n5. Sort des notes … avec un toggle.")

        // 4. Même logique pour ⇧Entrée (retour à la ligne dans le même paragraphe).
        let softFin = EditRules.newline(at: finVisible, in: aBarree, soft: true).applied(to: barree)
        #expect(softFin == barree + "\n" && visible(softFin + "Suite") == "5. Sort des notes … avec un toggle.\nSuite")
        let softMilBarre = EditRules.newline(at: 4, in: analyse("~~abcd~~"), soft: true).applied(to: "~~abcd~~")
        #expect(softMilBarre == "~~ab~~\n~~cd~~" && visible(softMilBarre) == "ab\ncd")
        let softImbrique = EditRules.newline(at: 6, in: analyse(imbrique), soft: true).applied(to: imbrique)
        #expect(softImbrique == "**a *b***\n***c* d**" && visible(softImbrique) == "a b\nc d")
        let softDebut = EditRules.newline(at: 2, in: analyse("~~abcd~~"), soft: true).applied(to: "~~abcd~~")
        #expect(softDebut == "\n~~abcd~~")

        // 5. Entrée sur un signe protégé : ne sépare jamais la barre oblique de son signe.
        let echappe = "2\\*3"
        let apresEchappe = EditRules.newline(at: 2, in: analyse(echappe)).applied(to: echappe)
        #expect(apresEchappe == "2\n\n\\*3")
    }
}
