import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Sans page ouverte, le focus va à la liste de la barre latérale, pas au champ de recherche (décision Q19) : à
/// l'ouverture de la fenêtre, et quand la page affichée disparaît. Il n'est pas pris à un champ qui l'a.
@MainActor @Suite(.serialized) struct FocusSansPageTests {
    @Test func sansPageLeFocusVaALaListeDeLaBarre() throws {
        let t = try SpaceTemp(["A.md": "a\n", "B.md": "b\n"])
        let fenetre = try #require(t.fenetre.window)
        let liste = t.fenetre.sidebar.outline
        #expect(fenetre.firstResponder === liste)

        // La page affichée disparaît : retour à « No page open », le focus revient à la liste.
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        _ = fenetre.makeFirstResponder(fenetre)
        t.fenetre.pageDeleted()
        #expect(t.fenetre.session == nil)
        #expect(fenetre.firstResponder === liste)

        // Le champ de recherche a le focus : il le garde.
        t.fenetre.open(t.url.appendingPathComponent("B.md"))
        t.fenetre.searchInSpace(nil)
        #expect(t.fenetre.sidebar.search.field.currentEditor() != nil)
        t.fenetre.pageDeleted()
        #expect(t.fenetre.sidebar.search.field.currentEditor() != nil)
    }
}
