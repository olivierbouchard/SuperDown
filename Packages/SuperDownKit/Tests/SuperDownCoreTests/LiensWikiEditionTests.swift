import Foundation
import Testing
@testable import SuperDownCore

/// Modifier un lien `[[…]]` (issue #15, choix Q5) : la bulle à deux champs (cible, texte affiché) et la frappe dans
/// le texte du lien, qui ne change jamais la cible. Seul le passage du lien change dans le fichier.
@Suite struct LiensWikiEditionTests {
    func ecrire(_ s: String, curseur: Int, cible: String, texte: String) -> String? {
        let a = analyse(s)
        guard let lien = EditRules.wikiLink(at: curseur, in: a),
              let edit = EditRules.setWikiLink(lien, target: cible, text: texte) else { return nil }
        #expect(edit.changes.allSatisfy { NSIntersectionRange($0.range, lien.whole) == $0.range }, "seul le lien change")
        return edit.applied(to: s)
    }

    func taper(_ s: String, _ r: NSRange, _ texte: String) -> (String, Int)? {
        let a = analyse(s)
        guard let edit = EditRules.typingInWikiLink(r, with: texte, in: a) else { return nil }
        return (edit.applied(to: s), edit.caret)
    }

    @Test func lireLeLienAuCurseur() throws {
        let a = analyse("Voir [[nom]] et [[cible#titre|Le texte]] ici")
        let l1 = try #require(EditRules.wikiLink(at: 7, in: a))
        #expect(l1.target == "nom" && l1.text == "nom" && (l1.whole.location, l1.whole.length) == (5, 7))
        #expect(EditRules.wikiLink(at: 10, in: a) != nil, "fin du texte du lien comprise")
        #expect(EditRules.wikiLink(at: 4, in: a) == nil)
        let l2 = try #require(EditRules.wikiLink(at: 32, in: a))
        #expect(l2.target == "cible#titre" && l2.text == "Le texte")
        #expect(EditRules.wikiLink(at: 2, in: analyse("[x](u)")) == nil, "pas un lien markdown")
    }

    @Test func bulleReecritCibleEtTexte() {
        let s = "Voir [[nom]] ici"
        #expect(ecrire(s, curseur: 7, cible: "autre", texte: "autre") == "Voir [[autre]] ici")
        #expect(ecrire(s, curseur: 7, cible: "autre", texte: "Joli") == "Voir [[autre|Joli]] ici")
        #expect(ecrire(s, curseur: 7, cible: "nom", texte: "Joli") == "Voir [[nom|Joli]] ici")
        #expect(ecrire(s, curseur: 7, cible: "autre", texte: "") == "Voir [[autre]] ici", "texte vide : le nom")
        #expect(ecrire(s, curseur: 7, cible: "nom", texte: "nom") == nil, "rien de changé : rien d'écrit")
    }

    @Test func bulleLibelleEtTitre() {
        #expect(ecrire("[[nom|lib]]", curseur: 7, cible: "nom", texte: "nom") == "[[nom]]", "texte égal à la cible")
        #expect(ecrire("[[nom|lib]]", curseur: 7, cible: "nom", texte: "lib") == nil)
        #expect(ecrire("[[nom#t]]", curseur: 3, cible: "nom#t", texte: "nom") == nil, "affichage par défaut : rien d'écrit")
        #expect(ecrire("[[nom#t]]", curseur: 3, cible: "nom#t", texte: "x") == "[[nom#t|x]]")
        #expect(ecrire("[[nom#t|x]]", curseur: 9, cible: "nom#t", texte: "nom") == "[[nom#t]]")
    }

    @Test func bulleCibleVideRetireLeLien() {
        #expect(ecrire("Voir [[nom|lib]] ici", curseur: 12, cible: "", texte: "lib") == "Voir lib ici")
        #expect(ecrire("Voir [[nom]] ici", curseur: 7, cible: " ", texte: "Joli") == "Voir Joli ici")
    }

    @Test func bulleRefuseCeQuiCasseraitLeLien() {
        for (cible, texte) in [("a]b", "x"), ("a|b", "x"), ("a[b", "x"), ("a\nb", "x"), ("a", "x]y"), ("a", "x\ny"), ("a", "[x")] {
            #expect(ecrire("[[nom]]", curseur: 3, cible: cible, texte: texte) == nil, "\(cible) / \(texte)")
        }
    }

    @Test func taperDansLeTexteGardeLaCible() {
        // `[[nom]]` : le texte modifié devient un libellé, la cible reste.
        #expect(taper("Voir [[nom]] ici", NSRange(location: 9, length: 0), "x")! == ("Voir [[nom|noxm]] ici", 14))
        #expect(taper("Voir [[nom]] ici", NSRange(location: 9, length: 1), "mx")! == ("Voir [[nom|nomx]] ici", 15), "fin remplacée")
        #expect(taper("Voir [[nom]] ici", NSRange(location: 9, length: 1), "")! == ("Voir [[nom|no]] ici", 13), "retour arrière")
        #expect(taper("Voir [[nom]] ici", NSRange(location: 7, length: 2), "pré")! == ("Voir [[nom|prém]] ici", 14), "sélection remplacée")
        #expect(taper("[[nom#t]]", NSRange(location: 2, length: 0), "x")! == ("[[nom#t|xnom]]", 9))
    }

