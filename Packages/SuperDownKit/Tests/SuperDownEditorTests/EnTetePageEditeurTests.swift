import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// L'icône et la couverture de la page dans l'éditeur (décision Q47) : lues de l'en-tête, écrites en un seul pas
/// d'annulation, en-tête jamais affiché sauf en mode brut.
@MainActor @Suite struct EnTetePageEditeurTests {
    static let entete = "---\nicon: x\n---\n"

    /// Un éditeur avec son historique d'annulation (celui du document).
    static func editeurAnnulable(_ s: String, caret: Int = 0) -> (EditorController, UndoManager) {
        let e = editeur(s, caret: caret)
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        return (e, undo)
    }

    @Test func iconeEtCouvertureLuesDuTexte() {
        let e = editeur("---\ntitle: A\nicon: 😀\ncover: Page/a.png\n---\n# T")
        #expect(e.pageIcon == "😀")
        #expect(e.pageCover == "Page/a.png")
        let sans = editeur("# T")
        #expect(sans.pageIcon == nil && sans.pageCover == nil)
    }

    @Test func ajouterUneIconeEstUnSeulPasDAnnulation() {
        let (e, undo) = Self.editeurAnnulable("# T\n\ntexte", caret: 5)
        e.setPageIcon("😀")
        let avec = "---\nicon: 😀\n---\n# T\n\ntexte"
        #expect(e.text == avec)
        #expect(e.pageIcon == "😀")
        #expect(e.textView.selectedRange().location == 5 + ("---\nicon: 😀\n---\n" as NSString).length, "le curseur reste sur le même texte")
        undo.undo()
        #expect(e.text == "# T\n\ntexte", "un seul ⌘Z défait l'ajout, en-tête compris")
        #expect(e.pageIcon == nil)
        undo.redo()
        #expect(e.text == avec)
        #expect(e.pageIcon == "😀")
    }

    @Test func changerEtRetirerLIcone() {
        let (e, undo) = Self.editeurAnnulable("---\ntitle: A\nicon: 🙂\n---\n# T")
        // Dans l'app, chaque geste est un événement, donc son propre groupe d'annulation.
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        e.setPageIcon("😀")
        undo.endUndoGrouping()
        #expect(e.text == "---\ntitle: A\nicon: 😀\n---\n# T")
        undo.beginUndoGrouping()
        e.removePageIcon()
        undo.endUndoGrouping()
        #expect(e.text == "---\ntitle: A\n---\n# T")
        #expect(e.pageIcon == nil)
        undo.undo()
        #expect(e.text == "---\ntitle: A\nicon: 😀\n---\n# T", "retirer = un seul pas d'annulation")
        #expect(e.pageIcon == "😀")
    }

    @Test func retirerLaDerniereIconeRetireLEnTeteCree() {
        let e = editeur("# T")
        e.setPageIcon("😀")
        e.removePageIcon()
        #expect(e.text == "# T")
    }

    @Test func leCallbackNeSonneQueSiLEnTeteChange() {
        let (e, undo) = Self.editeurAnnulable("---\nicon: 😀\n---\n# T\n\ntexte", caret: 20)
        var sonne = 0
        e.onPageHeaderChange = { sonne += 1 }
        e.textView.insertText("x", replacementRange: e.textView.selectedRange())
        #expect(sonne == 0, "une frappe dans le corps ne touche pas l'en-tête")
        e.setPageIcon("🙂")
        #expect(sonne == 1)
        undo.undo()
        #expect(sonne == 2)
        e.replaceAll(with: "---\nicon: 🎉\n---\n# T")
        #expect(sonne == 3)
        #expect(e.pageIcon == "🎉")
        e.replaceAll(with: "---\nicon: 🎉\n---\n# T 2")
        #expect(sonne == 3, "même en-tête, corps différent")
        e.isRaw = true
        #expect(sonne == 4, "le mode brut cache l'icône et la couverture")
    }

