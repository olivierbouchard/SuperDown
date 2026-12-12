import Foundation
import Testing
@testable import SuperDownSpace

@Suite struct DocumentCloserTests {
    final class MockCandidate: UntitledDocumentCandidate {
        var hasFileURL: Bool
        var isEmpty: Bool
        var isEdited: Bool
        var canUndo: Bool
        var canRedo: Bool
        var hasEverBeenEdited: Bool
        var wasClosed = false

        init(hasFileURL: Bool, isEmpty: Bool, isEdited: Bool, canUndo: Bool = false, canRedo: Bool = false, hasEverBeenEdited: Bool = false) {
            self.hasFileURL = hasFileURL
            self.isEmpty = isEmpty
            self.isEdited = isEdited
            self.canUndo = canUndo
            self.canRedo = canRedo
            self.hasEverBeenEdited = hasEverBeenEdited
        }

        func closeDocument() {
            wasClosed = true
        }
    }

    // MARK: Cas 1 — Document neuf, vide, non enregistré et jamais touché : doit être fermé

    @Test func documentNeufViergeEstFerme() {
        let should = DocumentCloser.shouldClose(
            hasFileURL: false,
            isEmpty: true,
            isEdited: false,
            canUndo: false,
            canRedo: false,
            hasEverBeenEdited: false
        )
        #expect(should == true)
    }

    // MARK: Cas 2 — Document avec du texte : jamais fermé

    @Test func documentAvecTexteNonFerme() {
        let should = DocumentCloser.shouldClose(
            hasFileURL: false,
            isEmpty: false,
            isEdited: false,
            canUndo: false,
            canRedo: false,
            hasEverBeenEdited: false
        )
        #expect(should == false)
    }

    // MARK: Cas 3 — Document où l'on a tapé puis effacé : jamais fermé

    @Test func documentTapePuisEffaceNonFerme() {
        let should = DocumentCloser.shouldClose(
            hasFileURL: false,
            isEmpty: true,
            isEdited: false,
            canUndo: true,
            canRedo: false,
            hasEverBeenEdited: true
        )
        #expect(should == false)
    }

    @Test func documentTapePuisToutEffaceSansAnnulationNonFerme() {
        let should = DocumentCloser.shouldClose(
            hasFileURL: false,
            isEmpty: true,
            isEdited: false,
            canUndo: false,
            canRedo: false,
            hasEverBeenEdited: true
        )
        #expect(should == false)
    }

    // MARK: Cas 4 — Document où l'on a tapé puis ⌘Z : jamais fermé

    @Test func documentAnnuleParCmdZNonFerme() {
        let should = DocumentCloser.shouldClose(
            hasFileURL: false,
            isEmpty: true,
            isEdited: false,
            canUndo: false,
            canRedo: true,
            hasEverBeenEdited: true
        )
        #expect(should == false)
    }

    // MARK: Cas 5 — Document marqué édité : jamais fermé

    @Test func documentMarqueEditeNonFerme() {
        let should = DocumentCloser.shouldClose(
            hasFileURL: false,
            isEmpty: true,
            isEdited: true,
            canUndo: false,
            canRedo: false,
            hasEverBeenEdited: false
        )
        #expect(should == false)
    }

    // MARK: Cas 6 — Document déjà enregistré sur le disque : jamais fermé

    @Test func documentEnregistreSurDisqueNonFerme() {
        let should = DocumentCloser.shouldClose(
            hasFileURL: true,
            isEmpty: true,
            isEdited: false,
            canUndo: false,
            canRedo: false,
            hasEverBeenEdited: false
        )
        #expect(should == false)
    }

    // MARK: Intégration — closeCleanDocuments ne ferme que les vierges

    @Test func closeCleanDocumentsFermeSeulementLesVierges() {
        let vierge = MockCandidate(hasFileURL: false, isEmpty: true, isEdited: false)
        let avecTexte = MockCandidate(hasFileURL: false, isEmpty: false, isEdited: false)
        let enregistre = MockCandidate(hasFileURL: true, isEmpty: true, isEdited: false)
        let efface = MockCandidate(hasFileURL: false, isEmpty: true, isEdited: false, canUndo: true, hasEverBeenEdited: true)

        DocumentCloser.closeCleanDocuments([vierge, avecTexte, enregistre, efface])

        #expect(vierge.wasClosed == true)
        #expect(avecTexte.wasClosed == false)
        #expect(enregistre.wasClosed == false)
        #expect(efface.wasClosed == false)
    }

    // MARK: Intégration — SpaceWindows.open déclenche la fermeture

    @Test @MainActor func spaceWindowsOpenDeclencheFermeture() throws {
        let tmp = try SpaceTemp(["Test.md": "bonjour"])
        var hookAppele = false
        // Un registre à part, dont les fenêtres ne s'affichent pas : rien n'apparaît sur l'écran des tests.
        let fenetres = SpaceWindows()
        fenetres.bringToFront = { _ in }
        fenetres.closeCleanUntitledDocuments = {
            hookAppele = true
        }
        let c = fenetres.open(tmp.space)
        defer { fenetres.closed(c) }
        #expect(hookAppele == true)
    }
}
