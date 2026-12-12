import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Modifier un lien `[[…]]` dans l'éditeur (issue #15, choix Q5) : le crayon au-dessus du lien quand le curseur y
/// est, la bulle à deux champs (cible, texte), la frappe dans le texte qui garde la cible ; ⌘Z défait chaque
/// changement en une fois.
@MainActor @Suite struct LiensWikiEditionEditeurTests {
    let texte = "Voir [[nom]] et [x](u) ici"

    @Test func crayonAuDessusDuLienQuandLeCurseurYEst() throws {
        let e = editeur(texte, caret: 8)
        let fenetre = e.dansUneFenetre()
        _ = fenetre
        e.updateLinkEditButton()
        #expect(!e.linkEditButton.isHidden)
        let lien = try #require(e.segmentRects(NSRange(location: 7, length: 3)).first)
        #expect(e.linkEditButton.frame.maxY <= lien.minY + 0.5, "au-dessus du lien")
        #expect(abs(e.linkEditButton.frame.midX - lien.midX) < 0.5, "centré sur son texte")
        #expect(e.linkEditButton.superview === e.textView)
        for (r, pourquoi) in [(NSRange(location: 2, length: 0), "hors du lien"), (NSRange(location: 7, length: 2), "sélection"),
                              (NSRange(location: 13, length: 0), "entre deux liens")] {
            e.textView.setSelectedRange(r)
            #expect(e.linkEditButton.isHidden, "\(pourquoi)")
        }
        e.textView.setSelectedRange(NSRange(location: 10, length: 0))
        #expect(!e.linkEditButton.isHidden, "fin du texte du lien")
    }

    @Test func crayonOuvreLaBulleADeuxChampsQuiReecritLeLien() throws {
        let e = editeur(texte, caret: 8)
        let fenetre = e.dansUneFenetre()
        _ = fenetre
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        e.updateLinkEditButton()
        e.linkEditButton.performClick(nil)
        let champs = try #require(e.wikiLinkFields)
        #expect(champs.target.stringValue == "nom")
        #expect(champs.text.stringValue == "nom")
        champs.target.stringValue = "autre"
        champs.text.stringValue = "Joli"
        _ = (champs.text.target as? NSObject)?.perform(champs.text.action, with: champs.text)
        #expect(e.text == "Voir [[autre|Joli]] et [x](u) ici")
        #expect(e.wikiLinkFields == nil, "bulle refermée")
        undo.undo()
        #expect(e.text == texte, "un seul ⌘Z")
    }

    @Test func commandeKDansUnLienOuvreLaMemeBulle() throws {
        let e = editeur("[[nom#t|lib]]", caret: 9)
        let fenetre = e.dansUneFenetre()
        _ = fenetre
        e.editLink()
        let champs = try #require(e.wikiLinkFields)
        #expect(champs.target.stringValue == "nom#t")
        #expect(champs.text.stringValue == "lib")
        champs.text.stringValue = "nom"
        _ = (champs.target.target as? NSObject)?.perform(champs.target.action, with: champs.target)
        #expect(e.text == "[[nom#t]]", "texte égal au nom : sans libellé")
    }

    @Test func taperDansLeTexteGardeLaCible() {
        let e = editeur("Voir [[nom]] ici", caret: 9)
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        e.textView.insertText("x", replacementRange: e.textView.selectedRange())
        #expect(e.text == "Voir [[nom|noxm]] ici")
        #expect(e.textView.selectedRange() == NSRange(location: 14, length: 0))
        undo.undo()
        #expect(e.text == "Voir [[nom]] ici", "un seul ⌘Z")
        #expect(e.analysis.lines.length == e.storage.length)
        #expect(e.analysis.spans.contains { $0.style == .wikiLink("nom") }, "analyse à jour après ⌘Z")
        e.textView.setSelectedRange(NSRange(location: 10, length: 0))
        e.textView.deleteBackward(nil)
        #expect(e.text == "Voir [[nom|no]] ici")
        e.textView.insertText("p", replacementRange: e.textView.selectedRange())
        #expect(e.text == "Voir [[nom|nop]] ici", "dans un libellé : frappe normale")
    }

    @Test func liensMarkdownFrappeInchangee() {
        let e = editeur("Voir [lien](u) ici", caret: 8)
        e.textView.insertText("x", replacementRange: e.textView.selectedRange())
        #expect(e.text == "Voir [lixen](u) ici")
        e.textView.setSelectedRange(NSRange(location: 11, length: 0))
        e.textView.insertText("y", replacementRange: e.textView.selectedRange())
        #expect(e.text == "Voir [lixeny](u) ici", "fin d'un lien markdown : comme avant")
    }