    @Test func enTeteCacheEnModeNotionVisibleEnModeBrut() {
        let e = editeur("---\nicon: x\ncover: a.png\n---\n# T")
        let cache = e.storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect(cache?.pointSize == EditorTheme.hiddenFont.pointSize, "l'en-tête n'est pas affiché")
        e.isRaw = true
        let brut = e.storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect((brut?.pointSize ?? 0) > 5, "mode brut : l'en-tête se voit tel quel")
        e.isRaw = false
        let encore = e.storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect(encore?.pointSize == EditorTheme.hiddenFont.pointSize)
    }

    @Test func leCurseurNeSePoseJamaisDansLEnTete() {
        let fin = (Self.entete as NSString).length
        let e = editeur(Self.entete + "Texte", caret: 0)
        #expect(e.textView.selectedRange().location == fin)
        e.textView.setSelectedRange(NSRange(location: 5, length: 0))
        #expect(e.textView.selectedRange().location == fin)
    }

    @Test func retourArriereAuDebutDuTexteNeToucheJamaisALEnTete() {
        let fin = (Self.entete as NSString).length
        let e = editeur(Self.entete + "Texte", caret: fin)
        e.textView.deleteBackward(nil)
        #expect(e.text == Self.entete + "Texte")
        let titre = editeur(Self.entete + "# Texte", caret: fin)
        titre.textView.deleteBackward(nil)
        #expect(titre.text.hasPrefix(Self.entete), "l'en-tête reste, même quand le titre redevient un paragraphe")
    }

    @Test func pageReduiteAuxEnTeteGardeUneLigneOuEcrire() {
        let fin = (Self.entete as NSString).length
        let e = editeur(Self.entete, caret: 0)
        #expect(e.textView.selectedRange().location == fin)
        e.textView.insertText("a", replacementRange: e.textView.selectedRange())
        #expect(e.text == Self.entete + "a")
    }

    @Test func ouvrirPuisEnregistrerSansModificationNeChangeRien() {
        for original in ["---\ntitle: A\nicon: 😀\ncover: Page/a.png\n# note\n---\n\n# T\n", "---\r\nicon: 😀\r\n---\r\ntexte\r\n", "---\n---\n"] {
            let e = editeur(original)
            #expect(e.text == original)
        }
    }

    @Test func pasDeMarqueDOrthographeSurLEnTeteCacheNiLignesCachees() {
        let texte = "---\ntitle: Page avec couverture et icône\nicon: 🏔️\ncover: a.png\n---\n\n# Titre\n\nTexte"
        let e = editeur(texte)
        let rEntete = NSRange(location: 0, length: (texte as NSString).range(of: "# Titre").location)
        let rCouverture = (texte as NSString).range(of: "couverture")
        let rTitre = (texte as NSString).range(of: "Titre")

        // textView(_:shouldSetSpellingState:range:) doit refuser tout attribut d'orthographe (renvoyer 0)
        // sur l'en-tête caché ou toute ligne/portion cachée.
        #expect(e.textView(e.textView, shouldSetSpellingState: 1, range: rCouverture) == 0)
        #expect(e.textView(e.textView, shouldSetSpellingState: 1, range: rEntete) == 0)

        // Mais il l'autorise sur le corps de texte normal :
        #expect(e.textView(e.textView, shouldSetSpellingState: 1, range: rTitre) == 1)

        // Et dans le storage, aucun attribut .spellingState ne doit persister sur l'en-tête
        e.storage.addAttribute(.spellingState, value: 1, range: rCouverture)
        Styler.style(lines: 0..<e.analysis.lines.count, in: e.analysis, storage: e.storage, theme: e.theme)
        let val = e.storage.attribute(.spellingState, at: rCouverture.location, effectiveRange: nil) as? Int
        #expect(val == nil || val == 0)
    }

