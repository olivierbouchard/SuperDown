import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

nonisolated private let debutPage = "# Titre\n\nUn mot.\n\n![photo](Page/photo.png)"

/// Issue Gitea #2, bug 3 : clic sous l'image quand c'est le dernier bloc. Le curseur va sur une nouvelle ligne vide
/// dessous, avec le texte d'aide ; le fichier ne change qu'à la première frappe.
@MainActor @Suite(.serialized) struct LigneApresImageTests {
    static let debut = debutPage

    /// L'éditeur dans une fenêtre, l'image prête, et le nombre d'appels de `onChange` (une modification du fichier).
    func page(_ texte: String) throws -> (EditorController, NSWindow, () -> Int) {
        let p = try PageAvecImages()
        try p.image("Page/photo.png", 1200, 800)
        let e = p.editeur(texte)
        let w = e.dansUneFenetre(hauteur: 900)
        e.attendreImages()
        var changements = 0
        e.onChange = { changements += 1 }
        return (e, w, { changements })
    }

    func ligneImage(_ e: EditorController) throws -> Int {
        try #require((0..<e.analysis.lines.count).first { e.analysis.styles[$0].kind == .image })
    }

    /// Un point sous l'image, dans la zone de texte (même sous le bloc, pas seulement sous le texte).
    func sousLImage(_ e: EditorController, _ dy: CGFloat = 30) throws -> CGPoint {
        let l = try ligneImage(e)
        let r = try #require(e.lineRect(l))
        return CGPoint(x: r.midX, y: r.maxY + dy)
    }

    @Test(arguments: [debutPage, debutPage + "\n"])
    func clicSousLImageMetLeCurseurSurUneLigneVide(texte: String) throws {
        let (e, w, changements) = try page(texte)
        #expect(e.placeCaretBelowTrailingImage(at: try sousLImage(e)))
        let fin = e.storage.length
        #expect(e.textView.selectedRange() == NSRange(location: fin, length: 0))
        #expect(e.selectedImageLine == nil)
        #expect(e.analysis.styles[e.analysis.lines.line(containing: fin)].kind == .empty)
        #expect(e.storage.string == Self.debut + "\n\n")
        // Le fichier : le texte du document ne change pas, rien n'est signalé comme modifié.
        #expect(e.text == texte)
        #expect(changements() == 0)
        // Le texte d'aide est sur la nouvelle ligne.
        w.makeFirstResponder(e.textView)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        e.updatePlaceholder()
        #expect(!e.placeholderLabel.isHidden)
        _ = w
    }

    @Test func finDeLigneEnRetourChariot() throws {
        let texte = "# Titre\r\n\r\nUn mot.\r\n\r\n![photo](Page/photo.png)"
        let (e, w, _) = try page(texte)
        #expect(e.placeCaretBelowTrailingImage(at: try sousLImage(e)))
        #expect(e.storage.string == texte + "\r\n\r\n")
        #expect(e.text == texte)
        _ = w
    }

    @Test(arguments: [debutPage, debutPage + "\n"])
    func premiereFrappeEcritLaLigne(texte: String) throws {
        let (e, w, changements) = try page(texte)
        #expect(e.placeCaretBelowTrailingImage(at: try sousLImage(e)))
        e.textView.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(e.text.debugDescription == (Self.debut + "\n\na").debugDescription)
        #expect(e.storage.string == e.text)
        #expect(changements() >= 1)
        _ = w
    }

    @Test(arguments: [debutPage, debutPage + "\n"])
    func quitterSansFrapperRendLeTexte(texte: String) throws {
        let (e, w, changements) = try page(texte)
        #expect(e.placeCaretBelowTrailingImage(at: try sousLImage(e)))
        e.textView.setSelectedRange(NSRange(location: 3, length: 0))
        #expect(e.storage.string == texte)
        #expect(e.text == texte)
        #expect(e.textView.selectedRange() == NSRange(location: 3, length: 0))
        #expect(changements() == 0)
        _ = w
    }

    @Test func retourArriereSansFrapperRendLImageSelectionnee() throws {
        let (e, w, changements) = try page(Self.debut)
        #expect(e.placeCaretBelowTrailingImage(at: try sousLImage(e)))
        #expect(e.textView(e.textView, doCommandBy: #selector(NSResponder.deleteBackward(_:))))
        #expect(e.storage.string == Self.debut)
        let l = try ligneImage(e)
        #expect(e.selectedImageLine == l)
        #expect(changements() == 0)
        _ = w
    }

