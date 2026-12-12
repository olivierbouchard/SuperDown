import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Tests de la vue d'en-tête (PageHeaderView) : couverture, icône, boutons de survol, mode brut et popover emoji.
@MainActor @Suite struct EnTetePageVueTests {
    private func vue(_ texte: String = "") -> (EditorController, PageHeaderView) {
        let e = EditorController(text: texte)
        let v = PageHeaderView(editor: e)
        e.textView.addSubview(v)
        e.onPageHeaderChange = { [weak v] in v?.refresh() }
        v.layoutHeader(inset: 20, width: 800)
        return (e, v)
    }

    @Test func metriquesSansIconeNiCouverture() {
        let (_, v) = vue("# Titre")
        #expect(v.textY == PageHeaderView.bandHeight)
        #expect(v.icon == nil)
        #expect(!v.hasCover)
        #expect(v.coverView.isHidden)
        #expect(v.iconButton.isHidden)
        #expect(!v.addIconButton.isHidden)
        #expect(!v.addCoverButton.isHidden)
        #expect(v.changeCoverButton.isHidden)
        #expect(v.removeCoverButton.isHidden)
        #expect(v.visibleButtonTitles == ["Add icon", "Add cover"])
    }

    @Test func metriquesAvecIconeSeulement() {
        let (_, v) = vue("---\nicon: 😀\n---\n# Titre")
        #expect(v.textY == PageHeaderView.iconTop + PageHeaderView.iconBox + PageHeaderView.rowGap)
        #expect(v.icon == "😀")
        #expect(!v.hasCover)
        #expect(v.coverView.isHidden)
        #expect(!v.iconButton.isHidden)
        #expect(v.addIconButton.isHidden)
        #expect(!v.addCoverButton.isHidden)
        #expect(v.iconButton.frame.origin.y == PageHeaderView.iconTop)
        #expect(v.visibleButtonTitles == ["Add cover"])
    }

    @Test func metriquesAvecCouvertureSeulement() {
        let (_, v) = vue("---\ncover: photo.png\n---\n# Titre")
        #expect(v.textY == PageHeaderView.coverHeight + 36)
        #expect(v.icon == nil)
        #expect(v.hasCover)
        #expect(!v.coverView.isHidden)
        #expect(v.iconButton.isHidden)
        #expect(!v.addIconButton.isHidden)
        #expect(v.addCoverButton.isHidden)
        #expect(!v.changeCoverButton.isHidden)
        #expect(!v.removeCoverButton.isHidden)
        #expect(v.visibleButtonTitles == ["Add icon", "Change cover", "Remove cover"])
    }

    @Test func metriquesAvecIconeEtCouverture() {
        let (_, v) = vue("---\nicon: 🚀\ncover: photo.png\n---\n# Titre")
        let attendu = PageHeaderView.coverHeight - PageHeaderView.iconBox / 2 + PageHeaderView.iconBox + PageHeaderView.rowGap
        #expect(v.textY == attendu)
        #expect(v.icon == "🚀")
        #expect(v.hasCover)
        #expect(!v.coverView.isHidden)
        #expect(!v.iconButton.isHidden)
        #expect(v.addIconButton.isHidden)
        #expect(v.addCoverButton.isHidden)
        #expect(v.iconButton.frame.origin.y == PageHeaderView.coverHeight - PageHeaderView.iconBox / 2)
        #expect(v.visibleButtonTitles == ["Change cover", "Remove cover"])
    }

    @Test func changementDynamiqueDEnTeteEtMetriques() {
        let (e, v) = vue("# Titre")
        var sonne = 0
        v.onMetricsChange = { sonne += 1 }
        #expect(v.textY == PageHeaderView.bandHeight)

        e.setPageIcon("🌟")
        #expect(sonne == 1)
        #expect(v.icon == "🌟")
        #expect(v.textY == PageHeaderView.iconTop + PageHeaderView.iconBox + PageHeaderView.rowGap)

        e.removePageIcon()
        #expect(sonne == 2)
        #expect(v.icon == nil)
        #expect(v.textY == PageHeaderView.bandHeight)
    }

    @Test func modeBrutMasqueLEnTeteEtRestaure() {
        let (e, v) = vue("---\nicon: 🚀\ncover: photo.png\n---\n# Titre")
        #expect(!v.isHidden)
        #expect(v.icon == "🚀")
        #expect(v.hasCover)

        e.isRaw = true
        #expect(v.isHidden)
        #expect(v.icon == nil)
        #expect(!v.hasCover)
        #expect(v.textY == PageHeaderView.bandHeight)

        e.isRaw = false
        #expect(!v.isHidden)
        #expect(v.icon == "🚀")
        #expect(v.hasCover)
        #expect(v.textY == PageHeaderView.coverHeight - PageHeaderView.iconBox / 2 + PageHeaderView.iconBox + PageHeaderView.rowGap)
    }

    @Test func survolEtHitTest() {
        let (_, v) = vue("# Titre")
        // Initialement boutons invisibles (alpha = 0)
        #expect(v.addIconButton.alphaValue == 0)
        let boutonPoint = v.convert(NSPoint(x: v.addIconButton.frame.midX, y: v.addIconButton.frame.midY), to: v.superview)
        #expect(v.hitTest(boutonPoint) == nil, "bouton avec alpha 0 ignoré au clic")

        // Survol
        v.mouseEntered(with: NSEvent())
        #expect(v.hitTest(boutonPoint) === v.addIconButton)

        // Fin de survol
        v.mouseExited(with: NSEvent())
        #expect(v.hitTest(boutonPoint) == nil)

        // Clic dans la zone de couverture ou du titre ne bloque pas
        let (_, v2) = vue("---\ncover: photo.png\n---\n# Titre")
        let coverPoint = v2.convert(NSPoint(x: 100, y: 50), to: v2.superview)
        #expect(v2.hitTest(coverPoint) == nil, "le clic traverse la couverture")
    }

    @Test func menuDeLIcone() {
        let (_, v) = vue("---\nicon: 😀\n---\n# Titre")
        let menu = v.iconMenu()
        #expect(menu.items.count == 2)
        #expect(menu.items[0].title == "Change icon")
        #expect(menu.items[1].title == "Remove icon")
    }

    @Test func detectionPremierEmoji() {
        #expect(PageHeaderView.firstEmoji(in: "😀") == "😀")
        #expect(PageHeaderView.firstEmoji(in: "un emoji 🚀 ici") == "🚀")
        #expect(PageHeaderView.firstEmoji(in: "pas d'emoji") == nil)
        #expect(PageHeaderView.firstEmoji(in: "") == nil)
        #expect(PageHeaderView.firstEmoji(in: "❤️ coeur") == "❤️")
    }

    @Test func modeSombre() {
        let (_, v) = vue("---\nicon: 🚀\ncover: photo.png\n---\n# Titre")
        let sombre = NSAppearance(named: .darkAqua)!
        v.appearance = sombre
        v.addIconButton.appearance = sombre
        v.addIconButton.updateLayer()
        v.coverView.appearance = sombre
        v.coverView.updateLayer()
        #expect(v.addIconButton.layer?.backgroundColor != nil)
        #expect(v.coverView.layer?.backgroundColor != nil)
    }
}
