import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

@MainActor
extension EditorController {
    /// Tape comme au clavier : chaque caractère passe par `insertText`, Entrée par `doCommand`.
    func taper(_ s: String) {
        for ch in s {
            if ch == "\n" { textView.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
            else { textView.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0)) }
        }
    }
}

@MainActor @Suite struct GestesTests {
    @Test func raccourcisEnTapant() {
        let e = editeur("")
        e.taper("# Titre\n- un\ndeux\n\n[] tâche **gras** x 2*3*4")
        #expect(e.text == "# Titre\n\n- un\n- deux\n- [ ] tâche **gras** x 2*3*4")
    }

    @Test func grasAuClavier() {
        let e = editeur("un mot ici")
        e.textView.setSelectedRange(NSRange(location: 3, length: 3))
        e.textView.toggleBoldMarkdown(nil)
        #expect(e.text == "un **mot** ici")
        #expect(e.textView.selectedRange() == NSRange(location: 5, length: 3))
        e.textView.toggleBoldMarkdown(nil)
        #expect(e.text == "un mot ici")
    }

    @Test func grasSansSelectionPuisFrappe() {
        let e = editeur("a ", caret: 2)
        e.textView.toggleBoldMarkdown(nil)
        e.taper("gras")
        #expect(e.text == "a **gras**")
    }

    @Test func tabulationDansUneListe() {
        let e = editeur("- a\n- b", caret: 6)
        e.textView.insertTab(nil)
        #expect(e.text == "- a\n  - b")
        e.textView.insertBacktab(nil)
        #expect(e.text == "- a\n- b")
    }

    @Test func menuSlashChoisitUnTitre() {
        let e = editeur("")
        e.taper("/h2")
        #expect(e.slash != nil)
        #expect(e.slash?.selectedItem?.id == "h2")
        e.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(e.slash == nil)
        #expect(e.text == "## ")
        e.taper("Section")
        #expect(e.text == "## Section")
    }

    @Test func menuSlashSurUneLigneAvecTexteAjouteDessous() {
        let e = editeur("abc", caret: 3)
        e.taper("/todo\n")
        #expect(e.text == "abc\n\n- [ ] ")
    }

    @Test func menuSlashSeFermeSansResultat() {
        let e = editeur("")
        e.taper("/zzz")
        #expect(e.slash == nil)
        #expect(e.text == "/zzz")
        e.taper("")
        let f = editeur("")
        f.taper("/h")
        f.textView.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(f.slash == nil && f.text == "/h")
    }

    @Test func dupliquerEtCocher() {
        let e = editeur("- [ ] a", caret: 7)
        e.duplicateBlock()
        #expect(e.text == "- [ ] a\n- [ ] a")
        #expect(e.toggleTaskAtCaret())
        #expect(e.text == "- [ ] a\n- [x] a")
    }

    @Test func texteFantome() {
        let e = editeur("")
        e.updatePlaceholder()
        #expect(!e.placeholderLabel.isHidden)
        e.taper("# ")
        #expect(!e.placeholderLabel.isHidden)
        e.taper("T")
        #expect(e.placeholderLabel.isHidden)
    }

