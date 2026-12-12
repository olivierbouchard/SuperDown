import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Taper le début d'un élément juste sous une liste, après une seule ligne vide cachée (Entrée deux fois, puis
/// `- `), retire cette ligne vide : le fichier garde une liste serrée, comme à l'écran (issue #23).
@MainActor @Suite struct ListeRepriseEditeurTests {
    /// La page contient `avant`, le curseur à la place de `|` ; après la frappe, elle contient `apres`, curseur au `|`.
    func verifie(_ avant: String, _ frappe: String, _ apres: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let (texte, curseur) = sansBarre(avant)
        let e = editeur(texte, caret: curseur)
        e.taper(frappe)
        let (attendu, place) = sansBarre(apres)
        #expect(Array(e.text.utf8) == Array(attendu.utf8), "\(avant.debugDescription) → \(e.text.debugDescription)", sourceLocation: sourceLocation)
        #expect(e.textView.selectedRange() == NSRange(location: place, length: 0), "curseur, \(avant.debugDescription)", sourceLocation: sourceLocation)
    }

    /// `¦` marque le curseur (la barre `|` sert aux tableaux).
    func sansBarre(_ s: String) -> (String, Int) {
        let r = (s as NSString).range(of: "¦")
        precondition(r.location != NSNotFound)
        return ((s as NSString).replacingCharacters(in: r, with: ""), r.location)
    }

    @Test func entreeDeuxFoisPuisTiret() {
        let e = editeur("")
        e.taper("- a\nb\n\n- c")
        #expect(e.text == "- a\n- b\n- c")
        #expect(e.textView.selectedRange() == NSRange(location: 11, length: 0))
    }

    @Test func tousLesMarqueursSousUneListeAPuces() {
        for (frappe, debut) in [("- ", "- "), ("* ", "- "), ("+ ", "- "), ("- [ ] ", "- [ ] ")] {
            verifie("- a\n- b\n\n¦", frappe, "- a\n- b\n\(debut)¦")
        }
    }

    @Test func tousLesMarqueursSousDesCasesACocher() {
        for (frappe, debut) in [("[] ", "- [ ] "), ("[ ] ", "- [ ] "), ("[x] ", "- [x] "), ("- [ ] ", "- [ ] "), ("- ", "- ")] {
            verifie("- [ ] a\n\n¦", frappe, "- [ ] a\n\(debut)¦")
        }
    }

    /// Q186 : la case à cocher rejoint aussi une liste à puces.
    @Test func caseSousUneListeAPuces() {
        for (frappe, debut) in [("[] ", "- [ ] "), ("[ ] ", "- [ ] "), ("[x] ", "- [x] "), ("[X] ", "- [x] ")] {
            verifie("- a\n- b\n\n¦", frappe, "- a\n- b\n\(debut)¦")
        }
        verifie("- [ ] a\n- b\n\n¦", "[x] ", "- [ ] a\n- b\n- [x] ¦")
        verifie("- a\n\n¦texte", "[] ", "- a\n- [ ] ¦texte")
    }

    @Test func entreeDeuxFoisPuisCaseDansUneListeAPuces() {
        let e = editeur("")
        e.taper("- a\nb\n\n[] c")
        #expect(e.text == "- a\n- b\n- [ ] c")
        #expect(e.textView.selectedRange() == NSRange(location: 15, length: 0))
    }

    @Test func caseSousUneListeDeCases() {
        verifie("- [ ] a\n- [x] b\n\n¦", "[] c", "- [ ] a\n- [x] b\n- [ ] c¦")
    }

    @Test func puceSousUneListeDeCases() {
        verifie("- [ ] a\n- [x] b\n\n¦", "- c", "- [ ] a\n- [x] b\n- c¦")
    }

    @Test func caseSousUneListeImbriquee() {
        verifie("- a\n  - b\n\n¦", "[] c", "- a\n  - b\n- [ ] c¦")
        // La liste de premier niveau est numérotée : sa sous-liste à puces ou de cases ne compte pas.
        for avant in ["1. a\n   - b", "1. a\n   - [ ] b"] {
            verifie(avant + "\n\n¦", "[] c", avant + "\n\n- [ ] c¦")
        }
    }

