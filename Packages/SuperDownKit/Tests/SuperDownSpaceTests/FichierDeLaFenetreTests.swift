import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Issue #21 : la fenêtre d'un Space dit à macOS quel fichier elle montre (`representedURL`, lu par l'Accessibilité
/// comme `AXDocument`), pour les outils qui lisent les fenêtres du Mac. Rien de visible : le titre de macOS est caché.
@MainActor @Suite struct FichierDeLaFenetreTests {
    private func egaux(_ a: URL?, _ b: URL) -> Bool { a?.standardizedFileURL == b.standardizedFileURL }

    @Test func ouvertureDUnSpaceSansPageNeMontreAucunFichier() throws {
        let t = try SpaceTemp(["A.md": "a"])
        #expect(t.fenetre.window?.representedURL == nil)
    }

    @Test func pageOuvertePuisAutrePagePuisAucune() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"])
        let a = t.url.appendingPathComponent("A.md"), b = t.url.appendingPathComponent("B.md")
        t.fenetre.open(a)
        #expect(egaux(t.fenetre.window?.representedURL, a))
        t.fenetre.open(b)
        #expect(egaux(t.fenetre.window?.representedURL, b))
        t.fenetre.showEmpty()
        #expect(t.fenetre.window?.representedURL == nil)
        #expect(t.lire("A.md") == "a" && t.lire("B.md") == "b", "les fichiers ne sont pas réécrits")
    }

    @Test func fichierAutreQuUnePageEtRetourEnArriere() throws {
        let t = try SpaceTemp(["A.md": "a", "doc.pdf": "pas un vrai pdf"])
        let a = t.url.appendingPathComponent("A.md"), pdf = t.url.appendingPathComponent("doc.pdf")
        t.fenetre.open(a)
        t.fenetre.showFile(pdf)
        #expect(egaux(t.fenetre.window?.representedURL, pdf))
        t.fenetre.goBack(nil)
        #expect(egaux(t.fenetre.window?.representedURL, a))
    }

    @Test func pageRenommeeOuDeplacee() throws {
        let t = try SpaceTemp(["A.md": "a", "Dossier/": ""])
        let a = t.url.appendingPathComponent("A.md")
        let neuf = t.url.appendingPathComponent("Renommee.md")
        let deplace = t.url.appendingPathComponent("Dossier/Renommee.md")
        t.fenetre.open(a)
        try FileManager.default.moveItem(at: a, to: neuf)
        t.fenetre.pageMoved(from: a, to: neuf)
        #expect(egaux(t.fenetre.window?.representedURL, neuf))
        try FileManager.default.moveItem(at: neuf, to: deplace)
        t.fenetre.pageMoved(from: neuf, to: deplace)
        #expect(egaux(t.fenetre.window?.representedURL, deplace))
    }

    @Test func fichierAutreRenommeOuDeplace() throws {
        let t = try SpaceTemp(["doc.pdf": "pas un vrai pdf", "Dossier/": ""])
        let pdf = t.url.appendingPathComponent("doc.pdf")
        let neuf = t.url.appendingPathComponent("Dossier/autre.pdf")
        t.fenetre.showFile(pdf)
        try FileManager.default.moveItem(at: pdf, to: neuf)
        t.fenetre.pageMoved(from: pdf, to: neuf)
        #expect(egaux(t.fenetre.window?.representedURL, neuf))
    }

    /// Le point d'édition et le titre ne changent pas.
    @Test func pageModifieeGardeSonPointEtSonTitre() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let a = t.url.appendingPathComponent("A.md")
        t.fenetre.open(a)
        #expect(t.fenetre.window?.title == "A.md")
        #expect(t.fenetre.window?.isDocumentEdited == false)
        t.fenetre.editor.textView.insertText("x", replacementRange: NSRange(location: 1, length: 0))
        #expect(egaux(t.fenetre.window?.representedURL, a))
        #expect(t.fenetre.window?.title == "A.md")
    }

    /// Ce que lit l'Accessibilité (`AXDocument`) : l'adresse du fichier en texte.
    @Test func attributAXDocument() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let a = t.url.appendingPathComponent("A.md")
        t.fenetre.open(a)
        let doc = t.fenetre.window?.accessibilityDocument()
        #expect(doc == a.standardizedFileURL.absoluteString || doc == a.absoluteString, "AXDocument = \(doc ?? "nil")")
        t.fenetre.showEmpty()
        #expect(t.fenetre.window?.accessibilityDocument() == nil)
    }

    /// Rien de visible : l'icône de document de macOS (proxy) n'apparaît pas, le titre de macOS reste caché.
    @Test func iconeDeDocumentCachee() throws {
        let t = try SpaceTemp(["A.md": "a"])
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        let w = try #require(t.fenetre.window)
        // Affichée hors écran : la barre de titre n'existe qu'après le premier dessin.
        w.setFrame(NSRect(x: 0, y: 0, width: 1100, height: 760), display: true)
        w.layoutIfNeeded()
        w.displayIfNeeded()
        #expect(w.titleVisibility == .hidden)
        #expect(w.representedURL != nil)
        let icone = w.standardWindowButton(.documentIconButton)
        #expect(icone == nil || icone?.isHidden == true || icone?.superview == nil,
                "l'icône de document est visible : \(String(describing: icone))")
    }
}
