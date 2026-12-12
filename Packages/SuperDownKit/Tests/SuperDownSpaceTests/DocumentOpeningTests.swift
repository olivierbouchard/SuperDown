import AppKit
import Foundation
import SuperDownCore
@testable import SuperDownSpace
import Testing

@Suite struct DocumentOpeningTests {
    @Test @MainActor func dansSpaceOuvreDansSaFenetre() throws {
        let tmp = try SpaceTemp(["Accueil.md": "salut"])
        let file = tmp.url.appendingPathComponent("Accueil.md")

        let dest = DocumentOpening.destination(
            for: file,
            spaceContaining: tmp.space,
            foregroundController: nil,
            lastUsedSpace: nil
        )

        #expect(dest == .space(tmp.space))
    }

    @Test @MainActor func horsSpaceAvecFenetreAuPremierPlanOuvreEnNouvelOnglet() throws {
        let tmp = try SpaceTemp(["Accueil.md": "salut"])
        let horsSpace = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString).md")
        try Data("hors space".utf8).write(to: horsSpace)
        defer { try? FileManager.default.removeItem(at: horsSpace) }

        let dest = DocumentOpening.destination(
            for: horsSpace,
            spaceContaining: nil,
            foregroundController: tmp.fenetre,
            lastUsedSpace: tmp.space
        )

        #expect(dest == .newTab(tmp.fenetre))
    }

    @Test @MainActor func horsSpaceSansFenetreOuverteMaisSpaceExisteOuvreDernierSpace() throws {
        let tmp = try SpaceTemp(["Accueil.md": "salut"])
        let horsSpace = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString).md")
        try Data("hors space".utf8).write(to: horsSpace)
        defer { try? FileManager.default.removeItem(at: horsSpace) }

        let dest = DocumentOpening.destination(
            for: horsSpace,
            spaceContaining: nil,
            foregroundController: nil,
            lastUsedSpace: tmp.space
        )

        #expect(dest == .lastUsedSpace(tmp.space))
    }

    @Test func aucunSpaceExisteOuvreFenetreSimple() {
        let horsSpace = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString).md")

        let dest = DocumentOpening.destination(
            for: horsSpace,
            spaceContaining: nil,
            foregroundController: nil,
            lastUsedSpace: nil
        )

        #expect(dest == .standalone)
    }

    @Test @MainActor func ouvrirFichierHorsSpaceDansFenetreDeSpace() throws {
        let tmp = try SpaceTemp(["Accueil.md": "salut"])
        let horsSpace = FileManager.default.temporaryDirectory.appendingPathComponent("externe-\(UUID().uuidString).md")
        try Data("Texte externe initial".utf8).write(to: horsSpace)
        defer { try? FileManager.default.removeItem(at: horsSpace) }

        let ancienneLastPage = tmp.fenetre.space.lastPage

        // Ouvre le fichier hors Space
        tmp.fenetre.open(horsSpace)

        #expect(tmp.fenetre.session?.url.standardizedFileURL == horsSpace.standardizedFileURL)
        #expect(tmp.fenetre.editor.text == "Texte externe initial")
        #expect(tmp.fenetre.window?.title == horsSpace.lastPathComponent, "avec .md (Q197)")
        #expect(tmp.fenetre.titreBarre.titre.stringValue == horsSpace.lastPathComponent)
        #expect(tmp.fenetre.sidebar.outline.selectedRow == -1)
        #expect(tmp.fenetre.space.lastPage != horsSpace)
        #expect(tmp.fenetre.space.lastPage == ancienneLastPage)

        // Modification et enregistrement
        tmp.fenetre.editor.replaceAll(with: "Texte externe modifié")
        tmp.fenetre.session?.save()
        let contenuDisque = try String(contentsOf: horsSpace, encoding: .utf8)
        #expect(contenuDisque == "Texte externe modifié")
    }
}
