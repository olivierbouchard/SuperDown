import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

@MainActor @Suite(.serialized) struct FichiersTexteEtCodeSpaceTests {
    static let fichiers = [
        "Accueil.md": "Bonjour",
        "app.py": "print('hello')",
        "notes.txt": "mon bloc note",
        "photo.png": "image",
    ]

    @Test func clicSurFichierCodeOuTexteOuvreDansEditeur() throws {
        let t = try SpaceTemp(Self.fichiers)
        let sidebar = t.fenetre.sidebar
        let itemPy = try #require(t.element("app.py"))

        sidebar.activate(itemPy, newTab: false)

        // Doit être ouvert dans l'éditeur, pas dans Quick Look
        #expect(t.fenetre.page.fileViewer == nil)
        #expect(!t.fenetre.page.editor.scrollView.isHidden)
        #expect(t.fenetre.editor.text == "print('hello')")
        #expect(t.fenetre.titreBarre.titre.stringValue == "app.py")
        #expect(t.fenetre.window?.title == "app.py")
        #expect(t.fenetre.page.headerView.isHidden)

        // Idem pour notes.txt
        let itemTxt = try #require(t.element("notes.txt"))
        sidebar.activate(itemTxt, newTab: false)
        #expect(t.fenetre.page.fileViewer == nil)
        #expect(!t.fenetre.page.editor.scrollView.isHidden)
        #expect(t.fenetre.editor.text == "mon bloc note")
        #expect(t.fenetre.titreBarre.titre.stringValue == "notes.txt")
        #expect(t.fenetre.window?.title == "notes.txt")
        #expect(t.fenetre.page.headerView.isHidden)
    }

    @Test func historiqueRouvreDansEditeur() throws {
        let t = try SpaceTemp(Self.fichiers)
        let accueilURL = t.url.appendingPathComponent("Accueil.md")
        let appURL = t.url.appendingPathComponent("app.py")

        t.fenetre.open(accueilURL)
        #expect(t.fenetre.titreBarre.titre.stringValue == "Accueil.md")

        t.fenetre.open(appURL)
        #expect(t.fenetre.titreBarre.titre.stringValue == "app.py")

        t.fenetre.goBack(nil)
        #expect(t.fenetre.titreBarre.titre.stringValue == "Accueil.md")
        #expect(t.fenetre.page.fileViewer == nil)

        t.fenetre.goForward(nil)
        #expect(t.fenetre.titreBarre.titre.stringValue == "app.py")
        #expect(t.fenetre.page.fileViewer == nil)
        #expect(t.fenetre.editor.text == "print('hello')")
    }

    @Test func couleurNormaleDansBarreLaterale() throws {
        let t = try SpaceTemp(Self.fichiers)
        let outline = t.fenetre.sidebar.outline
        let rowPy = outline.row(forItem: try #require(t.element("app.py")))
        let cellPy = try #require(outline.view(atColumn: 0, row: rowPy, makeIfNecessary: true) as? SidebarCell)

        #expect(cellPy.textField?.textColor == NSColor.labelColor)
    }

    @Test func renommerParLeTitreGardeExtension() throws {
        let t = try SpaceTemp(Self.fichiers)
        let appURL = t.url.appendingPathComponent("app.py")
        t.fenetre.open(appURL)

        let reussi = t.fenetre.renameFromTitle("script")
        #expect(reussi)
        #expect(t.fenetre.titreBarre.titre.stringValue == "script.py")
        #expect(t.fenetre.window?.title == "script.py")
        #expect(t.existe("script.py"))
        #expect(!t.existe("app.py"))
    }
}