    @Test func clicSurLImageOuSousUnAutreBlocNeChangeRien() throws {
        let (e, w, _) = try page(Self.debut)
        let l = try ligneImage(e)
        let r = try #require(e.lineRect(l))
        #expect(!e.placeCaretBelowTrailingImage(at: CGPoint(x: r.midX, y: r.midY)))
        #expect(e.storage.string == Self.debut)
        let (f, w2, _) = try page(Self.debut + "\n\nFin.")
        let lf = try ligneImage(f)
        let rf = try #require(f.lineRect(lf))
        #expect(!f.placeCaretBelowTrailingImage(at: CGPoint(x: rf.midX, y: rf.maxY + 60)))
        #expect(f.storage.string == Self.debut + "\n\nFin.")
        _ = (w, w2)
    }

    /// Une ligne vide visible existe déjà après l'image : le clic ordinaire y met le curseur, rien à ajouter.
    @Test func ligneVideDejaPresenteNeRienAjoute() throws {
        let (e, w, _) = try page(Self.debut + "\n\n")
        #expect(!e.placeCaretBelowTrailingImage(at: try sousLImage(e)))
        #expect(e.storage.string == Self.debut + "\n\n")
        _ = w
    }

    /// La page rouverte, ou le texte relu depuis le disque : plus de ligne provisoire.
    @Test func texteRemplaceOublieLaLigneProvisoire() throws {
        let (e, w, _) = try page(Self.debut)
        #expect(e.placeCaretBelowTrailingImage(at: try sousLImage(e)))
        e.replaceAll(with: "Autre texte")
        #expect(e.storage.string == "Autre texte")
        #expect(e.text == "Autre texte")
        _ = w
    }

    /// La cause du « pas de curseur » : sous l'image d'une page qui finit par un retour à la ligne, le clic tombait sur
    /// la ligne vide finale, dont le début est la fin du texte ; `toggleTask(at:)` lisait un attribut hors du texte
    /// (NSRangeException) et le clic était perdu.
    @Test func clicSurLaLigneFinaleVideNeLeveAucuneException() throws {
        let (e, w, _) = try page(Self.debut + "\n")
        #expect(e.analysis.lines.starts[e.analysis.lines.count - 1] == e.storage.length)
        #expect(!e.toggleTask(at: try sousLImage(e)))
        _ = w
    }

    /// ⌘Z après la première frappe sur la ligne provisoire : la frappe s'annule ; le texte garde la ligne vide ajoutée par
    /// le clic (devenue du texte à la frappe), sans la lettre.
    @Test(arguments: [debutPage, debutPage + "\n"])
    func annulerApresLaPremiereFrappe(texte: String) throws {
        let (e, w, _) = try page(texte)
        #expect(e.placeCaretBelowTrailingImage(at: try sousLImage(e)))
        e.textView.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(e.text == Self.debut + "\n\na")
        e.textView.undoManager?.undo()
        // La ligne ajoutée reste (elle est devenue du texte à la frappe) : la page finit par la ligne vide, sans la lettre.
        #expect(e.text == Self.debut + "\n\n")
        #expect(e.storage.string == e.text)
        #expect(e.textView.selectedRange() == NSRange(location: e.storage.length, length: 0))
        e.textView.undoManager?.redo()
        #expect(e.text == Self.debut + "\n\na")
        _ = w
    }

    /// ⌘Z juste après le clic, avant toute frappe : l'annulation porte sur la modification d'avant, et la ligne provisoire
    /// disparaît d'abord (elle n'est pas du texte).
    @Test func annulerAvantLaFrappeRetireLaLigneProvisoire() throws {
        let (e, w, _) = try page(Self.debut)
        e.textView.undoManager?.removeAllActions()
        e.textView.setSelectedRange(NSRange(location: 3, length: 0))
        e.textView.insertText("X", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(e.text.hasPrefix("# TXitre") || e.text.contains("X"))
        #expect(e.placeCaretBelowTrailingImage(at: try sousLImage(e)))
        e.textView.undoManager?.undo()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        #expect(e.text == Self.debut)
        #expect(e.storage.string == Self.debut)
        _ = w
    }
}