    @Test func retourArriereEtSupprGardentLaCible() {
        let s = "Voir [[nom]] ici"
        let a = analyse(s)
        let arriere = EditRules.backspace(at: 10, in: a)!
        #expect(arriere.applied(to: s) == "Voir [[nom|no]] ici")
        #expect(arriere.caret == 13)
        let avant = EditRules.deleteForward(at: 7, in: a)!
        #expect(avant.applied(to: s) == "Voir [[nom|om]] ici")
        #expect(avant.caret == 11)
        #expect(EditRules.backspace(at: 4, in: a)!.applied(to: s) == "Voi [[nom]] ici", "hors du lien : inchangé")
        #expect(EditRules.backspace(at: 13, in: analyse("Voir [[nom|lib]] ici"))!.applied(to: "Voir [[nom|lib]] ici") == "Voir [[nom|lb]] ici")
    }

    /// Q12 : juste après la dernière lettre d'un `[[nom]]` sans libellé, la frappe s'écrit après le lien.
    @Test func taperALaFinDUnLienSansLibelleEcritApresLui() {
        #expect(taper("Voir [[nom]] ici", NSRange(location: 10, length: 0), "x")! == ("Voir [[nom]]x ici", 13))
        #expect(taper("Voir [[nom]] ici", NSRange(location: 10, length: 0), " et\n")! == ("Voir [[nom]] et\n ici", 16))
        #expect(taper("[[nom#t]]", NSRange(location: 5, length: 0), "]")! == ("[[nom#t]]]", 10), "après le #titre caché aussi")
        #expect(taper("Voir [[nom|lib]] ici", NSRange(location: 14, length: 0), "x") == nil, "avec libellé : comme avant")
        #expect(taper("Voir [x](u) ici", NSRange(location: 7, length: 0), "y") == nil, "lien markdown : comme avant")
    }

    /// Fin d'une frappe composée dans un `[[nom]]` sans libellé : la cible d'origine est gardée.
    @Test func finDeFrappeComposee() throws {
        let lien = try #require(EditRules.wikiLink(at: 7, in: analyse("Voir [[nom]] ici")))
        let r = try #require(EditRules.committingComposition(in: lien, at: NSRange(location: 9, length: 0), text: "é"))
        #expect(r == ("[[nom|noém]]", 14))
        let tout = try #require(EditRules.committingComposition(in: lien, at: NSRange(location: 7, length: 3), text: "nom"))
        #expect(tout == ("[[nom]]", 10), "même texte : le lien tel qu'il était")
        #expect(EditRules.committingComposition(in: lien, at: NSRange(location: 9, length: 0), text: "]") == nil)
        let libelle = try #require(EditRules.wikiLink(at: 12, in: analyse("Voir [[nom|lib]] ici")))
        #expect(EditRules.committingComposition(in: libelle, at: NSRange(location: 12, length: 0), text: "é") == nil)
    }

    /// Q13 : ce que la bulle refuse (pour le bip).
    @Test func saisieRefuseeParLaBulle() {
        #expect(EditRules.wikiLinkInputRefused(target: "a]b", text: "x"))
        #expect(EditRules.wikiLinkInputRefused(target: "a", text: "x\ny"))
        #expect(!EditRules.wikiLinkInputRefused(target: "a#t", text: "Un texte|avec barre"))
        #expect(!EditRules.wikiLinkInputRefused(target: "", text: "x"), "cible vide : le lien est retiré, pas refusé")
    }

    @Test func taperCeQuiNeTouchePasLaCible() {
        #expect(taper("Voir [[nom|lib]] ici", NSRange(location: 12, length: 0), "x") == nil, "libellé : frappe normale")
        #expect(taper("Voir [[nom]] ici", NSRange(location: 7, length: 3), "") == nil, "tout effacé : règle des symboles")
        #expect(taper("Voir [[nom]] ici", NSRange(location: 3, length: 6), "x") == nil, "sélection qui déborde du lien")
        #expect(taper("Voir [[nom]] ici", NSRange(location: 4, length: 0), "x") == nil, "hors du lien")
        #expect(taper("Voir [[nom]] ici", NSRange(location: 9, length: 0), "\n") == nil)
        #expect(taper("Voir [[nom]] ici", NSRange(location: 9, length: 0), "]") == nil)
        #expect(taper("Voir [[nom]] ici", NSRange(location: 8, length: 1), "o") == nil, "même texte : rien")
    }
}
