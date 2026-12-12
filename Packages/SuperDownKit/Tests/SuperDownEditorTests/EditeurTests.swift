import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// L'éditeur, piloté hors écran : aucune fenêtre n'est affichée.
@MainActor
func editeur(_ s: String, caret: Int = 0) -> EditorController {
    _ = NSApplication.shared
    let e = EditorController(text: s)
    e.textView.setSelectedRange(NSRange(location: caret, length: 0))
    return e
}

extension EditorController {
    /// Rectangle du curseur (point d'insertion) en coordonnées de la zone de texte.
    func caretRect() -> NSRect {
        if let window = textView.window {
            let screenRect = textView.firstRect(forCharacterRange: textView.selectedRange(), actualRange: nil)
            let winRect = window.convertFromScreen(screenRect)
            return textView.convert(winRect, from: nil)
        }
        guard let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage else {
            return .zero
        }
        let loc = cs.location(cs.documentRange.location, offsetBy: textView.selectedRange().location) ?? cs.documentRange.endLocation
        lm.ensureLayout(for: NSTextRange(location: loc))
        var segFrame = CGRect.zero
        lm.enumerateTextSegments(in: NSTextRange(location: loc), type: .standard) { _, frame, _, _ in
            segFrame = frame
            return false
        }
        let origin = textView.textContainerOrigin
        return NSRect(x: origin.x + segFrame.minX, y: origin.y + segFrame.minY, width: max(1, segFrame.width), height: segFrame.height)
    }
}

@MainActor @Suite struct EditeurTests {
    @Test func flechesSautentLesSymboles() {
        let e = editeur("x**b**y", caret: 1)
        e.textView.moveRight(nil)
        #expect(e.textView.selectedRange().location == 4)
        e.textView.moveRight(nil)
        #expect(e.textView.selectedRange().location == 7)
        e.textView.moveLeft(nil)
        #expect(e.textView.selectedRange().location == 4)
        e.textView.moveLeft(nil)
        #expect(e.textView.selectedRange().location == 1)
    }

    @Test func flechesSautentLaLigneVideCachee() {
        let e = editeur("abc\n\ndef", caret: 3)
        e.textView.moveRight(nil)
        #expect(e.textView.selectedRange().location == 5)
        e.textView.moveLeft(nil)
        #expect(e.textView.selectedRange().location == 3)
    }

    @Test func clicDansLesSymbolesNormalise() {
        let e = editeur("# Titre")
        #expect(e.textView.selectedRange().location == 2)
    }

    @Test func taperApresUnGrasLeContinue() {
        let e = editeur("**b** c", caret: 3)
        e.textView.insertText("x", replacementRange: e.textView.selectedRange())
        #expect(e.text == "**bx** c")
    }

    @Test func retourArriereEtEntreeSuiventLesRegles() {
        let e = editeur("# Titre", caret: 2)
        e.textView.deleteBackward(nil)
        #expect(e.text == "Titre")
        e.textView.setSelectedRange(NSRange(location: 2, length: 0))
        e.textView.insertNewline(nil)
        #expect(e.text == "Ti\n\ntre")
        #expect(e.textView.selectedRange().location == 4)
        e.textView.undoManager?.undo()
    }

    @Test func effacerUneSelectionGardeLesSymboles() {
        let e = editeur("a**bc**", caret: 0)
        e.textView.setSelectedRange(NSRange(location: 0, length: 4))
        e.textView.deleteBackward(nil)
        #expect(e.text == "**c**")
    }

    @Test func modeBrutGardeLeTexte() {
        let e = editeur("# Titre", caret: 2)
        e.isRaw = true
        e.textView.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(e.textView.selectedRange().location == 0)
        #expect(e.text == "# Titre")
        e.isRaw = false
        #expect(e.text == "# Titre")
    }

    @Test func imageDuDocumentDeTest() throws {
        guard let dossier = ProcessInfo.processInfo.environment["SUPERDOWN_RENDU"] else { return }
        let fichier = ProcessInfo.processInfo.environment["SUPERDOWN_DOC"] ?? ""
        let texte = try String(contentsOfFile: fichier, encoding: .utf8)
        let e = editeur(texte)
        let png = try #require(e.snapshotPNG())
        try png.write(to: URL(fileURLWithPath: dossier).appendingPathComponent("rendu.png"))
    }
}

