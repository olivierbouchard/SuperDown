import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Le plan du document dans la page d'un Space (Q152, 6/11) : dans la zone de la page, suit la page ouverte, disparaît
/// avec elle (aucune page, autre fichier montré). Aucune fenêtre affichée.
@MainActor @Suite struct PlanDuDocumentSpaceTests {
    @Test func planDansLaPage() throws {
        let reglages = OutlineSettings(defaults: AppDefaults.temporary())
        let e = EditorController(text: "# Un\n\ntexte\n\n## Deux\n\ntexte\n")
        let pvc = PageViewController(editor: e, wordCountSettings: WordCountSettings(defaults: AppDefaults.temporary()),
                                     outlineSettings: reglages)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 700), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.contentView = pvc.view
        defer { window.contentView = nil }
        pvc.show(page: true)
        pvc.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 700)
        pvc.view.layoutSubtreeIfNeeded()
        #expect(!window.isVisible)
        pvc.outline.flush()
        let bars = try #require(pvc.outline.bars)
        #expect(bars.isDescendant(of: pvc.view))
        #expect(pvc.outline.isVisible, "montré d'office, deux titres, assez de place")
        // Une autre page s'ouvre dans le même éditeur.
        e.replaceAll(with: "# Seul\n")
        pvc.outline.flush()
        #expect(pvc.outline.headings.map(\.title) == ["Seul"] && !pvc.outline.isVisible)
        e.replaceAll(with: "# A\n\n## B\n\n## C\n")
        pvc.outline.flush()
        #expect(pvc.outline.isVisible)
        // Sans page : le plan part avec la zone de la page.
        pvc.show(page: false)
        #expect(bars.isHiddenOrHasHiddenAncestor)
        pvc.show(page: true)
        #expect(!bars.isHiddenOrHasHiddenAncestor)
        // View › Show Outline décoché : la vue part.
        reglages.isShown = false
        #expect(pvc.outline.bars == nil)
    }
}