    /// Q11 : le même crayon sur un lien markdown, qui ouvre la bulle d'adresse de ⌘K.
    @Test func crayonSurUnLienMarkdownOuvreLaBulleDAdresse() throws {
        let depart = "Voir [[nom]] et [xy](u) ici"
        let e = editeur(depart, caret: 18)
        let fenetre = e.dansUneFenetre()
        _ = fenetre
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        e.updateLinkEditButton()
        #expect(!e.linkEditButton.isHidden)
        let lien = try #require(e.segmentRects(NSRange(location: 17, length: 2)).first)
        #expect(e.linkEditButton.frame.maxY <= lien.minY + 0.5)
        #expect(abs(e.linkEditButton.frame.midX - lien.midX) < 0.5)
        e.textView.setSelectedRange(NSRange(location: 19, length: 0))
        #expect(!e.linkEditButton.isHidden, "fin du texte du lien")
        e.linkEditButton.performClick(nil)
        let champ = try #require(e.linkURLField)
        #expect(champ.stringValue == "u")
        #expect(e.wikiLinkFields == nil, "la bulle d'adresse, pas celle des liens [[…]]")
        champ.stringValue = "https://exemple.org"
        _ = (champ.target as? NSObject)?.perform(champ.action, with: champ)
        #expect(e.text == "Voir [[nom]] et [xy](https://exemple.org) ici")
        #expect(e.linkURLField == nil, "bulle refermée")
        undo.undo()
        #expect(e.text == depart, "un seul ⌘Z")
    }

    /// Q12 : juste après la dernière lettre d'un `[[nom]]` sans libellé, la frappe s'écrit après le lien.
    @Test func taperALaFinDUnLienSansLibelle() {
        let e = editeur("Voir [[nom]] ici", caret: 10)
        e.textView.insertText("x", replacementRange: e.textView.selectedRange())
        #expect(e.text == "Voir [[nom]]x ici")
        #expect(e.textView.selectedRange() == NSRange(location: 13, length: 0))
        e.textView.insertText("y", replacementRange: e.textView.selectedRange())
        #expect(e.text == "Voir [[nom]]xy ici")
        let f = editeur("Voir [[nom|lib]] ici", caret: 14)
        f.textView.insertText("x", replacementRange: f.textView.selectedRange())
        #expect(f.text == "Voir [[nom|libx]] ici", "avec libellé : comme avant")
    }

    /// Q13 : la bulle refuse une saisie qui casserait le lien : bip, rien d'écrit, la bulle reste ouverte.
    @Test func bulleRefuseAvecUnBip() throws {
        let e = editeur(texte, caret: 8)
        let fenetre = e.dansUneFenetre()
        _ = fenetre
        var bips = 0
        e.beep = { bips += 1 }
        e.editLink()
        let champs = try #require(e.wikiLinkFields)
        champs.target.stringValue = "a]b"
        _ = (champs.target.target as? NSObject)?.perform(champs.target.action, with: champs.target)
        #expect(bips == 1)
        #expect(e.text == texte)
        #expect(e.wikiLinkFields != nil, "bulle encore ouverte pour corriger")
        champs.target.stringValue = "ab"
        _ = (champs.target.target as? NSObject)?.perform(champs.target.action, with: champs.target)
        #expect(bips == 1)
        #expect(e.text == "Voir [[ab|nom]] et [x](u) ici")
    }