/// Le fond de la page : gris doux en clair (#EAEAE8, comme une autre app), celui de macOS en sombre.
@MainActor @Suite struct FondDeLaPageTests {
    private func rgb(_ couleur: NSColor, _ nom: NSAppearance.Name) -> [Int] {
        var r: [Int] = []
        NSAppearance(named: nom)!.performAsCurrentDrawingAppearance {
            let c = couleur.usingColorSpace(.sRGB)!
            r = [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
        }
        return r
    }

    /// En clair, pas le blanc pur : la couleur unique du mode clair (`lightBackground`, #EAEAE8 jusqu'à la 0.8.10).
    @Test func clairAdouci() {
        let e = editeur("x")
        let voulu = rgb(EditorTheme.lightBackground, .aqua)
        #expect(voulu != [255, 255, 255])
        #expect(rgb(e.scrollView.backgroundColor, .aqua) == voulu)
        #expect(rgb(e.textView.backgroundColor, .aqua) == voulu)
    }

    @Test func sombreDeMacOS() {
        let e = editeur("x")
        #expect(rgb(e.scrollView.backgroundColor, .darkAqua) == rgb(.textBackgroundColor, .darkAqua))
    }
}

/// Réglages › Editor : police, largeur, correcteur et ponctuation typographique.
@MainActor @Suite struct ReglagesEditeurTests {
    private func police(_ e: EditorController, _ i: Int) -> NSFont { e.storage.attribute(.font, at: i, effectiveRange: nil) as! NSFont }

    @Test func policeSerifEtMono() {
        let e = editeur("# Titre\n\nTexte et `code`")
        let texte = ("# Titre\n\nTexte et `code`" as NSString).range(of: "Texte").location
        let code = ("# Titre\n\nTexte et `code`" as NSString).range(of: "code").location
        #expect(!police(e, texte).fontDescriptor.symbolicTraits.contains(.monoSpace))
        e.theme.font = .serif
        #expect(police(e, texte).fontDescriptor.fontAttributes[.name] as? String != NSFont.systemFont(ofSize: 16).fontName)
        #expect(police(e, texte).familyName == NSFont(descriptor: NSFont.systemFont(ofSize: 16).fontDescriptor.withDesign(.serif)!, size: 16)!.familyName)
        #expect(police(e, 2).familyName == police(e, texte).familyName, "les titres suivent la police")
        #expect(police(e, code).fontDescriptor.symbolicTraits.contains(.monoSpace), "le code reste en chasse fixe")
        e.theme.font = .mono
        #expect(police(e, texte).fontDescriptor.symbolicTraits.contains(.monoSpace))
        #expect(police(e, 2).fontDescriptor.symbolicTraits.contains(.monoSpace))
        #expect(police(e, texte).pointSize == 16, "le texte garde sa taille en chasse fixe")
    }

    @Test func pleineLargeur() {
        let e = editeur("x")
        e.textView.setFrameSize(NSSize(width: 1400, height: 600))
        #expect(e.textView.textContainerInset.width == 340)
        e.theme.fullWidth = true
        #expect(e.textView.textContainerInset.width == 48, "la colonne prend toute la largeur tout de suite")
        e.theme.fullWidth = false
        #expect(e.textView.textContainerInset.width == 340)
    }

    @Test func correcteurEtPonctuation() {
        let e = editeur("x")
        #expect(e.textView.isContinuousSpellCheckingEnabled)
        #expect(!e.textView.isAutomaticQuoteSubstitutionEnabled)
        #expect(!e.textView.isAutomaticDashSubstitutionEnabled)
        e.theme.spellCheck = false
        e.theme.smartPunctuation = true
        #expect(!e.textView.isContinuousSpellCheckingEnabled)
        #expect(e.textView.isAutomaticQuoteSubstitutionEnabled)
        #expect(e.textView.isAutomaticDashSubstitutionEnabled)
    }
}
