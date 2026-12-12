import Foundation
import Testing
@testable import SuperDownCore

/// Les titres du plan du document (Q152, 6/11) : pris de l'analyse, texte visible seulement.
@Suite struct PlanDuDocumentTests {
    func plan(_ s: String, open: Bool? = nil) -> [OutlineHeading] { Outline.headings(analyse(s, open: open)) }
    func titres(_ s: String) -> [String] { plan(s).map(\.title) }

    @Test func titresDieseEtNiveaux() {
        let p = plan("# Un\n\nTexte\n\n## Deux\n\n### Trois\n\n###### Six\n")
        #expect(p.map(\.title) == ["Un", "Deux", "Trois", "Six"])
        #expect(p.map(\.level) == [1, 2, 3, 6])
        #expect(p.map(\.line) == [0, 4, 6, 8])
    }

    @Test func titresSoulignes() {
        let s = "Premier\n=======\n\nTexte\n\nSecond\n------\n"
        let p = plan(s)
        #expect(p.map(\.title) == ["Premier", "Second"])
        #expect(p.map(\.level) == [1, 2])
        #expect(p[1].lineStart == (s as NSString).range(of: "Second").location)
    }

    @Test func titreSouligneSurDeuxLignes() {
        #expect(titres("Une ligne\net la suite\n===\n") == ["Une ligne et la suite"])
        // Un dièse sans espace n'est pas un titre `#` : la ligne soulignée l'est.
        #expect(titres("#motcle\n---\n") == ["#motcle"])
    }

    @Test func titresDieseALaSuiteRestentSepares() {
        #expect(titres("# A\n# B\n") == ["A", "B"])
    }

    @Test func texteVisibleSansSymboles() {
        #expect(titres("## Un **gras** et `code` ##\n") == ["Un gras et code"])
        #expect(titres("# Voir [la page](https://exemple.org) ici\n") == ["Voir la page ici"])
        #expect(titres("# Avec une note[^1]\n\n[^1]: la note\n") == ["Avec une note"])
        #expect(titres("#   Espaces    en trop   \n") == ["Espaces en trop"])
    }

    @Test func positionDuTexteVisible() {
        let s = "Intro\n\n## Section\n"
        let h = try! #require(plan(s).first)
        #expect(h.textStart == (s as NSString).range(of: "Section").location)
        #expect(h.lineStart == (s as NSString).range(of: "## ").location)
    }

    @Test func blocsDeCodeIgnores() {
        let s = "# Vrai\n\n```\n# pas un titre\n```\n\n    # indenté : du code\n\n~~~md\n## non plus\n~~~\n\n## Aussi vrai\n"
        #expect(titres(s) == ["Vrai", "Aussi vrai"])
    }

    @Test func titresVidesIgnores() {
        #expect(titres("# A\n\n#\n\n## \n\n## B\n") == ["A", "B"])
    }

    @Test func enTeteYAMLIgnore() {
        #expect(titres("---\ntitle: Page\n---\n# Vrai titre\n") == ["Vrai titre"])
    }

    /// Règle retenue (comme GitHub) : un titre dans une citation, un encadré ou une liste est dans le plan.
    @Test func titresDansCitationEncadreEtListe() {
        #expect(titres("> # Dans une citation\n") == ["Dans une citation"])
        #expect(titres("> [!NOTE]\n> ## Dans un encadré\n") == ["Dans un encadré"])
        #expect(titres("- élément\n  ## Dans une liste\n") == ["Dans une liste"])
        let s = "- # Titre\n* ## Sous-titre\n1. # Numéroté\n- #\n"
        let p = plan(s)
        #expect(p.map(\.title) == ["Titre", "Sous-titre", "Numéroté"])
        #expect(p.map(\.level) == [1, 2, 1])
        #expect(p[0].lineStart == 0)
        #expect(p[0].textStart == (s as NSString).range(of: "Titre").location)
        #expect(p[1].textStart == (s as NSString).range(of: "Sous-titre").location)
        #expect(p[2].textStart == (s as NSString).range(of: "Numéroté").location)
    }

    /// Un titre dans un bloc repliable fermé n'est pas affiché : il n'est pas dans le plan.
    @Test func titreDansUnRepliableFerme() {
        let s = "# Haut\n\n<details>\n<summary>Plus</summary>\n\n## Caché\n\n</details>\n\n## Bas\n"
        #expect(plan(s, open: false).map(\.title) == ["Haut", "Bas"])
        #expect(plan(s, open: true).map(\.title) == ["Haut", "Caché", "Bas"])
    }

    @Test func pageSansTitre() {
        #expect(plan("Juste du texte\n\n- une liste\n").isEmpty)
        #expect(plan("").isEmpty)
    }

    @Test func sectionCourante() {
        let p = plan("Intro\n\n# A\n\ntexte\n\n## B\n\ntexte\n")
        #expect(Outline.section(at: 0, in: p) == nil, "avant le premier titre")
        #expect(Outline.section(at: p[0].lineStart, in: p) == 0)
        #expect(Outline.section(at: p[1].lineStart - 1, in: p) == 0)
        #expect(Outline.section(at: p[1].lineStart, in: p) == 1)
        #expect(Outline.section(at: 10_000, in: p) == 1)
        #expect(Outline.section(at: 3, in: []) == nil)
    }
}