    @Test func hauteurLignesCacheesEtPremierBlocSansEspacementAvant() {
        let sans = editeur("# Titre\n\nTexte")
        let avec = editeur("---\ntitle: A\nicon: 🏔️\ncover: a.png\n---\n\n# Titre\n\nTexte")
        let lmSans = sans.textView.textLayoutManager!
        lmSans.ensureLayout(for: lmSans.documentRange)
        let lmAvec = avec.textView.textLayoutManager!
        lmAvec.ensureLayout(for: lmAvec.documentRange)

        var fragsSans: [CGRect] = []
        lmSans.enumerateTextLayoutFragments(from: lmSans.documentRange.location) { f in
            fragsSans.append(f.layoutFragmentFrame)
            return true
        }
        var fragsAvec: [CGRect] = []
        lmAvec.enumerateTextLayoutFragments(from: lmAvec.documentRange.location) { f in
            fragsAvec.append(f.layoutFragmentFrame)
            return true
        }

        let finEntete = avec.analysis.yamlEnd
        for k in 0...finEntete {
            #expect(fragsAvec[k].height <= 0.01)
        }

        // Le premier bloc visible (# Titre) dans `avec` doit avoir exactement la même hauteur que le bloc 0 de `sans` (pas de 22 pt parasite)
        let fragTitreSans = fragsSans[0]
        let fragTitreAvec = fragsAvec[finEntete + 2] // après la ligne vide cachée
        #expect(abs(fragTitreAvec.height - fragTitreSans.height) < 0.1)
    }
}

/// La couverture choisie (fichier image) : copiée dans le dossier de la page, `cover:` écrit, un seul pas d'annulation.
@MainActor @Suite struct EnTetePageCouvertureEditeurTests {
    @Test func ajouterUneCouverture() throws {
        let p = try PageAvecImages()
        defer { try? FileManager.default.removeItem(at: p.dossier) }
        let source = try p.image("choix/ciel bleu.png", 1200, 400)
        let e = p.editeur("# T")
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        e.setPageCover(source)
        #expect(e.text == "---\ncover: Page/ciel bleu.png\n---\n# T")
        #expect(FileManager.default.fileExists(atPath: p.dossier.appendingPathComponent("Page/ciel bleu.png").path))
        #expect(e.pageCover == "Page/ciel bleu.png")
        #expect(e.pageCoverLocation == .file(p.dossier.appendingPathComponent("Page/ciel bleu.png")))
        undo.undo()
        #expect(e.text == "# T", "un seul pas d'annulation")
    }

    @Test func retirerLaCouvertureGardeLeFichierImage() throws {
        let p = try PageAvecImages()
        defer { try? FileManager.default.removeItem(at: p.dossier) }
        let source = try p.image("choix/ciel.png", 600, 200)
        let e = p.editeur("---\nicon: 😀\n---\n# T")
        e.setPageCover(source)
        #expect(e.text == "---\nicon: 😀\ncover: Page/ciel.png\n---\n# T")
        e.removePageCover()
        #expect(e.text == "---\nicon: 😀\n---\n# T")
        #expect(FileManager.default.fileExists(atPath: p.dossier.appendingPathComponent("Page/ciel.png").path), "le fichier reste sur le disque (comme pour une image retirée)")
    }

    @Test func pasUneImageNeChangeRien() throws {
        let p = try PageAvecImages()
        defer { try? FileManager.default.removeItem(at: p.dossier) }
        let texte = p.dossier.appendingPathComponent("notes.txt")
        try Data([1]).write(to: texte)
        let e = p.editeur("# T")
        e.setPageCover(texte)
        #expect(e.text == "# T")
    }

    @Test func documentJamaisEnregistreProposeDEnregistrerDAbord() throws {
        let p = try PageAvecImages()
        defer { try? FileManager.default.removeItem(at: p.dossier) }
        let source = try p.image("choix/ciel.png", 600, 200)
        let e = editeur("# T")
        #expect(e.documentURL == nil)
        var demandes = 0
        e.saveBeforeAddingImages = { done in
            demandes += 1
            e.documentURL = p.page
            done(true)
        }
        e.setPageCover(source)
        #expect(demandes == 1)
        #expect(e.text == "---\ncover: Page/ciel.png\n---\n# T")
        // Annulé : rien ne change.
        let e2 = editeur("# T")
        e2.saveBeforeAddingImages = { done in done(false) }
        e2.setPageCover(source)
        #expect(e2.text == "# T")
    }

    @Test func couvertureDuWebSeLitSansRienCopier() {
        let e = editeur("---\ncover: https://exemple.org/c.jpg\n---\n# T")
        e.theme.remoteImages = .always // page hors d'un Space : bloquée d'office (Q100)
        #expect(e.pageCoverLocation == .remote(URL(string: "https://exemple.org/c.jpg")!))
    }
}
