import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Le nombre de mots dans la page d'un Space (Q152) : l'étiquette est dans la zone de la page, suit la page ouverte, et
/// disparaît avec elle quand aucune page n'est ouverte ou qu'un autre fichier est montré. Aucune fenêtre affichée.
@MainActor @Suite struct NombreDeMotsSpaceTests {
    @Test func etiquetteDansLaPage() throws {
        let reglages = WordCountSettings(defaults: AppDefaults.temporary())
        let e = EditorController(text: "# Titre\n\nTrois mots ici")
        let pvc = PageViewController(editor: e, wordCountSettings: reglages)
        pvc.wordCount.locale = Locale(identifier: "en_US")
        _ = pvc.view
        pvc.show(page: true)
        #expect(pvc.wordCount.label == nil, "caché d'office : aucune vue")
        reglages.isShown = true
        let label = try #require(pvc.wordCount.label)
        #expect(label.isDescendant(of: pvc.view))
        #expect(label.title == "4 words")
        // Une autre page s'ouvre dans le même éditeur.
        e.replaceAll(with: "Un deux")
        pvc.wordCount.flush()
        #expect(label.title == "2 words")
        // Sans page : l'étiquette part avec la zone de la page.
        pvc.show(page: false)
        #expect(label.isHiddenOrHasHiddenAncestor)
        pvc.show(page: true)
        #expect(!label.isHiddenOrHasHiddenAncestor)
    }
}
