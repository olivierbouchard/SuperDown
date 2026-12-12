import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Q197 (2026-12-08) : l'extension `.md` est montrée dans les titres (pastille de l'onglet actif, onglets inactifs, titre
/// de la fenêtre), comme les autres fichiers montrent la leur (`app.py`). Au double-clic, seul le nom sans `.md` est
/// choisi (comme le Finder) ; `.md` est gardé si on ne l'écrit pas. La barre latérale ne change pas.
@MainActor @Suite(.serialized) struct ExtensionDansLeTitreTests {
    private func fenetre(_ t: SpaceTemp, page: String) -> (SpaceWindows, SpaceWindowController) {
        let f = SpaceWindows()
        f.bringToFront = { _ in }
        let c = f.open(t.space, page: t.url.appendingPathComponent(page))
        c.window?.setFrame(NSRect(x: 0, y: 0, width: 1100, height: 760), display: true)
        c.window?.layoutIfNeeded()
        c.window?.displayIfNeeded()
        return (f, c)
    }

    /// Tape `texte` à la place de la sélection du champ, puis Entrée.
    private func renomme(_ c: SpaceWindowController, en texte: String, choixAttendu: NSRange) throws {
        let tb = c.titreBarre
        tb.beginEditing()
        let editeur = try #require(tb.titre.currentEditor() as? NSTextView)
        #expect(editeur.selectedRange() == choixAttendu, "choisi : \(editeur.selectedRange())")
        editeur.insertText(texte, replacementRange: editeur.selectedRange())
        _ = tb.control(tb.titre, textView: editeur, doCommandBy: #selector(NSResponder.insertNewline(_:)))
    }

    @Test func titresAvecExtension() throws {
        let t = try SpaceTemp(["Journal de bord.md": "j", "B.md": "b", "app.py": "x = 1"])
        let (f, c) = fenetre(t, page: "Journal de bord.md")
        defer { f.closed(c) }
        #expect(c.titreBarre.titre.stringValue == "Journal de bord.md")
        #expect(c.window?.title == "Journal de bord.md", "le titre de la fenêtre (menu Window) aussi")
        c.openInNewTab(t.url.appendingPathComponent("B.md"))
        #expect(c.titreBarre.titre.stringValue == "B.md")
        #expect(c.titreBarre.inactifs.map(\.titre) == ["Journal de bord.md"], "l'onglet inactif aussi")
        c.open(t.url.appendingPathComponent("app.py"))
        #expect(c.titreBarre.titre.stringValue == "app.py", "les autres fichiers, comme avant")
        // La barre latérale ne change pas.
        #expect(t.lignesDe(c).contains("Journal de bord"))
        #expect(!t.lignesDe(c).contains("Journal de bord.md"))
    }

    /// Double-clic : « Journal de bord » est choisi, pas « .md » ; taper un nom garde `.md`.
    @Test func renommerGardeLExtension() throws {
        let t = try SpaceTemp(["Journal de bord.md": "j"])
        let (f, c) = fenetre(t, page: "Journal de bord.md")
        defer { f.closed(c) }
        try renomme(c, en: "Carnet", choixAttendu: NSRange(location: 0, length: 15))
        #expect(t.existe("Carnet.md") && !t.existe("Journal de bord.md"))
        #expect(c.titreBarre.titre.stringValue == "Carnet.md")
    }

    /// Le nom tapé sans extension (tout remplacé) garde `.md` ; avec `.md`, il n'est pas doublé.
    @Test func extensionGardeeOuEcrite() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        try renomme(c, en: "Sans", choixAttendu: NSRange(location: 0, length: 1))
        #expect(t.existe("Sans.md"))
        c.titreBarre.beginEditing()
        let editeur = try #require(c.titreBarre.titre.currentEditor() as? NSTextView)
        #expect(editeur.string == "Sans.md")
        editeur.selectAll(nil)
        editeur.insertText("Tout", replacementRange: editeur.selectedRange())
        _ = c.titreBarre.control(c.titreBarre.titre, textView: editeur, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(t.existe("Tout.md"), "tout remplacé sans .md : .md est gardé")
        #expect(!t.existe("Tout.md.md"))
        // Tout remplacé par un nom avec .md : pas de .md en double.
        c.titreBarre.beginEditing()
        let champ = try #require(c.titreBarre.titre.currentEditor() as? NSTextView)
        champ.selectAll(nil)
        champ.insertText("Avec.md", replacementRange: champ.selectedRange())
        _ = c.titreBarre.control(c.titreBarre.titre, textView: champ, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(t.existe("Avec.md") && !t.existe("Avec.md.md"))
        #expect(c.titreBarre.titre.stringValue == "Avec.md")
    }

    /// Un nom inchangé (Entrée sans rien taper) ne renomme rien.
    @Test func nomInchangeRienARenommer() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let (f, c) = fenetre(t, page: "A.md")
        defer { f.closed(c) }
        var renommages = 0
        let avant = c.titreBarre.onRename
        c.titreBarre.onRename = { renommages += 1; return avant($0) }
        c.titreBarre.beginEditing()
        let editeur = try #require(c.titreBarre.titre.currentEditor() as? NSTextView)
        _ = c.titreBarre.control(c.titreBarre.titre, textView: editeur, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(renommages == 0)
        #expect(t.existe("A.md"))
    }
}
