import Foundation
import Testing
@testable import SuperDownCore

// MARK: - Aides pour les tests de la poignée

/// Le bloc de la poignée quand le pointeur survole la ligne `l`.
func poignee(_ s: String, _ l: Int, open: Bool? = nil) -> HandleBlock? {
    EditRules.handleBlock(at: l, in: analyse(s, open: open))
}

/// Les endroits de dépôt du bloc de la ligne `l`, en `[before, level]`.
func endroits(_ s: String, _ l: Int, open: Bool? = nil) -> [[Int]] {
    let a = analyse(s, open: open)
    guard let b = EditRules.handleBlock(at: l, in: a) else { return [] }
    return EditRules.dropGaps(moving: b, in: a).map { [$0.before, $0.level] }
}

/// Dépose le bloc de la ligne `l` à l'endroit (`avant`, `niveau`) : le texte obtenu, `nil` si rien ne change.
/// Un endroit absent de `dropGaps` fait échouer le test.
func deposer(_ s: String, _ l: Int, avant: Int, niveau: Int = 0, caret: Int = 0, open: Bool? = nil,
             sourceLocation: SourceLocation = #_sourceLocation) -> String? {
    let a = analyse(s, open: open)
    guard let b = EditRules.handleBlock(at: l, in: a) else {
        Issue.record("pas de poignée sur la ligne \(l)", sourceLocation: sourceLocation)
        return "« pas de poignée »"
    }
    guard let g = EditRules.dropGaps(moving: b, in: a).first(where: { $0.before == avant && $0.level == niveau }) else {
        Issue.record("endroit (\(avant), \(niveau)) absent", sourceLocation: sourceLocation)
        return "« endroit absent »"
    }
    return EditRules.moveBlock(b, to: g, caret: caret, in: a)?.applied(to: s)
}

/// Le « + » sur le bloc de la ligne `l` (dessous, ou au-dessus avec ⌥) : texte et curseur.
func ajouter(_ s: String, _ l: Int, dessus: Bool = false, open: Bool? = nil) -> (String, Int)? {
    let a = analyse(s, open: open)
    guard let b = EditRules.handleBlock(at: l, in: a) else { return nil }
    let e = EditRules.addBlock(beside: b, above: dessus, text: "/", in: a)
    return (e.applied(to: s), e.caret)
}

// MARK: - Suites de tests

@Suite struct PoigneeTests {

    // MARK: A. Quel bloc a une poignée (handleBlock)

    /// Paragraphe, liste avec sous-élément et bloc de code avec ses clôtures.
    @Test func blocPoigneeDocumentSimple() {
        let s1 = "Para\n\n- a\n  - a1\n- b\n\n```\ncode\n```"
        #expect(poignee(s1, 0) == HandleBlock(lines: 0...0, firstVisibleLine: 0))
        #expect(poignee(s1, 1) == nil, "ligne vide cachée")
        #expect(poignee(s1, 2) == HandleBlock(lines: 2...3, firstVisibleLine: 2), "l'élément emmène son sous-élément")
        #expect(poignee(s1, 3) == HandleBlock(lines: 3...3, firstVisibleLine: 3))
        #expect(poignee(s1, 4) == HandleBlock(lines: 4...4, firstVisibleLine: 4))
        #expect(poignee(s1, 6) == nil, "clôture cachée")
        #expect(poignee(s1, 7) == HandleBlock(lines: 6...8, firstVisibleLine: 7), "le bloc de code entier, clôtures comprises")
    }

    /// Bloc repliable entier ou blocs dans son corps, selon qu'il est ouvert ou fermé.
    @Test func blocPoigneeRepliable() {
        let s2 = "Avant\n\n<details>\n<summary>T</summary>\n\nC\n\n</details>\n\nAprès"
        // Ouvert :
        #expect(poignee(s2, 3, open: true) == HandleBlock(lines: 2...7, firstVisibleLine: 3), "le repliable entier")
        #expect(poignee(s2, 5, open: true) == HandleBlock(lines: 5...5, firstVisibleLine: 5), "bloc dans le repliable")
        #expect(poignee(s2, 2, open: true) == nil)
        #expect(poignee(s2, 7, open: true) == nil)
        // Fermé :
        #expect(poignee(s2, 3, open: false) == HandleBlock(lines: 2...7, firstVisibleLine: 3))
        #expect(poignee(s2, 5, open: false) == nil, "corps caché")
    }