    @Test func positionTexteFantomeSurCurseur() {
        func verifierAlignement(_ e: EditorController, cas: String) {
            let w = e.dansUneFenetre()
            w.makeFirstResponder(e.textView)
            e.updatePlaceholder()
            #expect(!e.placeholderLabel.isHidden, "[\(cas)] le texte fantôme doit être visible")
            let caret = e.caretRect()
            let diffY = abs(e.placeholderLabel.frame.midY - caret.midY)
            #expect(diffY <= 1.5, "[\(cas)] le texte fantôme (y=\(e.placeholderLabel.frame.midY)) doit être sur la ligne du curseur (y=\(caret.midY)), écart: \(diffY)")
            #expect(e.placeholderLabel.frame.minX >= caret.maxX - 1, "[\(cas)] le texte fantôme doit être après le curseur")
            _ = w
        }

        // 1. Document simple vide
        let e1 = editeur("")
        verifierAlignement(e1, cas: "document simple vide")

        // 2. Ligne vide après paragraphe à la fin du document
        let e2 = editeur("Texte\n\n", caret: 7)
        verifierAlignement(e2, cas: "ligne vide après paragraphe")

        // 3. Ligne vide au milieu d'un document
        let e3 = editeur("Ligne 1\n\n\nLigne 3", caret: 9)
        verifierAlignement(e3, cas: "ligne vide au milieu")

        // 4. Page avec en-tête YAML
        let yaml = "---\nicon: 📝\n---\n"
        let e4 = editeur(yaml, caret: (yaml as NSString).length)
        verifierAlignement(e4, cas: "page avec YAML")

        // 5. Page avec marge verticale (comme dans un Space avec icône/couverture)
        let e5 = editeur(yaml, caret: (yaml as NSString).length)
        e5.textView.verticalInset = 140
        verifierAlignement(e5, cas: "YAML avec verticalInset 140")

        // 6. Titre vide
        let e6 = editeur("# ", caret: 2)
        verifierAlignement(e6, cas: "titre vide")

        // 7. Redimensionnement de la fenêtre
        let e7 = editeur("")
        let w7 = e7.dansUneFenetre(hauteur: 800)
        w7.makeFirstResponder(e7.textView)
        e7.updatePlaceholder()
        let xAvant = e7.placeholderLabel.frame.origin.x
        // Redimensionnement de la fenêtre de 900 à 1200
        w7.setContentSize(NSSize(width: 1200, height: 800))
        e7.scrollView.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        e7.textView.setFrameSize(NSSize(width: 1200, height: 800))
        let caret7 = e7.caretRect()
        let diffY7 = abs(e7.placeholderLabel.frame.midY - caret7.midY)
        let attenduX = e7.textView.textContainerOrigin.x + (e7.textView.textContainer?.lineFragmentPadding ?? 0) + 3
        #expect(diffY7 <= 1.5, "[redimensionnement] texte fantôme aligné en Y")
        #expect(abs(e7.placeholderLabel.frame.minX - attenduX) <= 1.5,
                "[redimensionnement] texte fantôme suit la nouvelle marge horizontale")
        #expect(e7.placeholderLabel.frame.origin.x != xAvant, "[redimensionnement] l'abscisse a changé")
        _ = w7
    }

    @Test func collerSansMiseEnForme() {
        let e = editeur("")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("*pas italique*", forType: .string)
        e.textView.pasteAsPlainText(nil)
        #expect(e.text == "\\*pas italique\\*")
    }

    @Test func blocRepliableAuClavierEtCommandes() {
        let e = editeur("")
        e.taper("> ")
        e.updatePlaceholder()
        #expect(!e.placeholderLabel.isHidden)
        e.taper("Titre\nContenu")
        let attendu = "<details>\n<summary>Titre</summary>\n\nContenu\n\n</details>"
        #expect(e.text == attendu)
        #expect(e.analysis.styles[1].marker == .toggle(open: true))

        var modifie = false
        e.onChange = { modifie = true }
        #expect(e.toggleAtCaret())
        #expect(e.analysis.styles[1].marker == .toggle(open: false))
        #expect(e.text == attendu && !modifie)

        e.toggleAllFolds()
        #expect(e.analysis.styles[1].marker == .toggle(open: true))
        e.toggleAllFolds()
        #expect(e.analysis.styles[1].marker == .toggle(open: false))

        // Une sélection dans le corps (comme ⌘F) déplie le bloc sans toucher au fichier.
        let posContenu = (attendu as NSString).range(of: "Contenu")
        e.textView.setSelectedRanges([NSValue(range: posContenu)], affinity: .downstream, stillSelecting: false)
        #expect(e.analysis.styles[1].marker == .toggle(open: true))
        #expect(e.text == attendu && !modifie)
    }

    @Test func deplacerUnBlocDansLEditeur() {
        let e = editeur("Premier\n\nSecond", caret: 2)
        e.moveBlock(up: false)
        #expect(e.text == "Second\n\nPremier")
        #expect(e.textView.selectedRange().location == 10)
        e.moveBlock(up: true)
        #expect(e.text == "Premier\n\nSecond")
        #expect(e.textView.selectedRange().location == 2)

        // Une seule annulation ⌘Z annule le déplacement en une fois.
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        e.moveBlock(up: false)
        #expect(e.text == "Second\n\nPremier")
        undo.undo()
        #expect(e.text == "Premier\n\nSecond")
    }

    @Test func entreeSurUneLigneBarreeDansLEditeur() {
        let barree = "~~5. Sort des notes … avec un toggle.~~"
        let e = editeur(barree, caret: (barree as NSString).length)
        e.taper("\nSuite")
        #expect(e.text == barree + "\n\nSuite")
    }
}

@MainActor @Suite struct AffichageTests {
    /// Une ligne sans texte visible (élément de liste vide, titre vide) garde la hauteur d'une ligne normale.
    @Test func ligneVideGardeSaHauteur() throws {
        for texte in ["- a\n- ", "# ", "- [ ] ", "1. a\n2. "] {
            let e = editeur(texte)
            let l = e.analysis.lines.count - 1
            let start = e.analysis.lines.starts[l]
            let ps = try #require(e.textView.textStorage?.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle)
            #expect(ps.minimumLineHeight >= 16, "« \(texte) »")
        }
    }

    /// Pas de correcteur orthographique dans le code.
    @Test func pasDeCorrecteurDansLeCode() {
        let e = editeur("```\nprix.reduce\n```\n\nun `codé` ici")
        #expect(e.textView(e.textView, shouldSetSpellingState: 1, range: NSRange(location: 4, length: 11)) == 0)
        let inline = (e.text as NSString).range(of: "codé")
        #expect(e.textView(e.textView, shouldSetSpellingState: 1, range: inline) == 0)
        let ici = (e.text as NSString).range(of: "ici")
        #expect(e.textView(e.textView, shouldSetSpellingState: 1, range: ici) == 1)
    }
}
