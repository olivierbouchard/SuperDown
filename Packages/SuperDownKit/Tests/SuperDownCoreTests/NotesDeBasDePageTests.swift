import Foundation
import Testing
@testable import SuperDownCore

/// Les notes de bas de page de GitHub : un appel `[^1]` ou `[^nom]` dans le texte, une définition `[^1]: texte`
/// (audit MD-7, Q109).
@Suite struct NotesDeBasDePageTests {
    /// Les appels repérés : (position du `]` dessiné, numéro, texte de la note).
    func appels(_ a: Analysis) -> [(Int, Int, String)] {
        a.spans.compactMap {
            guard case .footnote(let n, let note) = $0.style else { return nil }
            return ($0.range.location, n, note)
        }
    }

    func position(_ s: String, _ cherche: String) -> Int { (s as NSString).range(of: cherche).location }

    // MARK: Analyse

    @Test func appelEtDefinition() {
        let s = "Texte[^1].\n\n[^1]: La note."
        let a = analyse(s)
        let trouves = appels(a)
        #expect(trouves.count == 1)
        #expect(trouves.first?.0 == position(s, "]"), "le `]` de l'appel porte le numéro")
        #expect(trouves.first?.1 == 1 && trouves.first?.2 == "La note.")
        #expect(a.styles[2].footnote == 1 && a.styles[2].footnoteFirst)
        #expect(a.styles[2].prefix == ("[^1]: " as NSString).length, "`[^1]: ` est caché comme un début de ligne")
        #expect(a.styles[0].footnote == nil)
        #expect(visible(s) == "Texte].\nLa note.", "symboles cachés : seul le `]` reste, sous le numéro")
        #expect(a.string as String == s, "l'analyse ne change jamais le texte")
    }

    @Test func lAppelEstUnSeulElementEffaceDUnCoup() {
        let s = "a[^12]b\n\n[^12]: n"
        let a = analyse(s)
        let el = a.elements.first { $0.whole == NSRange(location: 1, length: 5) }
        #expect(el?.content == NSRange(location: 5, length: 1))
        // Le curseur ne se pose jamais dans le libellé : avant l'appel ou après lui.
        #expect(a.hidden.normalize(3) == 1 && a.hidden.normalize(5) == 1)
    }

    @Test func numerotationDansLOrdreDesAppels() {
        let s = "A[^b] B[^a] C[^b]\n\n[^a]: na\n[^b]: nb"
        let a = analyse(s)
        #expect(appels(a).map(\.1) == [1, 2, 1], "numérotés dans l'ordre des appels, quel que soit le libellé")
        #expect(appels(a).map(\.2) == ["nb", "na", "nb"])
        #expect(a.styles[2].footnote == 2 && a.styles[2].footnoteFirst)
        #expect(a.styles[3].footnote == 1 && a.styles[3].footnoteFirst)
    }

    @Test func definitionSurPlusieursLignes() {
        let s = "x[^1]\n\n[^1]: début\n  suite indentée\nsuite paresseuse\n\nAutre paragraphe"
        let a = analyse(s)
        #expect((2...4).allSatisfy { a.styles[$0].footnote == 1 })
        #expect(a.styles[2].footnoteFirst && !a.styles[3].footnoteFirst && !a.styles[4].footnoteFirst)
        #expect(a.styles[3].prefix == 2, "l'indentation de la suite est cachée")
        #expect(a.styles[6].footnote == nil, "une ligne vide finit la note")
        #expect(appels(a).first?.2 == "début suite indentée suite paresseuse")
    }

    @Test func deuxDefinitionsQuiSeSuivent() {
        let a = analyse("a[^1] b[^2]\n\n[^1]: un\n[^2]: deux")
        #expect(a.styles[2].footnote == 1 && a.styles[3].footnote == 2 && a.styles[3].footnoteFirst)
        #expect(appels(a).map(\.2) == ["un", "deux"])
    }

    @Test func pasDansLeCode() {
        let s = "`[^1]` et\n\n```\nx[^1]\n[^1]: pas une note\n```\n\n    [^1]: code indenté\n\n\\[^1] échappé"
        let a = analyse(s)
        #expect(appels(a).isEmpty)
        #expect(a.styles.allSatisfy { $0.footnote == nil })
        // Une vraie définition, mais seuls des appels dans le code.
        let b = analyse("`[^1]`\n\n[^1]: n")
        #expect(appels(b).isEmpty && b.styles[2].footnote == nil)
    }

    @Test func appelEchappeResteDuTexte() {
        let s = "x[^1] et \\[^1]\n\n[^1]: n"
        let a = analyse(s)
        #expect(appels(a).count == 1)
        #expect(visible(s).hasPrefix("x] et [^1]"), "la barre oblique est cachée, l'appel échappé reste écrit")
    }

    @Test func libellesNommesSansTenirCompteDeLaCasse() {
        let s = "Voir[^note-longue] et[^Note-Longue].\n\n[^NOTE-longue]: Texte"
        let a = analyse(s)
        #expect(appels(a).map(\.1) == [1, 1])
        #expect(visible(s) == "Voir] et].\nTexte")
    }