    /// Tableau, image, en-tête YAML et bloc vide.
    @Test func blocPoigneeTableauImageYamlEtVide() {
        let tab = "| a |\n|---|\n| b |\n\nP"
        #expect(poignee(tab, 0) == HandleBlock(lines: 0...2, firstVisibleLine: 0))
        #expect(poignee(tab, 2) == HandleBlock(lines: 0...2, firstVisibleLine: 0))
        #expect(poignee(tab, 1) == nil)
        #expect(poignee(tab, 4) == HandleBlock(lines: 4...4, firstVisibleLine: 4))

        let img = "Texte\n\n![](x.png)"
        #expect(poignee(img, 2) == HandleBlock(lines: 2...2, firstVisibleLine: 2))

        let yaml = "---\ntitle: x\n---\n\nTexte"
        #expect(poignee(yaml, 0) == nil)
        #expect(poignee(yaml, 1) == nil)
        #expect(poignee(yaml, 2) == nil)
        #expect(poignee(yaml, 4) == HandleBlock(lines: 4...4, firstVisibleLine: 4))

        #expect(poignee("", 0) == HandleBlock(lines: 0...0, firstVisibleLine: 0))
        #expect(poignee("A\n\n\n\nB", 2) == HandleBlock(lines: 2...2, firstVisibleLine: 2))
    }

    // MARK: B. Où déposer (dropGaps)

    /// Endroits de dépôt dans un document simple et conteneur associé.
    @Test func endroitsDocumentSimple() throws {
        let a = analyse("A\n\nB\n\nC")
        let b = try #require(EditRules.handleBlock(at: 2, in: a))
        let gaps = EditRules.dropGaps(moving: b, in: a)
        #expect(gaps.map { [$0.before, $0.level] } == [[0, 0], [2, 0], [4, 0], [5, 0]])
        #expect(gaps.allSatisfy { $0.container == .document })
        #expect(gaps.map { [$0.above, $0.below] } == [[nil, 0], [0, 2], [2, 4], [4, nil]])
    }

    /// Endroits de dépôt autour et à l'intérieur d'un repliable ouvert ou fermé.
    @Test func endroitsRepliable() throws {
        let s2 = "Avant\n\n<details>\n<summary>T</summary>\n\nC\n\n</details>\n\nAprès"

        // open: true, bloc ligne 0
        let aOpen = analyse(s2, open: true)
        let b0 = try #require(EditRules.handleBlock(at: 0, in: aOpen))
        let gapsOpen = EditRules.dropGaps(moving: b0, in: aOpen)
        #expect(gapsOpen.map { [$0.before, $0.level] } == [[0, 0], [2, 0], [5, 1], [7, 1], [9, 0], [10, 0]])
        let g51 = try #require(gapsOpen.first { $0.before == 5 && $0.level == 1 })
        let g71 = try #require(gapsOpen.first { $0.before == 7 && $0.level == 1 })
        let g90 = try #require(gapsOpen.first { $0.before == 9 && $0.level == 0 })
        let g20 = try #require(gapsOpen.first { $0.before == 2 && $0.level == 0 })
        #expect(g51.container == .toggle(0) && g51.above == 3 && g51.below == 5)
        #expect(g71.container == .toggle(0) && g71.above == 5 && g71.below == 9)
        #expect(g90.above == 5 && g90.below == 9)
        #expect(g20.above == 0 && g20.below == 3)

        // open: true, bloc ligne 3 (le repliable lui-même ne va pas dans son corps)
        #expect(endroits(s2, 3, open: true) == [[0, 0], [2, 0], [9, 0], [10, 0]])

        // open: false, bloc ligne 0 (pas de dépôt dans un repliable fermé)
        let aClosed = analyse(s2, open: false)
        let bClosed = try #require(EditRules.handleBlock(at: 0, in: aClosed))
        let gapsClosed = EditRules.dropGaps(moving: bClosed, in: aClosed)
        #expect(gapsClosed.map { [$0.before, $0.level] } == [[0, 0], [2, 0], [9, 0], [10, 0]])
        let gClosed90 = try #require(gapsClosed.first { $0.before == 9 && $0.level == 0 })
        #expect(gClosed90.above == 3)

        // Repliable vide
        let vide = "<details>\n<summary>T</summary>\n\n</details>\n\nX"
        let aVide = analyse(vide, open: true)
        let bVide = try #require(EditRules.handleBlock(at: 5, in: aVide))
        let gapsVide = EditRules.dropGaps(moving: bVide, in: aVide)
        #expect(gapsVide.map { [$0.before, $0.level] } == [[0, 0], [3, 1], [5, 0], [6, 0]])
        let gVide31 = try #require(gapsVide.first { $0.before == 3 && $0.level == 1 })
        #expect(gVide31.above == 1 && gVide31.below == 5)
    }

