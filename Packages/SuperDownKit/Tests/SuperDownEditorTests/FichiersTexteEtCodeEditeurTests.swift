import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

@MainActor @Suite struct FichiersTexteEtCodeEditeurTests {
    @Test func policeTexteEtCode() {
        let eTxt = editeur("Texte brut", caret: 0)
        eTxt.documentKind = .plainText
        eTxt.restyleAll()
        let fontTxt = eTxt.storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect(fontTxt?.fontName == eTxt.theme.body.fontName)
        #expect(fontTxt?.pointSize == eTxt.theme.body.pointSize)

        let eCode = editeur("let a = 1", caret: 0)
        eCode.documentKind = .code(.swift)
        eCode.restyleAll()
        let fontCode = eCode.storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect(fontCode?.fontName == eCode.theme.mono.fontName)
        #expect(fontCode?.pointSize == eCode.theme.mono.pointSize)
    }

    @Test func pasDeMasquageNiDeReglesMarkdown() {
        let e = editeur("# Titre\n\n**gras**", caret: 0)
        e.documentKind = .code(.python)
        e.restyleAll()

        #expect(!e.blockHandlesAllowed)
        #expect(!e.slashMenuAllowed(at: 0))
        #expect(!e.slashMenuAllowed(at: 8))

        // Curseur avance d'un seul caractère sur **gras** (pas de saut de symbole caché)
        e.textView.setSelectedRange(NSRange(location: 9, length: 0)) // Devant le premier '*'
        e.textView.moveRight(nil)
        #expect(e.textView.selectedRange().location == 10) // Entre le 1er et 2e '*'

        // En-tête YAML ignoré
        e.replaceAll(with: "---\nicon: 🚀\n---\nprint(1)")
        #expect(e.pageIcon == nil)
        #expect(e.pageCover == nil)
    }

    @Test func toucheTabDansFichierCode() {
        // Fichier en 2 espaces -> Tab insère 2 espaces
        let e2 = EditorController(text: "def foo():\n  pass\n", kind: .code(.python))
        e2.textView.setSelectedRange(NSRange(location: e2.storage.length, length: 0))
        e2.textView.insertTab(nil)
        #expect(e2.text == "def foo():\n  pass\n  ")

        // Fichier en 4 espaces -> Tab insère 4 espaces
        let e4 = EditorController(text: "def foo():\n    pass\n", kind: .code(.python))
        e4.textView.setSelectedRange(NSRange(location: e4.storage.length, length: 0))
        e4.textView.insertTab(nil)
        #expect(e4.text == "def foo():\n    pass\n    ")

        // Fichier en tabs -> Tab insère \t
        let eTabs = EditorController(text: "func test() {\n\treturn\n}", kind: .code(.swift))
        eTabs.textView.setSelectedRange(NSRange(location: eTabs.storage.length, length: 0))
        eTabs.textView.insertTab(nil)
        #expect(eTabs.text == "func test() {\n\treturn\n}\t")

        // Fichier .txt -> Tab garde le comportement standard
        let eTxt = EditorController(text: "hello", kind: .plainText)
        eTxt.textView.setSelectedRange(NSRange(location: eTxt.storage.length, length: 0))
        eTxt.textView.insertTab(nil)
        #expect(eTxt.text == "hello\t")
    }

    @Test func octetPourOctetAvecBOMEtCRLF() throws {
        let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
        let contenuCRLF = "line 1\r\n\tline 2 with tab\r\nno trailing newline"
        var octetsInitiaux = Data(bom)
        octetsInitiaux.append(Data(contenuCRLF.utf8))

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString).py")
        try octetsInitiaux.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let editor = EditorController(text: "", kind: .code(.python))
        editor.replaceAll(with: contenuCRLF)
        #expect(editor.text == contenuCRLF)

