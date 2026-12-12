import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Tests de l'intégration de l'en-tête (PageHeaderView) dans PageViewController (décision Q47).
@MainActor @Suite struct EnTetePageSpaceTests {
    /// Le titre du fichier n'est plus dans la page (Q67 à Q69) : le texte commence sous la bande de 32 pt.
    @Test func margeVerticaleSansEnTete() {
        let e = EditorController(text: "# Titre simple\n\nDu texte.")
        let pvc = PageViewController(editor: e)
        _ = pvc.view
        pvc.show(page: true)

        #expect(pvc.headerView.textY == PageHeaderView.bandHeight)
        #expect(e.textView.verticalInset == PageHeaderView.bandHeight)
    }

    @Test func ecartEnTeteVersTexteIdentiqueAvecEtSansEnTete() {
        let textSans = "# Page avec couverture et icône\n\nBienvenue sur une page SuperDown avec couverture et icône, comme sur Notion."
        let textAvec = "---\ntitle: Page avec couverture et icône\nicon: 🏔️\ncover: visuel-entete/couverture.png\n---\n\n# Page avec couverture et icône\n\nBienvenue sur une page SuperDown avec couverture et icône, comme sur Notion."

        let eSans = EditorController(text: textSans)
        let pvcSans = PageViewController(editor: eSans)
        _ = pvcSans.view
        pvcSans.show(page: true)
        let tvSans = eSans.textView
        tvSans.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        pvcSans.layoutHeader()
        let lmSans = tvSans.textLayoutManager!
        lmSans.ensureLayout(for: lmSans.documentRange)

        let eAvec = EditorController(text: textAvec)
        let pvcAvec = PageViewController(editor: eAvec)
        _ = pvcAvec.view
        pvcAvec.show(page: true)
        let tvAvec = eAvec.textView
        tvAvec.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        pvcAvec.layoutHeader()
        let lmAvec = tvAvec.textLayoutManager!
        lmAvec.ensureLayout(for: lmAvec.documentRange)

        // Distance entre le bas de l'en-tête et la première ligne de texte
        let yTitreBasSans = pvcSans.headerView.textY
        var yTexteSans: CGFloat = 0
        lmSans.enumerateTextLayoutFragments(from: lmSans.documentRange.location) { f in
            let typoY = f.textLineFragments.first?.typographicBounds.origin.y ?? 0
            yTexteSans = tvSans.textContainerInset.height + f.layoutFragmentFrame.origin.y + typoY
            return false
        }
        let ecartSans = yTexteSans - yTitreBasSans

        let yTitreBasAvec = pvcAvec.headerView.textY
        var yTexteAvec: CGFloat = 0
        let debutLigneVisible = (textAvec as NSString).range(of: "# Page").location
        let locVisible = lmAvec.location(lmAvec.documentRange.location, offsetBy: debutLigneVisible)!
        if let f = lmAvec.textLayoutFragment(for: locVisible) {
            let typoY = f.textLineFragments.first?.typographicBounds.origin.y ?? 0
            yTexteAvec = tvAvec.textContainerInset.height + f.layoutFragmentFrame.origin.y + typoY
        }
        let ecartAvec = yTexteAvec - yTitreBasAvec

        // L'écart en-tête -> texte doit être identique (à moins de 1 pt près pour les micro-lignes cachées de 0.01 pt)
        #expect(abs(ecartAvec - ecartSans) < 1.0)
    }

    @Test func margeVerticaleAvecIconeEtCouverture() {
        let s = "---\nicon: 🌟\ncover: couverture.png\n---\n# Titre\n\nDu texte."
        let e = EditorController(text: s)
        let pvc = PageViewController(editor: e)
        _ = pvc.view
        pvc.show(page: true)

        let attenduY = PageHeaderView.coverHeight - PageHeaderView.iconBox / 2 + PageHeaderView.iconBox + PageHeaderView.rowGap
        #expect(pvc.headerView.textY == attenduY)
        #expect(e.textView.verticalInset == attenduY)
    }