    @Test func caseSeuleLaLigneConcerneeChange() {
        verifie("# T\n\n\n\n- a\n\n- b\n\n¦\n\nfin  \n\n- z\n\n- y\n", "[] c",
                "# T\n\n\n\n- a\n\n- b\n- [ ] c¦\n\nfin  \n\n- z\n\n- y\n")
        verifie("x\r\n\r\n- a\r\n\r\n¦", "[] b", "x\r\n\r\n- a\r\n- [ ] b¦")
    }

    @Test func caseSousUneLigneVideVisibleNeBougePas() {
        verifie("- a\n\n\n¦texte", "[] ", "- a\n\n\n- [ ] ¦texte")
        verifie("- a\n\n\n\n¦", "[] b", "- a\n\n\n\n- [ ] b¦")
    }

    @Test func casesACocherEtNumeros() {
        verifie("- [ ] a\n\n¦", "- [ ] b", "- [ ] a\n- [ ] b¦")
        verifie("- [x] a\n\n¦", "- b", "- [x] a\n- b¦")
        verifie("1. a\n2. b\n\n¦", "3. c", "1. a\n2. b\n3. c¦")
        verifie("1) a\n\n¦", "2) b", "1) a\n2) b¦")
    }

    @Test func entreeDeuxFoisDansUneListeNumerotee() {
        let e = editeur("")
        e.taper("1. a\nb\n\n3. c")
        #expect(e.text == "1. a\n2. b\n3. c")
    }

    @Test func apresUneSousListeOuUnBlocDeLElement() {
        for avant in [
            "- a\n  - b",
            "- a\n  1. b",
            "- a\n\n  suite",
            "- a\n\n  ```\n  x\n  ```",
            "- a\n\n  > q",
            "- a\n  - b\n\n    suite",
        ] {
            verifie(avant + "\n\n¦", "- c", avant + "\n- c¦")
        }
    }

    @Test func leResteDuFichierNeBougePas() {
        verifie("# T\n\n\n\n- a\n\n- b\n\n¦\n\nfin  \n\n- z\n\n- y\n", "- c",
                "# T\n\n\n\n- a\n\n- b\n- c¦\n\nfin  \n\n- z\n\n- y\n")
    }

    @Test func auMilieuDUneListe() {
        let e = editeur("- a\n- \n- c", caret: 6)
        e.taper("\n")
        #expect(e.text == "- a\n\n\n- c")
        e.taper("- b")
        #expect(e.text == "- a\n- b\n- c")
        #expect(e.textView.selectedRange() == NSRange(location: 7, length: 0))
    }

    @Test func devantUnTexteDejaEcrit() {
        verifie("- a\n\n¦texte ", "- ", "- a\n- ¦texte ")
    }

    @Test func finsDeLigneWindows() {
        verifie("x\r\n\r\n- a\r\n\r\n¦", "- b", "x\r\n\r\n- a\r\n- b¦")
    }

    @Test func casQuiNeBougentPas() {
        for (avant, frappe, debut) in [
            // Paragraphe, titre, citation, code ou tableau, puis liste.
            ("para", "- ", "- "), ("# T", "- ", "- "), ("> q", "- ", "- "), ("```\n- x\n```", "- ", "- "),
            ("| - a |\n| --- |", "- ", "- "),
            // Types différents.
            ("- a", "1. ", "1. "), ("1. a", "- ", "- "), ("1. a", "[] ", "- [ ] "), ("1. a", "2) ", "2) "),
            ("- a\n  1. b", "1. ", "1. "), ("* a", "- ", "- "), ("+ a", "- ", "- "),
            // Une case à cocher sous une liste numérotée ou d'une autre puce.
            ("1) a", "[x] ", "- [x] "), ("* a", "[] ", "- [ ] "), ("+ [ ] a", "[] ", "- [ ] "),
            ("> - a", "[] ", "- [ ] "), ("para", "[] ", "- [ ] "), ("- a\n\npara", "[] ", "- [ ] "),
            // Liste puis autre bloc que la liste.
            ("- a", "# ", "# "), ("- a", "\" ", "> "),
            // Liste, puis paragraphe, puis liste.
            ("- a\n\npara", "- ", "- "),
            // Liste dans une citation.
            ("> - a", "- ", "- "),
            // Une puce écrite dans le code d'un élément numéroté ne compte pas.
            ("1. a\n\n   ```\n   - x\n   ```", "- ", "- "),
        ] {
            verifie(avant + "\n\n¦", frappe, avant + "\n\n\(debut)¦")
        }
    }