    /// Endroits de dépôt dans des listes, sous-listes et exclusion de l'en-tête YAML.
    @Test func endroitsListesEtYaml() throws {
        // Sous-liste
        let sub = "- a\n  - x\n  - y\n- b"
        let aSub = analyse(sub)
        let bSub = try #require(EditRules.handleBlock(at: 2, in: aSub))
        let gapsSub = EditRules.dropGaps(moving: bSub, in: aSub)
        #expect(gapsSub.map { [$0.before, $0.level] } == [[0, 0], [1, 1], [2, 1], [3, 0], [3, 1], [4, 0]])
        let lvl1Sub = gapsSub.filter { $0.level == 1 }
        #expect(lvl1Sub.allSatisfy { $0.container == .list(parentLine: 0) })

        // Un paragraphe ne va pas dans une sous-liste
        #expect(endroits("P\n\n- a\n  - x\n- b", 0) == [[0, 0], [2, 0], [4, 0], [5, 0]])

        // Un élément ne va pas dans ses propres sous-éléments
        let own = "- a\n  - x\n- b\n  - z"
        let aOwn = analyse(own)
        let bOwn = try #require(EditRules.handleBlock(at: 0, in: aOwn))
        let gapsOwn = EditRules.dropGaps(moving: bOwn, in: aOwn)
        #expect(gapsOwn.map { [$0.before, $0.level] } == [[0, 0], [2, 0], [3, 1], [4, 0], [4, 1]])
        let lvl1Own = gapsOwn.filter { $0.level == 1 }
        #expect(lvl1Own.allSatisfy { $0.container == .list(parentLine: 2) })

        // Jamais dans l'en-tête YAML
        #expect(endroits("---\ntitle: x\n---\n\nA\n\nB", 6) == [[4, 0], [6, 0], [7, 0]])
    }

    // MARK: C. Déposer (moveBlock)

    /// Déplacement dans un document simple : positions, neutralité à côté de soi, fins de fichier et CRLF.
    @Test func deposerDocumentSimple() throws {
        let s = "A\n\nB\n\nC"
        #expect(deposer(s, 2, avant: 0) == "B\n\nA\n\nC")
        #expect(deposer(s, 2, avant: 5) == "A\n\nC\n\nB")
        #expect(deposer(s, 0, avant: 5) == "B\n\nC\n\nA")
        #expect(deposer(s, 4, avant: 0) == "C\n\nA\n\nB")
        #expect(deposer(s, 2, avant: 2) == nil)
        #expect(deposer(s, 2, avant: 4) == nil)

        let t = "A\n\nB\n\nC\n\nD"
        #expect(deposer(t, 6, avant: 2) == "A\n\nD\n\nB\n\nC")
        let at = analyse(t)
        let b = try #require(EditRules.handleBlock(at: 6, in: at))
        let g = try #require(EditRules.dropGaps(moving: b, in: at).first(where: { $0.before == 2 && $0.level == 0 }))
        let edit = try #require(EditRules.moveBlock(b, to: g, caret: 0, in: at))
        for change in edit.changes {
            for p in [0, 3, 6] {
                #expect(NSIntersectionRange(change.range, NSRange(location: p, length: 1)).length == 0)
            }
        }

        #expect(deposer("A\n\nB\n", 0, avant: 3) == "B\n\nA\n")
        #expect(deposer("A\r\n\r\nB", 2, avant: 0) == "B\r\n\r\nA")
    }