    @Test func miseAJourDynamiqueDeLEnTeteDansPageViewController() {
        let e = EditorController(text: "# Titre\n\nDu texte.")
        let pvc = PageViewController(editor: e)
        _ = pvc.view
        pvc.show(page: true)

        #expect(e.textView.verticalInset == PageHeaderView.bandHeight)

        // Ajout d'icône
        e.setPageIcon("🎨")
        let attenduApresIcone = PageHeaderView.iconTop + PageHeaderView.iconBox + PageHeaderView.rowGap
        #expect(pvc.headerView.textY == attenduApresIcone)
        #expect(e.textView.verticalInset == attenduApresIcone)

        // Mode brut
        e.isRaw = true
        #expect(e.textView.verticalInset == PageHeaderView.bandHeight)

        // Sortie mode brut
        e.isRaw = false
        #expect(e.textView.verticalInset == attenduApresIcone)
    }

    @Test func positionTexteFantomeDansSpace() {
        let e = EditorController(text: "")
        let pvc = PageViewController(editor: e)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                         styleMask: [.titled], backing: .buffered, defer: false)
        w.contentView = pvc.view
        pvc.show(page: true)
        w.makeFirstResponder(e.textView)
        e.updatePlaceholder()

        func caretY() -> CGFloat {
            let screenRect = e.textView.firstRect(forCharacterRange: e.textView.selectedRange(), actualRange: nil)
            let winRect = w.convertFromScreen(screenRect)
            return e.textView.convert(winRect, from: nil).midY
        }

        // 1. Nouvelle page vide dans un Space
        #expect(!e.placeholderLabel.isHidden)
        var diff = abs(e.placeholderLabel.frame.midY - caretY())
        #expect(diff <= 1.5, "texte fantôme aligné avec le curseur sur page vide du Space (diff: \(diff))")

        // 2. Ajout d'une icône : verticalInset change, le texte fantôme doit suivre le curseur
        e.setPageIcon("🎨")
        pvc.layoutHeader()
        e.updatePlaceholder()
        #expect(!e.placeholderLabel.isHidden)
        diff = abs(e.placeholderLabel.frame.midY - caretY())
        #expect(diff <= 1.5, "texte fantôme aligné avec le curseur après ajout d'icône (diff: \(diff))")

        // 3. Retrait de l'icône : verticalInset revient, le texte fantôme doit suivre
        e.removePageIcon()
        pvc.layoutHeader()
        e.updatePlaceholder()
        #expect(!e.placeholderLabel.isHidden)
        diff = abs(e.placeholderLabel.frame.midY - caretY())
        #expect(diff <= 1.5, "texte fantôme aligné avec le curseur après retrait d'icône (diff: \(diff))")

        // 4. Page avec couverture et icône dès l'ouverture
        let textCouverture = "---\nicon: 🏔️\ncover: couverture.png\n---\n"
        let eCouv = EditorController(text: textCouverture)
        let pvcCouv = PageViewController(editor: eCouv)
        let wCouv = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                             styleMask: [.titled], backing: .buffered, defer: false)
        wCouv.contentView = pvcCouv.view
        pvcCouv.show(page: true)
        let endLoc = (textCouverture as NSString).length
        eCouv.textView.setSelectedRange(NSRange(location: endLoc, length: 0))
        wCouv.makeFirstResponder(eCouv.textView)
        eCouv.updatePlaceholder()
        #expect(!eCouv.placeholderLabel.isHidden)
        let screenRectCouv = eCouv.textView.firstRect(forCharacterRange: NSRange(location: endLoc, length: 0), actualRange: nil)
        let winRectCouv = wCouv.convertFromScreen(screenRectCouv)
        let caretYCouv = eCouv.textView.convert(winRectCouv, from: nil).midY
        let diffCouv = abs(eCouv.placeholderLabel.frame.midY - caretYCouv)
        #expect(diffCouv <= 1.5, "texte fantôme aligné avec le curseur sur page avec couverture et icône (diff: \(diffCouv))")
        _ = (w, wCouv)
    }
}