    @Test func citationSousUneListeNeBougePas() {
        verifie("- a\n\n> ¦", "- ", "- a\n\n> - ¦")
    }

    /// La ligne cachée juste au-dessus n'est pas vide (fin d'un bloc de code) : elle reste.
    @Test func finDeBlocDeCodeGardee() {
        verifie("- a\n\n  ```\n  x\n  ```\n¦texte", "- ", "- a\n\n  ```\n  x\n  ```\n- ¦texte")
    }

    @Test func ligneVideVisibleNeBougePas() {
        verifie("- a\n\n\n¦texte", "- ", "- a\n\n\n- ¦texte")
        verifie("- a\n\n\n\n¦", "- b", "- a\n\n\n\n- b¦")
    }

    @Test func sansLigneVideRienNeChange() {
        verifie("- a¦", "\nb", "- a\n- b¦")
        verifie("¦", "- b", "- b¦")
        verifie("\n¦", "- b", "\n- b¦")
    }

    @Test func espaceDansUnElementVideDejaLa() {
        verifie("- a\n\n- ¦", " ", "- a\n\n- ¦")
    }

    @Test func texteSousUneListeNeBougePas() {
        verifie("- a\n\n¦", "mot - ", "- a\n\nmot - ¦")
        verifie("- a\n\n¦", "-x ", "- a\n\n-x ¦")
    }

    /// La ligne vide part avec la seconde modification du raccourci : la défaire seule la ramène, avec les
    /// symboles tapés en texte.
    @Test func ligneVideRetireeAvecLeRaccourci() throws {
        let source = "- a\n- b\n\n-"
        let edits = try #require(EditRules.typed(" ", at: 10, in: Analyzer.analyze(source as NSString)))
        #expect(edits.count == 2)
        let literal = edits[0].applied(to: source)
        #expect(literal == "- a\n- b\n\n\\- ")
        #expect(edits[1].applied(to: literal) == "- a\n- b\n- ")
        #expect(edits[1].caret == 10)
    }

    @Test func uneSeuleAnnulationRamene() {
        let avant = "- a\n- b\n\n"
        let e = editeur(avant, caret: 9)
        let undo = UndoManager()
        undo.groupsByEvent = false
        e.undoManagerProvider = { undo }
        undo.beginUndoGrouping()
        e.textView.insertText("-", replacementRange: NSRange(location: NSNotFound, length: 0))
        undo.endUndoGrouping()
        #expect(e.text == "- a\n- b\n\n-")
        undo.beginUndoGrouping()
        e.textView.insertText(" ", replacementRange: NSRange(location: NSNotFound, length: 0))
        undo.endUndoGrouping()
        #expect(e.text == "- a\n- b\n- ")
        #expect(e.textView.selectedRange() == NSRange(location: 10, length: 0))
        undo.undo()
        // La frappe de l'espace, raccourci compris, se défait d'un coup : la ligne vide revient avec le reste.
        #expect(e.text == "- a\n- b\n\n-")
        #expect(e.textView.selectedRange() == NSRange(location: 10, length: 0))
        undo.redo()
        #expect(e.text == "- a\n- b\n- ")
        #expect(e.textView.selectedRange() == NSRange(location: 10, length: 0))
    }
}