    /// Frappe composée (⌥E puis e → é) dans le texte d'un `[[nom]]` sans libellé : la cible ne change jamais.
    @Test func frappeComposeeGardeLaCible() {
        let e = editeur("Voir [[nom]] ici", caret: 9)
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        e.textView.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 9, length: 0))
        e.textView.insertText("é", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(e.text == "Voir [[nom|noém]] ici")
        #expect(e.textView.selectedRange() == NSRange(location: 14, length: 0))
        #expect(!e.textView.hasMarkedText())
        undo.undo()
        #expect(e.text == "Voir [[nom]] ici", "un seul ⌘Z")
    }

    @Test func frappeComposeeInterrompueGardeLaCible() {
        // Accent laissé tel quel (clic ailleurs) : le texte marqué est gardé, la cible aussi.
        let e = editeur("Voir [[nom]] ici", caret: 9)
        e.textView.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 9, length: 0))
        e.textView.unmarkText()
        #expect(e.text == "Voir [[nom|no´m]] ici")
        #expect(!e.textView.hasMarkedText())
    }

    @Test func frappeComposeeALaFinEcritApresLeLien() {
        let e = editeur("Voir [[nom]] ici", caret: 10)
        e.textView.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 10, length: 0))
        e.textView.insertText("é", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(e.text == "Voir [[nom]]é ici")
        #expect(e.textView.selectedRange() == NSRange(location: 13, length: 0))
    }

    @Test func frappeComposeeDansUnLibelleCommeAvant() {
        let e = editeur("Voir [[nom|lib]] ici", caret: 12)
        e.textView.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 12, length: 0))
        e.textView.insertText("é", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(e.text == "Voir [[nom|léib]] ici")
    }

    /// ⌘Z après plusieurs frappes de suite : toute la suite d'un coup, comme dans un paragraphe ordinaire.
    @Test func annulerPlusieursFrappesDeSuite() {
        for (depart, curseur, attendu) in [("Voir [[nom|lib]] ici", 13, "Voir [[nom|liabcb]] ici"),
                                           ("Voir [[nom]] ici", 9, "Voir [[nom|noabcm]] ici"),
                                           ("Voir du texte ici", 8, "Voir du abctexte ici")] {
            let e = editeur(depart, caret: curseur)
            let undo = UndoManager()
            e.undoManagerProvider = { undo }
            for c in ["a", "b", "c"] { e.textView.insertText(c, replacementRange: e.textView.selectedRange()) }
            #expect(e.text == attendu)
            undo.undo()
            #expect(e.text == depart, "\(depart)")
            undo.redo()
            #expect(e.text == attendu, "⇧⌘Z remet toute la suite")
        }
    }

    /// Défaut vu à l'écran (essai n° 2) : la bulle s'ouvrait puis se refermait aussitôt (crayon, ⌘K, AXPress). Le
    /// curseur était mis dans son champ pendant l'ouverture, par la fenêtre de la page ; l'édition se terminait et le
    /// champ envoyait son action, « valider et fermer ». Ici la bulle est « montrée » dans une fenêtre cachée qui
    /// joue la sienne (rien à l'écran) : la page garde son focus, le curseur va dans le premier champ une fois la
    /// bulle affichée, et une fin d'édition sans Entrée ne valide ni ne ferme rien.
    @Test func bulleResteOuverteEtMetLeCurseurDansSonChamp() throws {
        for (depart, curseur) in [(texte, 8), ("Voir [xy](u) ici", 7)] {
            let e = editeur(depart, caret: curseur)
            let page = e.dansUneFenetre()
            page.makeFirstResponder(e.textView)
            var bulle: NSWindow?
            var montree: NSPopover?
            e.presentBubble = { popover, _ in
                let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 80), styleMask: [.titled],
                                 backing: .buffered, defer: false)
                w.contentView = popover.contentViewController?.view
                bulle = w
                montree = popover
            }
            e.editLink()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let w = try #require(bulle)
            let champ = try #require(e.wikiLinkFields?.target ?? e.linkURLField)
            #expect(page.firstResponder === e.textView, "la page n'est pas touchée pendant l'ouverture (\(depart))")
            // La bulle à l'écran : le curseur va dans son premier champ.
            montree?.contentViewController?.viewDidAppear()
            #expect(w.firstResponder === champ.currentEditor() && champ.currentEditor() != nil, "curseur dans le champ")
            // L'édition se termine sans Entrée (autre fenêtre, autre champ) : rien n'est validé, la bulle reste.
            w.makeFirstResponder(nil)
            #expect(e.linkPopover != nil, "bulle toujours ouverte (\(depart))")
            #expect(e.text == depart)
            #expect(!page.isVisible && !w.isVisible, "rien à l'écran")
        }
    }

    /// Le crayon d'un lien de la première ligne déborde sur la zone du titre de la page, ajouté à la zone de texte
    /// après lui (essai n° 2 : le clic réel tombait sur le titre). Le crayon passe au premier plan quand il apparaît.
    @Test func crayonAuPremierPlanMemeSurLeTitre() throws {
        let e = editeur(texte, caret: 8)
        let fenetre = e.dansUneFenetre()
        _ = fenetre
        e.updateLinkEditButton()
        let titre = NSTextField(frame: NSRect(x: 0, y: 0, width: e.textView.bounds.width, height: e.linkEditButton.frame.maxY + 4))
        e.textView.addSubview(titre)
        e.textView.setSelectedRange(NSRange(location: 9, length: 0))
        #expect(!e.linkEditButton.isHidden)
        let centre = NSPoint(x: e.linkEditButton.frame.midX, y: e.linkEditButton.frame.midY)
        let point = e.textView.convert(centre, to: e.textView.superview)
        #expect(e.textView.hitTest(point) === e.linkEditButton, "le clic va au crayon, pas au titre")
    }

    /// Essai n° 2 : la bulle d'adresse s'ouvrait loin du lien (hors de la zone de la page). Elle est ancrée, comme
    /// celle des liens `[[…]]`, sur le cadre du texte du lien.
    @Test func bullesAncreesSurLeTexteDuLien() throws {
        for (depart, curseur, lien) in [("Voir [[nom]] et [xy](u) ici", 18, NSRange(location: 17, length: 2)),
                                        ("Voir [[nom]] et [xy](u) ici", 8, NSRange(location: 7, length: 3))] {
            let e = editeur(depart, caret: curseur)
            let fenetre = e.dansUneFenetre()
            _ = fenetre
            var ancre: NSRect?
            e.presentBubble = { _, rect in ancre = rect }
            e.editLink()
            let attendu = try #require(e.segmentRects(lien).first)
            #expect(ancre == attendu, "\(depart) : bulle sous le lien")
        }
    }
}