    @Test func appelSansDefinitionResteDuTexte() {
        let s = "Sans définition[^1] reste. Un [^lien](http://x) aussi."
        let a = analyse(s)
        #expect(appels(a).isEmpty)
        #expect(visible(s).hasPrefix("Sans définition[^1] reste."))
        #expect(a.spans.contains { $0.style == .link("http://x") })
        // À côté d'une note définie aussi.
        let b = analyse("a[^1] b[^2]\n\n[^1]: n")
        #expect(appels(b).map(\.1) == [1])
        #expect(visible("a[^1] b[^2]\n\n[^1]: n").hasPrefix("a] b[^2]"))
    }

    @Test func definitionSansAppelResteDuTexte() {
        let s = "[^1]: seule"
        let a = analyse(s)
        #expect(a.styles[0].footnote == nil && a.styles[0].prefix == 0)
        #expect(visible(s) == s)
    }

    /// Sans précaution, cmark lit `[^1]: http://…` comme une définition de lien, et l'appel comme un lien.
    @Test func definitionQuiRessembleAUnLienParReference() {
        let s = "Voir[^1].\n\n[^1]: https://example.com"
        let a = analyse(s)
        #expect(appels(a).map(\.2) == ["https://example.com"])
        // Le seul lien est l'adresse écrite dans la note (Q152), jamais l'appel `[^1]`.
        let liens = a.spans.filter { if case .link = $0.style { true } else { false } }
        #expect(liens.map { (s as NSString).substring(with: $0.range) } == ["https://example.com"])
        #expect(liens.allSatisfy { a.isBareAutolink($0) })
        #expect(a.styles[2].footnote == 1)
    }

    @Test func definitionHorsDuPremierNiveauIgnoree() {
        let a = analyse("x[^1]\n\n> [^1]: citée\n\n- [^1]: dans une liste")
        #expect(appels(a).isEmpty)
        #expect(a.styles.allSatisfy { $0.footnote == nil })
    }

    @Test func premiereDefinitionGagne() {
        let a = analyse("x[^1]\n\n[^1]: première\n\n[^1]: seconde")
        #expect(appels(a).map(\.2) == ["première"])
        #expect(a.styles[2].footnote == 1 && a.styles[4].footnote == nil)
    }

    @Test func appelDansUnTitreUneListeUneCitationUnTableau() {
        let s = "# Titre[^1]\n\n- élément[^1]\n\n> cité[^1]\n\n| a |\n| - |\n| b[^1] |\n\n[^1]: n"
        #expect(appels(analyse(s)).count == 4)
    }

    @Test func appelDansUneDefinition() {
        let a = analyse("x[^1]\n\n[^1]: voir[^2]\n[^2]: autre")
        #expect(appels(a).map(\.1) == [1, 2])
    }

    @Test func finsDeLigneWindows() {
        let s = "x[^1]\r\n\r\n[^1]: a\r\n  b"
        let a = analyse(s)
        #expect(a.styles[2].footnote == 1 && a.styles[3].footnote == 1)
        #expect(appels(a).first?.2 == "a b")
    }

    // MARK: Aller et retour

    @Test func allerALaDefinitionEtRevenirAuPremierAppel() {
        let s = "a[^x] b[^y] c[^x]\n\n[^y]: Y\n[^x]: X"
        let a = analyse(s)
        #expect(Footnotes.definitionLine(number: 1, in: a) == 3)
        #expect(Footnotes.definitionLine(number: 2, in: a) == 2)
        #expect(Footnotes.definitionLine(number: 3, in: a) == nil)
        #expect(Footnotes.firstReference(number: 1, in: a) == NSRange(location: 1, length: 4), "le premier appel, en entier")
        #expect(Footnotes.firstReference(number: 2, in: a) == NSRange(location: 7, length: 4))
    }

    // MARK: Menu « / »

    @Test func insertionAuCurseurEtDefinitionEnFin() {
        let s = "Texte"
        let e = Footnotes.insertion(at: 5, in: analyse(s))
        let r = applique(e, a: s)
        #expect(r == "Texte[^1]\n\n[^1]: ")
        #expect(e.caret == (r as NSString).length, "le curseur dans la définition")
    }

    @Test func insertionSuitLesDefinitionsExistantes() {
        let s = "A B[^1]\n\n[^1]: a\n"
        let e = Footnotes.insertion(at: 1, in: analyse(s))
        let r = applique(e, a: s)
        #expect(r == "A[^2] B[^1]\n\n[^1]: a\n[^2]: \n")
        #expect(e.caret == (r as NSString).length - 1)
    }

    @Test func insertionProchainNumeroLibre() {
        let s = "x[^nom] y[^3]\n\n[^nom]: a\n\n[^3]: b"
        let r = applique(Footnotes.insertion(at: 0, in: analyse(s)), a: s)
        #expect(r.hasPrefix("[^4]x[^nom]"))
        #expect(r.hasSuffix("[^3]: b\n[^4]: "))
    }

    @Test func insertionEnFinDeTexte() {
        let s = "Texte\r\n"
        let e = Footnotes.insertion(at: 5, in: analyse(s))
        #expect(applique(e, a: s) == "Texte[^1]\r\n\r\n[^1]: \r\n", "fins de ligne du fichier")
        let vide = Footnotes.insertion(at: 0, in: analyse(""))
        #expect(applique(vide, a: "") == "[^1]\n\n[^1]: ")
    }

    func applique(_ e: Edit, a s: String) -> String {
        let m = NSMutableString(string: s)
        for c in e.changes.reversed() { m.replaceCharacters(in: c.range, with: c.replacement) }
        return m as String
    }
}