    /// Décision du 2026-10-27 : un paragraphe déplacé dans le document garde ses espaces de tête (le fichier n'est
    /// jamais réécrit sans raison) ; déposé dans un conteneur, il en prend le retrait comme avant.
    @Test func deposerGardeLesEspacesDuParagraphe() throws {
        #expect(deposer("  A\n\nB", 0, avant: 3) == "B\n\n  A")
        #expect(deposer("A\n\n  B", 2, avant: 0) == "  B\n\nA")
        #expect(deposer("  ~~1\\. Un~~\n\n  2. Deux\n\nC", 0, avant: 5) == "  2. Deux\n\nC\n\n  ~~1\\. Un~~")
        #expect(deposer(" A\n   suite\n\nB", 0, avant: 4) == "B\n\n A\n   suite")
        // Sur place : rien ne change.
        #expect(deposer("  A\n\nB", 0, avant: 0) == nil)
        // Le curseur va au début de la ligne déplacée (les espaces d'un paragraphe ne sont pas cachés).
        let a = analyse("  A\n\nB")
        let b = try #require(EditRules.handleBlock(at: 0, in: a))
        let g = try #require(EditRules.dropGaps(moving: b, in: a).first(where: { $0.before == 3 }))
        #expect(EditRules.moveBlock(b, to: g, caret: 6, in: a)?.caret == 3)
        // Un élément de liste prend toujours le retrait de son conteneur.
        #expect(deposer("  - a\n\nP", 0, avant: 3) == "P\n\n- a")
        // Dans un repliable, le retrait du repliable s'applique comme avant.
        #expect(deposer("  A\n\n<details>\n<summary>T</summary>\n\nC\n\n</details>", 0, avant: 5, niveau: 1, open: true) ==
                "<details>\n<summary>T</summary>\n\nA\n\nC\n\n</details>")
    }

    /// Déplacement dans des listes simples, aérées, ou coupées par un paragraphe.
    @Test func deposerListes() {
        #expect(deposer("- a\n- b\n- c", 2, avant: 0) == "- c\n- a\n- b")
        #expect(deposer("- a\n- b\n- c", 0, avant: 3) == "- b\n- c\n- a")
        #expect(deposer("- a\n\n- b\n\n- c", 4, avant: 0) == "- c\n\n- a\n\n- b")
        #expect(deposer("- a\n- b\n\nP", 3, avant: 1) == "- a\n\nP\n\n- b")
        #expect(deposer("P\n\nQ\n\n- a", 4, avant: 2) == "P\n\n- a\n\nQ")
        // Le bloc part avec le plus petit des deux séparateurs qui l'entourent : la ligne vide sous P reste.
        #expect(deposer("P\n\n- a\n- b", 2, avant: 4) == "P\n\n- b\n- a")
    }

    /// Déplacement dans des listes numérotées : seuls les numéros nécessaires changent.
    @Test func deposerListesNumerotees() {
        #expect(deposer("1. a\n2. b\n3. c", 2, avant: 0) == "1. c\n1. a\n2. b")
        #expect(deposer("1. a\n2. b\n3. c", 0, avant: 3) == "1. b\n3. c\n1. a")
        #expect(deposer("1. a\n2. b\n3. c", 1, avant: 3) == "1. a\n3. c\n2. b")
        #expect(deposer("3. a\n4. b", 1, avant: 0) == "3. b\n3. a")
    }

    /// Issue #6 : une liste serrée reste serrée, sans espace en tête, après des déplacements enchaînés (deux de
    /// suite, partout) ; les numéros ne sont pas refaits, sauf celui de l'élément qui arrive en tête ou en part.
    @Test func deposerDansUneListeSerreeSansLigneVide() {
        let n = "1. ~~Un~~\n2. Deux\n3. ~~Trois~~\n4. ~~Quatre~~\n5. ~~Cinq~~\n"
        #expect(deposer(n, 3, avant: 2) == "1. ~~Un~~\n2. Deux\n4. ~~Quatre~~\n3. ~~Trois~~\n5. ~~Cinq~~\n")
        #expect(deposer(n, 2, avant: 4) == "1. ~~Un~~\n2. Deux\n4. ~~Quatre~~\n3. ~~Trois~~\n5. ~~Cinq~~\n")
        #expect(deposer(n, 3, avant: 0) == "1. ~~Quatre~~\n1. ~~Un~~\n2. Deux\n3. ~~Trois~~\n5. ~~Cinq~~\n")
        #expect(deposer("1. Un\n   suite\n2. Deux\n3. Trois", 3, avant: 2) == "1. Un\n   suite\n3. Trois\n2. Deux")
        let docs = [n, "1. Un\n   suite\n2. Deux\n3. ~~Trois~~\n", "1. Un\n2. Deux\n   - x\n3. Trois", "- a\n- b\n- c\n- d",
                    "- [ ] a\n- [x] b\n- [ ] c\n", "> - a\n> - b\n> - c\n", "1) a\n2) b\n3) c"]
        func lignesEnRetrait(_ t: String) -> Int { t.split(separator: "\n").filter { $0.hasPrefix(" ") }.count }
        func depots(_ t: String) -> [String] {
            let a = analyse(t)
            return (0..<a.lines.count).flatMap { l -> [String] in
                guard let b = EditRules.handleBlock(at: l, in: a), b.firstVisibleLine == l else { return [] }
                // Hors d'une citation, l'élément cité devient un paragraphe : une ligne vide l'en sépare (normal).
                return EditRules.dropGaps(moving: b, in: a).filter { a.styles[l].quote == 0 || $0.level > 0 }
                    .compactMap { EditRules.moveBlock(b, to: $0, caret: 0, in: a)?.applied(to: t) }
            }
        }
        for d in docs {
            for t1 in depots(d) {
                for t2 in [t1] + depots(t1) {
                    #expect(!t2.contains("\n\n"), "\(d.debugDescription) → \(t2.debugDescription)")
                    // Entrer dans une sous-liste ou en sortir change le retrait : seulement sans sous-liste.
                    if !d.contains("- x") { #expect(lignesEnRetrait(t2) == lignesEnRetrait(d), "\(d.debugDescription) → \(t2.debugDescription)") }
                }
            }
        }
    }

    /// Déplacement dans et hors des sous-listes avec adaptation du retrait.
    @Test func deposerSousListes() {
        let l = "- a\n  - x\n  - y\n- b"
        #expect(deposer(l, 2, avant: 1, niveau: 1) == "- a\n  - y\n  - x\n- b")
        #expect(deposer(l, 1, avant: 3, niveau: 0) == "- a\n  - y\n- x\n- b")
        #expect(deposer(l, 3, avant: 1, niveau: 1) == "- a\n  - b\n  - x\n  - y")
        #expect(deposer(l, 3, avant: 3, niveau: 1) == "- a\n  - x\n  - y\n  - b")
        #expect(deposer(l, 1, avant: 4, niveau: 0) == "- a\n  - y\n- b\n- x")
        #expect(deposer("10. a\n    - x\n- b", 2, avant: 1, niveau: 1) == "10. a\n    - b\n    - x")
        #expect(deposer("- a\n  - x\n    - x1\n- b", 1, avant: 3, niveau: 0) == "- a\n- x\n  - x1\n- b")
    }

    /// Déplacement dans et hors d'un bloc repliable, repliable vide ou imbriqué.
    @Test func deposerRepliables() {
        let s2 = "Avant\n\n<details>\n<summary>T</summary>\n\nC\n\n</details>\n\nAprès"
        #expect(deposer(s2, 0, avant: 5, niveau: 1, open: true) ==
                "<details>\n<summary>T</summary>\n\nAvant\n\nC\n\n</details>\n\nAprès")
        #expect(deposer(s2, 0, avant: 7, niveau: 1, open: true) ==
                "<details>\n<summary>T</summary>\n\nC\n\nAvant\n\n</details>\n\nAprès")
        #expect(deposer(s2, 9, avant: 5, niveau: 1, open: true) ==
                "Avant\n\n<details>\n<summary>T</summary>\n\nAprès\n\nC\n\n</details>")
        #expect(deposer(s2, 5, avant: 2, niveau: 0, open: true) ==
                "Avant\n\nC\n\n<details>\n<summary>T</summary>\n\n</details>\n\nAprès")
        #expect(deposer(s2, 5, avant: 9, niveau: 0, open: true) ==
                "Avant\n\n<details>\n<summary>T</summary>\n\n</details>\n\nC\n\nAprès")
        #expect(deposer(s2, 5, avant: 5, niveau: 1, open: true) == nil)
        #expect(deposer(s2, 5, avant: 7, niveau: 1, open: true) == nil)

        let vide = "<details>\n<summary>T</summary>\n\n</details>\n\nX"
        #expect(deposer(vide, 5, avant: 3, niveau: 1, open: true) ==
                "<details>\n<summary>T</summary>\n\nX\n\n</details>")

        let entier = "A\n\n<details>\n<summary>T</summary>\n\nC\n\n</details>"
        #expect(deposer(entier, 3, avant: 0, open: true) ==
                "<details>\n<summary>T</summary>\n\nC\n\n</details>\n\nA")

        let t = "<details>\n<summary>T</summary>\n\nC\n\n</details>\n\n<details>\n<summary>U</summary>\n\nD\n\n</details>"
        #expect(deposer(t, 8, avant: 3, niveau: 1, open: true) ==
                "<details>\n<summary>T</summary>\n\n<details>\n<summary>U</summary>\n\nD\n\n</details>\n\nC\n\n</details>")
    }

    /// Déplacement d'un bloc de code entier et d'un tableau entier.
    @Test func deposerCodeEtTableau() {
        #expect(deposer("```\nl1\nl2\n```\n\nA", 1, avant: 6) == "A\n\n```\nl1\nl2\n```")
        #expect(deposer("| a |\n|---|\n| b |\n\nP", 0, avant: 5) == "P\n\n| a |\n|---|\n| b |")
    }

    /// Position du curseur après le déplacement d'un bloc.
    @Test func curseurApresDepot() throws {
        // Bloc vers la fin, curseur hors du bloc
        let a1 = analyse("A\n\nB\n\nC")
        let b1 = try #require(EditRules.handleBlock(at: 2, in: a1))
        let g1 = try #require(EditRules.dropGaps(moving: b1, in: a1).first(where: { $0.before == 5 && $0.level == 0 }))
        let e1 = try #require(EditRules.moveBlock(b1, to: g1, caret: 0, in: a1))
        #expect(e1.caret == 6)
        #expect(e1.selectionLength == 0)

        // Curseur à l'intérieur du bloc déplacé
        let a2 = analyse("A\n\nBcd\n\nC")
        let b2 = try #require(EditRules.handleBlock(at: 2, in: a2))
        let g2 = try #require(EditRules.dropGaps(moving: b2, in: a2).first(where: { $0.before == 0 && $0.level == 0 }))
        let e2 = try #require(EditRules.moveBlock(b2, to: g2, caret: 5, in: a2))
        #expect(e2.caret == 2)

        // Élément de liste déplacé en tête
        let a3 = analyse("- a\n- b")
        let b3 = try #require(EditRules.handleBlock(at: 1, in: a3))
        let g3 = try #require(EditRules.dropGaps(moving: b3, in: a3).first(where: { $0.before == 0 && $0.level == 0 }))
        let e3 = try #require(EditRules.moveBlock(b3, to: g3, caret: 0, in: a3))
        #expect(e3.caret == 2)
    }

    // MARK: C bis. Citations

    /// Un bloc qui est une citation garde ses `>` partout où il va ; à sa place, rien ne change.
    @Test func deposerUneCitation() {
        let s = "- a\n\n> q\n> r"
        #expect(deposer(s, 2, avant: 0) == "> q\n> r\n\n- a")
        #expect(deposer(s, 2, avant: 2) == nil)
        #expect(deposer(s, 0, avant: 4) == "> q\n> r\n\n- a")
    }

    /// Une liste citée est un conteneur : ses éléments s'y réordonnent en gardant `> ` ; ils perdent `> ` seulement
    /// en sortant vers le document. Un bloc du document n'y entre pas (la citation se franchit d'un seul tenant).
    @Test func deposerDansUneListeCitee() throws {
        let s = "> - a\n> - b\n\nC"
        #expect(endroits(s, 0) == [[0, 0], [0, 1], [1, 1], [2, 1], [3, 0], [4, 0]])
        let a = analyse(s)
        let b = try #require(EditRules.handleBlock(at: 0, in: a))
        #expect(EditRules.dropGaps(moving: b, in: a).filter { $0.level == 1 }.allSatisfy { $0.container == .quote(startLine: 0) })
        #expect(deposer(s, 0, avant: 1, niveau: 1) == nil, "à sa place")
        #expect(deposer(s, 0, avant: 2, niveau: 1) == "> - b\n> - a\n\nC")
        #expect(deposer(s, 1, avant: 0, niveau: 1) == "> - b\n> - a\n\nC")
        #expect(deposer(s, 0, avant: 3, niveau: 0) == "> - b\n\n- a\n\nC", "sort de la citation vers le document")
        #expect(endroits("- x\n\n> - a\n> - b", 0) == [[0, 0], [2, 0], [4, 0]], "un bloc du document n'entre pas dans la citation")
    }

    /// Un sous-élément d'une liste citée garde la citation tant qu'il y reste.
    @Test func deposerUnSousElementCite() {
        let s = "> - a\n>   - x\n> - b\n\nC"
        #expect(endroits(s, 1) == [[0, 0], [0, 1], [1, 2], [2, 1], [2, 2], [3, 1], [4, 0], [5, 0]])
        #expect(deposer(s, 1, avant: 2, niveau: 1) == "> - a\n> - x\n> - b\n\nC")
        #expect(deposer(s, 1, avant: 1, niveau: 2) == nil, "à sa place")
        #expect(deposer(s, 1, avant: 4, niveau: 0) == "> - a\n> - b\n\n- x\n\nC")
    }

    /// Une citation qui commence par un paragraphe puis une liste : ses éléments s'y réordonnent ; un bloc posé
    /// contre le paragraphe en est séparé par une ligne `>` (une ligne vide finirait la citation).
    @Test func deposerDansUneCitationMixte() {
        let s = "> p\n> - a\n> - b\n\nC"
        #expect(endroits(s, 1) == [[0, 0], [0, 1], [1, 1], [2, 1], [3, 1], [4, 0], [5, 0]])
        #expect(deposer(s, 2, avant: 1, niveau: 1) == "> p\n> - b\n> - a\n\nC")
        #expect(deposer(s, 1, avant: 0, niveau: 1) == "> - a\n>\n> p\n> - b\n\nC")
        #expect(deposer(s, 1, avant: 4, niveau: 0) == "> p\n> - b\n\n- a\n\nC", "sort vers le document : perd `> `")
    }

    /// Citations imbriquées : réordonner garde `> > ` ; sortir juste à côté de la citation laisse une ligne vide
    /// entre le bloc et la citation, et ne prend pas le numéro d'une liste citée.
    @Test func sortirDUneCitationParSonBord() {
        let s = "> > - a\n> > - b\n\nC"
        #expect(deposer(s, 1, avant: 0, niveau: 1) == "> > - b\n> > - a\n\nC")
        #expect(deposer(s, 0, avant: 0) == "- a\n\n> > - b\n\nC")
        #expect(deposer(s, 1, avant: 3) == "> > - a\n\n- b\n\nC")
        #expect(deposer("> 1. a\n> 2. b\n\nC", 1, avant: 3) == "> 1. a\n\n2. b\n\nC")
        #expect(deposer("> 1. a\n> 2. b\n\nC", 1, avant: 0) == "2. b\n\n> 1. a\n\nC")
        // La liste citée qui suit n'est pas la sienne : son numéro ne change pas.
        #expect(deposer("1. a\n\n> 2. b\n\nC", 0, avant: 5) == "> 2. b\n\nC\n\n1. a")
    }

    /// Une citation dans un élément de liste (après une ligne vide) part avec l'élément.
    @Test func citationDansUnElementDeListe() {
        let s = "- a\n\n  > q\n- b"
        #expect(poignee(s, 0) == HandleBlock(lines: 0...2, firstVisibleLine: 0))
        #expect(deposer(s, 0, avant: 4) == "- b\n- a\n\n  > q")
    }

    /// ⌘⇧↑/↓ franchit une liste citée d'un seul tenant (décision 0.3.0, point 10) et réordonne toujours dedans.
    @Test func clavierEtCitations() {
        func bouge(_ s: String, _ p: Int, haut: Bool) -> String? {
            EditRules.moveBlock(selection: NSRange(location: p, length: 0), up: haut, in: analyse(s))?.applied(to: s)
        }
        #expect(bouge("- x\n\n> - a\n> - b", 0, haut: false) == "> - a\n> - b\n\n- x")
        #expect(bouge("> - a\n> - b", 0, haut: false) == "> - b\n> - a")
        #expect(bouge("> - a\n> - b\n\nC", 6, haut: true) == "> - b\n> - a\n\nC")
        #expect(bouge("- a\n\n  > q\n- b", 0, haut: false) == "- b\n- a\n\n  > q")
    }

    // MARK: D. Le « + » (addBlock)

    /// Ajout d'un bloc dessous ou au-dessus dans un document simple.
    @Test func ajouterBlocDocumentSimple() {
        #expect(ajouter("A\n\nB", 0)?.0 == "A\n\n/\n\nB" && ajouter("A\n\nB", 0)?.1 == 4)
        #expect(ajouter("A\n\nB", 2)?.0 == "A\n\nB\n\n/" && ajouter("A\n\nB", 2)?.1 == 7)
        #expect(ajouter("A\n\nB", 0, dessus: true)?.0 == "/\n\nA\n\nB" && ajouter("A\n\nB", 0, dessus: true)?.1 == 1)
        #expect(ajouter("A\n\nB", 2, dessus: true)?.0 == "A\n\n/\n\nB" && ajouter("A\n\nB", 2, dessus: true)?.1 == 4)
    }

    /// Ajout sous un élément de liste : nouvel élément de même sorte et niveau.
    @Test func ajouterBlocListes() {
        #expect(ajouter("- a\n- b", 0)?.0 == "- a\n- /\n- b" && ajouter("- a\n- b", 0)?.1 == 7)
        #expect(ajouter("- a\n- b", 1, dessus: true)?.0 == "- a\n- /\n- b" && ajouter("- a\n- b", 1, dessus: true)?.1 == 7)
        #expect(ajouter("1. a\n2. b", 0)?.0 == "1. a\n2. /\n2. b" && ajouter("1. a\n2. b", 0)?.1 == 9)
        #expect(ajouter("- [ ] a", 0)?.0 == "- [ ] a\n- [ ] /" && ajouter("- [ ] a", 0)?.1 == 15)

        // Sous-éléments
        #expect(ajouter("- a\n  - x\n- b", 0)?.0 == "- a\n  - x\n- /\n- b" && ajouter("- a\n  - x\n- b", 0)?.1 == 13)
        #expect(ajouter("- a\n  - x", 1)?.0 == "- a\n  - x\n  - /" && ajouter("- a\n  - x", 1)?.1 == 15)
    }

    /// Ajout dans ou après un repliable ouvert.
    @Test func ajouterBlocRepliable() {
        let s3 = "<details>\n<summary>T</summary>\n\nC\n\n</details>"
        #expect(ajouter(s3, 1, open: true)?.0 == "<details>\n<summary>T</summary>\n\nC\n\n</details>\n\n/" &&
                ajouter(s3, 1, open: true)?.1 == 48)
        #expect(ajouter(s3, 3, open: true)?.0 == "<details>\n<summary>T</summary>\n\nC\n\n/\n\n</details>" &&
                ajouter(s3, 3, open: true)?.1 == 36)
        #expect(ajouter(s3, 1, dessus: true, open: true)?.0 == "/\n\n<details>\n<summary>T</summary>\n\nC\n\n</details>" &&
                ajouter(s3, 1, dessus: true, open: true)?.1 == 1)
    }

    /// Blocs collés, blocs vides et fins de ligne Windows.
    @Test func ajouterBlocCasParticuliers() {
        // Collé au bloc suivant
        #expect(ajouter("P\n- a", 0)?.0 == "P\n\n/\n\n- a" && ajouter("P\n- a", 0)?.1 == 4)
        #expect(ajouter("P\n# H", 1, dessus: true)?.0 == "P\n\n/\n\n# H" && ajouter("P\n# H", 1, dessus: true)?.1 == 4)

        // Bloc vide
        #expect(ajouter("A\n\n\n\nB", 2)?.0 == "A\n\n/\n\nB" && ajouter("A\n\n\n\nB", 2)?.1 == 4)
        #expect(ajouter("A\n\n\n\nB", 2, dessus: true)?.0 == "A\n\n/\n\nB" && ajouter("A\n\n\n\nB", 2, dessus: true)?.1 == 4)
        #expect(ajouter("", 0)?.0 == "/" && ajouter("", 0)?.1 == 1)
        #expect(ajouter("- a\n- ", 1)?.0 == "- a\n- /" && ajouter("- a\n- ", 1)?.1 == 7)

        // Fins de ligne Windows
        #expect(ajouter("A\r\n\r\nB", 0)?.0 == "A\r\n\r\n/\r\n\r\nB" && ajouter("A\r\n\r\nB", 0)?.1 == 6)
    }
}