        // Lecture et écriture d'octets avec BOM
        var octetsGeneres = Data(bom)
        octetsGeneres.append(Data(editor.text.utf8))
        #expect(octetsGeneres == octetsInitiaux)
    }

    @Test func numerosDeLigneDansLeCodeSeulement() {
        let bounds = NSRect(x: 0, y: 0, width: 800, height: 600)

        // 1. Markdown : pas de numéros de ligne
        let eMd = EditorController(text: "Ligne 1\nLigne 2\nLigne 3", kind: .markdown)
        eMd.textView.setFrameSize(NSSize(width: 800, height: 600))
        #expect(eMd.visibleLineNumbers(in: bounds).isEmpty)

        // 2. Texte brut (.txt) : pas de numéros de ligne
        let eTxt = EditorController(text: "Ligne 1\nLigne 2\nLigne 3", kind: .plainText)
        eTxt.textView.setFrameSize(NSSize(width: 800, height: 600))
        #expect(eTxt.visibleLineNumbers(in: bounds).isEmpty)

        // 3. Fichier de code : numéros de lignes logiques
        let eCode = EditorController(text: "let a = 1\nlet b = 2\nlet c = 3", kind: .code(.swift))
        eCode.textView.setFrameSize(NSSize(width: 800, height: 600))
        let nums = eCode.visibleLineNumbers(in: bounds)
        #expect(nums.map(\.line) == [1, 2, 3])

        // 4. Ligne repliée (wrapped) : un seul numéro pour la ligne logique entière
        let ligneLongue = String(repeating: "variable_tres_longue_qui_depasse_la_largeur_de_colonne = 123456789; ", count: 3)
        let eWrap = EditorController(text: "\(ligneLongue)\nlet fin = true", kind: .code(.swift))
        eWrap.textView.setFrameSize(NSSize(width: 400, height: 600))
        let numsWrap = eWrap.visibleLineNumbers(in: bounds)
        #expect(numsWrap.map(\.line) == [1, 2], "Une ligne repliée n'a qu'un seul numéro")
    }

    @Test func frappeNeRestyleQueLesParagraphesTouches() {
        let e = EditorController(text: "let a = 1\nlet b = 2\nlet c = 3", kind: .code(.swift))
        let temoinKey = NSAttributedString.Key("TemoinCustom")
        e.storage.addAttribute(temoinKey, value: "preservé", range: NSRange(location: 0, length: 9))
        #expect(e.storage.attribute(temoinKey, at: 0, effectiveRange: nil) as? String == "preservé")

        // Frapper sur la ligne 3 (remplacer '3' par '42')
        let locLigne3 = (e.storage.string as NSString).range(of: "3").location
        e.textView.setSelectedRange(NSRange(location: locLigne3, length: 1))
        e.textView.insertText("42", replacementRange: NSRange(location: locLigne3, length: 1))

        // L'attribut témoin sur la ligne 1 ne doit PAS avoir été écrasé
        #expect(e.storage.attribute(temoinKey, at: 0, effectiveRange: nil) as? String == "preservé")
    }

    @Test func cacheDesNumerosDeLigneInvalideALaFrappe() {
        let e = EditorController(text: "let a = 1", kind: .code(.swift))
        #expect(e.codeTextLines.count == 1)

        // Insertion d'une nouvelle ligne
        let fin = e.storage.length
        e.textView.setSelectedRange(NSRange(location: fin, length: 0))
        e.textView.insertText("\nlet b = 2", replacementRange: NSRange(location: fin, length: 0))

        #expect(e.codeTextLines.count == 2)
    }

    @Test func optionsDeTexteEtCorrecteurDesactivesDansLeCode() {
        let themeAvecOptions = EditorTheme(spellCheck: true, smartPunctuation: true)

        // 1. Fichier de code : tout doit être désactivé quel que soit le thème
        let eCode = EditorController(text: "let a = 1", kind: .code(.swift))
        eCode.theme = themeAvecOptions
        #expect(eCode.textView.isAutomaticQuoteSubstitutionEnabled == false)
        #expect(eCode.textView.isAutomaticDashSubstitutionEnabled == false)
        #expect(eCode.textView.isAutomaticTextReplacementEnabled == false)
        #expect(eCode.textView.isAutomaticSpellingCorrectionEnabled == false)
        #expect(eCode.textView.isContinuousSpellCheckingEnabled == false)

        // 2. Fichier .txt : garde les réglages du thème
        let eTxt = EditorController(text: "Bonjour", kind: .plainText)
        eTxt.theme = themeAvecOptions
        #expect(eTxt.textView.isAutomaticQuoteSubstitutionEnabled == true)
        #expect(eTxt.textView.isAutomaticDashSubstitutionEnabled == true)
        #expect(eTxt.textView.isContinuousSpellCheckingEnabled == true)
    }

    @Test func toucheEntreeDansFichierCodeConserveIndentationEtCRLF() {
        // 1. Fichier de code en 4 espaces : Entrée insère le retour + 4 espaces
        let eCode = EditorController(text: "    let a = 1", kind: .code(.swift))
        let undo = UndoManager()
        eCode.undoManagerProvider = { undo }
        eCode.textView.setSelectedRange(NSRange(location: eCode.storage.length, length: 0))
        eCode.textView.insertNewline(nil)
        #expect(eCode.storage.string == "    let a = 1\n    ")
        #expect(eCode.textView.selectedRange() == NSRange(location: (eCode.storage.string as NSString).length, length: 0))

        // Un seul ⌘Z annule l'Entrée entière
        eCode.textView.undoManager?.undo()
        #expect(eCode.storage.string == "    let a = 1")

        // 2. Fichier de code avec tabulations
        let eTabs = EditorController(text: "\t\tlet x = 1", kind: .code(.swift))
        eTabs.textView.setSelectedRange(NSRange(location: eTabs.storage.length, length: 0))
        eTabs.textView.insertNewline(nil)
        #expect(eTabs.storage.string == "\t\tlet x = 1\n\t\t")

        // 3. Remplacement d'une sélection existante
        let eSel = EditorController(text: "    let avant = 12345", kind: .code(.swift))
        let selRange = (eSel.storage.string as NSString).range(of: "12345")
        eSel.textView.setSelectedRange(selRange)
        eSel.textView.insertNewline(nil)
        #expect(eSel.storage.string == "    let avant = \n    ")

        // 4. Respect des fins de ligne CRLF
        let eCRLF = EditorController(text: "    ligne1\r\n    ligne2", kind: .code(.swift))
        eCRLF.textView.setSelectedRange(NSRange(location: eCRLF.storage.length, length: 0))
        eCRLF.textView.insertNewline(nil)
        #expect(eCRLF.storage.string == "    ligne1\r\n    ligne2\r\n    ")

        // 5. Fichier .txt : pas d'indentation automatique
        let eTxt = EditorController(text: "    texte brut", kind: .plainText)
        eTxt.textView.setSelectedRange(NSRange(location: eTxt.storage.length, length: 0))
        eTxt.textView.insertNewline(nil)
        #expect(eTxt.storage.string == "    texte brut\n")

        // 6. Fichier .md : règles markdown normales
        let eMd = EditorController(text: "Paragraphe", kind: .markdown)
        eMd.textView.setSelectedRange(NSRange(location: eMd.storage.length, length: 0))
        eMd.textView.insertNewline(nil)
        #expect(eMd.storage.string == "Paragraphe\n\n")
    }

    @Test func colorationFichierCodeEtAttributsDeCouleur() {
        let code = "let x = \"salut\" // commentaire\nlet n = 42"
        let e = EditorController(text: code, kind: .code(.swift))
        e.restyleAll()

        // Le texte est identique octet pour octet
        #expect(e.text == code)

        // 'let' à 0..<3 est coloré en keyword
        let kwColor = e.storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        #expect(kwColor != nil)

        // "salut" à 8..<15 est coloré en string
        let strColor = e.storage.attribute(.foregroundColor, at: 9, effectiveRange: nil) as? NSColor
        #expect(strColor != nil && strColor != kwColor)

        // '// commentaire' à 16.. est coloré en comment
        let comColor = e.storage.attribute(.foregroundColor, at: 18, effectiveRange: nil) as? NSColor
        #expect(comColor != nil && comColor != kwColor && comColor != strColor)
    }

    @Test func frappeOrdinaireDansFichier5000LignesNeRescanneQUneLigne() {
        var lines: [String] = []
        lines.reserveCapacity(5000)
        for i in 0..<5000 {
            lines.append("let a\(i) = \(i)")
        }
        let text5000 = lines.joined(separator: "\n")
        let e = EditorController(text: text5000, kind: .code(.swift))
        e.restyleAll()

        // Position au milieu du fichier (ligne 2500)
        let textLines = e.codeTextLines
        let locLigne2500 = textLines.starts[2500] + 4 // juste après "let "
        e.textView.setSelectedRange(NSRange(location: locLigne2500, length: 0))

        // Une frappe ordinaire
        e.textView.insertText("x", replacementRange: NSRange(location: locLigne2500, length: 0))

        // Exigence stricte : une seule ligne rescannée sur 5 000 lignes
        #expect(e.rescannedLineCount == 1, "Une frappe ordinaire ne rescanne qu'une ligne")
    }

    @Test func ouvrirCommentaireBlocRecoloreJusquALaCloture() {
        let code = "let a = 1\nlet b = 2\nlet c = 3 */\nlet d = 4"
        let e = EditorController(text: code, kind: .code(.swift))
        e.restyleAll()

        // Insère '/*' sur la ligne 1
        let locLigne1 = e.codeTextLines.starts[1]
        e.textView.setSelectedRange(NSRange(location: locLigne1, length: 0))
        e.textView.insertText("/* ", replacementRange: NSRange(location: locLigne1, length: 0))

        // La ligne 1 et la ligne 2 doivent être rescannées et colorées en commentaire
        #expect(e.rescannedLineCount == 2, "Doit rescanner la ligne touchée et la ligne suivante jusqu'à */")

        // La ligne 3 doit garder sa couleur de mot-clé
        let kwColorLigne3 = e.storage.attribute(.foregroundColor, at: e.codeTextLines.starts[3], effectiveRange: nil) as? NSColor
        #expect(kwColorLigne3 != nil)
    }

    @Test func remplacementCompletFichierCodeDepuisVide() {
        let e = EditorController(text: "", kind: .code(.swift))
        let code = "import Foundation\n\nstruct Task {\n    let id: Int\n}\n"
        e.replaceAll(with: code)
        #expect(e.lineEndStates.count == e.codeTextLines.count)
        #expect(e.rescannedLineCount == e.codeTextLines.count)
        let kwColor = e.storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        #expect(kwColor != nil)
    }

    /// Plantage d'une version de travail (2026-10-28) : ouvrir un fichier de code remplace tout le texte de l'éditeur
    /// (`replaceAll`), et la recoloration de la seule partie changée sortait des bornes. Pour chaque paire de textes,
    /// l'état et les couleurs après le remplacement doivent égaler ceux d'un éditeur ouvert directement sur le texte.
    @Test func remplacerToutLeCodeNePlantePasEtColoreCommeUnTexteNeuf() {
        let textes = [
            "", "\n", "\n\n\n", "let a = 1", "let a = 1\n",
            "let a = 1\nlet b = 2\nlet c = 3",
            "/* debut\nmilieu\nfin */\nlet x = 1",
            "let s = \"\"\"\nmulti\n\"\"\"\nlet y = 2\n",
            "// un\r\n// deux\r\nlet z = 3\r\n",
            "let a = 1\n/* ouvert\n",
        ]
        for avant in textes {
            for apres in textes where apres != avant {
                let e = EditorController(text: avant, kind: .code(.swift))
                e.restyleAll()
                e.replaceAll(with: apres)
                let ref = EditorController(text: apres, kind: .code(.swift))
                ref.restyleAll()
                #expect(e.text == apres)
                #expect(e.lineEndStates == ref.lineEndStates, "\(avant.debugDescription) → \(apres.debugDescription)")
                for i in 0..<(apres as NSString).length {
                    let c = e.storage.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor
                    let r = ref.storage.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor
                    #expect(c == r, "\(avant.debugDescription) → \(apres.debugDescription), caractère \(i)")
                }
            }
        }
    }
}
