import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Q152 (3/11) dans l'éditeur : une adresse tapée telle quelle a le style d'un lien et s'ouvre au ⌘-clic selon
/// `LinkPolicy` (rien ne s'ouvre pour de vrai) ; le fichier n'est jamais touché ; coller une adresse sur une sélection
/// fait un lien ; ⌘K propose l'adresse du presse-papiers.
@MainActor @Suite(.serialized) struct AdressesWebEditeurTests {
    func pressePapiers(_ s: String) -> NSPasteboard {
        let pb = NSPasteboard(name: NSPasteboard.Name("superdown-adresses-\(UUID().uuidString)"))
        pb.clearContents()
        pb.setString(s, forType: .string)
        return pb
    }

    func lien(_ e: EditorController, _ i: Int) -> String? {
        e.textView.textStorage?.attribute(.superDownLink, at: i, effectiveRange: nil) as? String
    }

    @Test func styleDUnLienSansToucherAuTexte() {
        let source = "Voir https://exemple.com/a_b*c*d. Ou www.exemple.fr, ou moi@exemple.fr !\r\n\r\n`https://code.fr`\r\n"
        let e = editeur(source)
        e.finishStyling()
        let s = source as NSString
        let web = s.range(of: "https://exemple.com/a_b*c*d")
        #expect(lien(e, web.location) == "https://exemple.com/a_b*c*d")
        #expect(lien(e, web.upperBound - 1) == "https://exemple.com/a_b*c*d")
        #expect(lien(e, web.upperBound) == nil, "le point final n'est pas dans le lien")
        #expect(e.textView.textStorage?.attribute(.underlineStyle, at: web.location, effectiveRange: nil) as? Int
                == NSUnderlineStyle.single.rawValue)
        #expect(lien(e, s.range(of: "www.exemple.fr").location) == "https://www.exemple.fr")
        #expect(lien(e, s.range(of: "moi@exemple.fr").location) == "mailto:moi@exemple.fr")
        #expect(lien(e, s.range(of: "code.fr").location) == nil, "jamais dans du code")
        // Les `*` de l'adresse restent visibles (pas d'italique caché).
        #expect(!e.analysis.hidden.segments.contains { NSIntersectionRange($0.range, web).length > 0 })
        // Octet pour octet, même après un aller-retour par le mode brut.
        #expect(Data(e.text.utf8) == Data(source.utf8))
        e.isRaw = true
        e.isRaw = false
        #expect(Data(e.text.utf8) == Data(source.utf8))
    }

    @Test func taperUneAdresseNEchappeRien() {
        let e = editeur("")
        let tape = "Voir https://exemple.com/a_b*c*d~e~f_(x) puis www.exemple.fr/a_b_c et prenom_nom@exemple.fr. Fin"
        for c in tape { e.textView.insertText(String(c), replacementRange: e.textView.selectedRange()) }
        #expect(e.text == tape)
        let liens = e.analysis.spans.compactMap { span -> String? in
            guard case .link(let url) = span.style else { return nil }
            return url
        }
        #expect(liens == ["https://exemple.com/a_b*c*d~e~f_(x)", "https://www.exemple.fr/a_b_c", "mailto:prenom_nom@exemple.fr"])
    }

    @Test func clicCommandeOuvreSelonLaPolitique() throws {
        let source = "Voir www.exemple.fr/x et moi@exemple.fr"
        let e = editeur(source)
        let fenetre = e.dansUneFenetre()
        var ouvertes: [URL] = []
        var alertes: [LinkAlert] = []
        e.openExternalURL = { ouvertes.append($0) }
        e.presentLinkAlert = { a, r in alertes.append(a); r(false) }
        func clic(_ i: Int) {
            let ecran = e.textView.firstRect(forCharacterRange: NSRange(location: i, length: 1), actualRange: nil)
            let p = e.textView.convert(milieu(fenetre.convertFromScreen(ecran)), from: nil)
            // Hors d'un lien, le clic irait à NSTextView, qui attend le relâchement de la souris : le test resterait bloqué.
            guard e.textView.link(at: p) != nil else {
                Issue.record("pas de lien sous le caractère \(i)")
                return
            }
            let ev = NSEvent.mouseEvent(with: .leftMouseDown, location: e.textView.convert(p, to: nil),
                                        modifierFlags: .command, timestamp: 0,
                                        windowNumber: fenetre.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            e.textView.mouseDown(with: ev)
        }
        clic(8)
        clic(28)
        #expect(ouvertes == [URL(string: "https://www.exemple.fr/x")!, URL(string: "mailto:moi@exemple.fr")!])
        #expect(alertes.isEmpty)
        #expect(e.text == source)
    }

    @Test func collerUneAdresseSurUneSelectionFaitUnLien() {
        let e = editeur("Un mot ici")
        let undo = UndoManager()
        undo.groupsByEvent = false
        e.undoManagerProvider = { undo }
        e.textView.setSelectedRange(NSRange(location: 3, length: 3))
        undo.beginUndoGrouping()
        #expect(e.pasteLink(from: pressePapiers("https://exemple.com/x")))
        undo.endUndoGrouping()
        #expect(e.text == "Un [mot](https://exemple.com/x) ici")
        #expect(lien(e, 4) == "https://exemple.com/x")
        undo.undo()
        #expect(e.text == "Un mot ici", "un seul ⌘Z")
        // Sans sélection, ou pas une adresse : collage ordinaire.
        e.textView.setSelectedRange(NSRange(location: 3, length: 0))
        #expect(!e.pasteLink(from: pressePapiers("https://exemple.com/x")))
        e.textView.setSelectedRange(NSRange(location: 3, length: 3))
        #expect(!e.pasteLink(from: pressePapiers("du texte")))
        e.isRaw = true
        #expect(!e.pasteLink(from: pressePapiers("https://exemple.com/x")), "mode brut : collage ordinaire")
        #expect(e.text == "Un mot ici")
    }

    /// ⌘V passe par le collage d'adresse avant le collage riche : du HTML de Safari (lien copié) avec l'adresse en
    /// texte fait un lien de la sélection ; sans sélection, le collage riche reste le même.
    @Test func cmdVSurUneSelectionAvantLeCollageRiche() {
        let general = NSPasteboard.general
        let garde = general.string(forType: .string)
        defer {
            general.clearContents()
            if let garde { general.setString(garde, forType: .string) }
        }
        general.clearContents()
        general.setString("https://exemple.com/x", forType: .string)
        general.setString(#"<a href="https://exemple.com/x">https://exemple.com/x</a>"#, forType: .html)
        let e = editeur("Un mot ici")
        e.textView.setSelectedRange(NSRange(location: 3, length: 3))
        e.textView.paste(nil)
        #expect(e.text == "Un [mot](https://exemple.com/x) ici")
        let f = editeur("Un ", caret: 3)
        f.textView.paste(nil)
        let riche = editeur("Un ", caret: 3)
        #expect(riche.pasteRich(from: general))
        #expect(f.text == riche.text, "sans sélection : collage riche, comme avant")
        #expect(f.text != "Un ")
    }

    @Test func cmdKProposeLAdresseDuPressePapiers() throws {
        let e = editeur("Un mot et [lien](https://a.fr)")
        let fenetre = e.dansUneFenetre()
        _ = fenetre
        e.presentBubble = { _, _ in }
        e.textView.setSelectedRange(NSRange(location: 3, length: 3))
        e.editLink(pasteboard: pressePapiers(" https://exemple.com/x\n"))
        #expect(e.linkURLField?.stringValue == "https://exemple.com/x")
        e.editLink(pasteboard: pressePapiers("www.exemple.fr"))
        #expect(e.linkURLField?.stringValue == "https://www.exemple.fr")
        e.editLink(pasteboard: pressePapiers("pas une adresse"))
        #expect(e.linkURLField?.stringValue == "")
        // Sur un lien : son adresse, pas celle du presse-papiers.
        e.textView.setSelectedRange(NSRange(location: 12, length: 0))
        e.editLink(pasteboard: pressePapiers("https://exemple.com/x"))
        #expect(e.linkURLField?.stringValue == "https://a.fr")
        #expect(e.text == "Un mot et [lien](https://a.fr)")
    }

    @Test func pasDeCrayonSurUneAdresseNue() {
        let e = editeur("Voir https://a.fr et [x](u) et <https://b.fr>", caret: 8)
        let fenetre = e.dansUneFenetre()
        _ = fenetre
        e.updateLinkEditButton()
        #expect(e.linkEditButton.isHidden, "adresse nue : pas de crayon pendant la frappe")
        e.textView.setSelectedRange(NSRange(location: 23, length: 0))
        #expect(!e.linkEditButton.isHidden, "lien [x](u) : le crayon")
        e.textView.setSelectedRange(NSRange(location: 36, length: 0))
        #expect(!e.linkEditButton.isHidden, "lien <…> : le crayon")
    }

    /// Rendu hors écran, clair et sombre. Avec `SUPERDOWN_RENDUS=1`, les images vont dans
    /// `build.noindex/banc/adresses-web/`.
    @Test func renduClairEtSombre() throws {
        let texte = """
        # Adresses web

        Voir https://exemple.com/a_b*c*d. Ou www.exemple.fr/aide, ou écrire à prenom.nom@exemple.fr !

        - Un lien ordinaire : [le site](https://exemple.com) et <https://exemple.org>
        - Dans du code : `https://code.exemple.fr`
        - (Voir https://fr.wikipedia.org/wiki/Gras_(typographie))

        > **https://cite.exemple.fr** dans une citation
        """
        let dossier = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../build.noindex/banc/adresses-web").standardizedFileURL
        for nom in [NSAppearance.Name.aqua, .darkAqua] {
            let e = editeur(texte)
            let (image, rep) = try rendu(e, apparence: nom)
            #expect(rep.pixelsWide > 0)
            #expect(e.text == texte)
            if ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS"] == "1" {
                try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
                try image.write(to: dossier.appendingPathComponent(nom == .aqua ? "adresses-clair.png" : "adresses-sombre.png"))
            }
        }
    }

    func rendu(_ e: EditorController, apparence: NSAppearance.Name) throws -> (Data, NSBitmapImageRep) {
        e.finishStyling()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: apparence)
        window.contentView = e.scrollView
        defer { window.contentView = nil }
        e.scrollView.frame = NSRect(x: 0, y: 0, width: 760, height: 520)
        let lm = try #require(e.textView.textLayoutManager)
        lm.ensureLayout(for: lm.documentRange)
        e.textView.layoutSubtreeIfNeeded()
        lm.textViewportLayoutController.layoutViewport()
        let r = e.textView.visibleRect
        let rep = try #require(e.textView.bitmapImageRepForCachingDisplay(in: r))
        e.textView.effectiveAppearance.performAsCurrentDrawingAppearance { e.textView.cacheDisplay(in: r, to: rep) }
        rep.size = r.size
        return (try #require(rep.representation(using: .png, properties: [:])), rep)
    }
}
