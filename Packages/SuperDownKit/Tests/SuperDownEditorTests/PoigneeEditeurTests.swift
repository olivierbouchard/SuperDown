import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

// MARK: - Aides pour les tests de l'éditeur

@MainActor extension EditorController {
    /// Met l'éditeur dans une fenêtre hors écran (jamais affichée), gardée par le test, et le met en page.
    func dansUneFenetre(hauteur: CGFloat = 800) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: hauteur), styleMask: [.titled],
                         backing: .buffered, defer: false)
        w.contentView = scrollView
        scrollView.frame = NSRect(x: 0, y: 0, width: 900, height: hauteur)
        if let lm = textView.textLayoutManager { lm.ensureLayout(for: lm.documentRange) }
        textView.sizeToFit()
        if let lm = textView.textLayoutManager { lm.ensureLayout(for: lm.documentRange) }
        // Hors écran, `sizeToFit` ne suit pas la mise en page de TextKit 2 : la hauteur vient de celle-ci.
        if let lm = textView.textLayoutManager {
            let height = lm.usageBoundsForTextContainer.maxY + 2 * textView.textContainerInset.height
            textView.setFrameSize(NSSize(width: textView.frame.width, height: max(textView.frame.height, height)))
        }
        return w
    }
}

/// Un évènement de souris à ce point (coordonnées de la zone de texte, qui doit être dans une fenêtre).
@MainActor func souris(_ type: NSEvent.EventType, _ point: CGPoint, dans e: EditorController, option: Bool = false) -> NSEvent {
    let p = e.textView.convert(point, to: nil)
    return NSEvent.mouseEvent(with: type, location: p, modifierFlags: option ? .option : [], timestamp: 0,
                              windowNumber: e.textView.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                              clickCount: 1, pressure: 1)!
}

/// Choisit un article de menu comme un clic.
@MainActor func choisir(_ item: NSMenuItem) {
    _ = (item.target as? NSObject)?.perform(item.action, with: item)
}

func milieu(_ r: NSRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }

// MARK: - Suites de tests de l'éditeur

@MainActor @Suite struct PoigneeEditeurTests {

    // MARK: E1. Survol

    /// Le curseur de la souris : main ouverte sur la poignée, doigt sur le « + », rien ailleurs (le texte garde son I),
    /// rien quand elles sont cachées ni pendant un glisser. Testé sans évènement : `cursor(at:)` ne lit que la position.
    @Test func curseurSurPoigneeEtBoutonPlus() throws {
        let e = editeur("Premier\n\nSecond")
        e.miseEnPage()
        let r2 = try #require(e.lineRect(2))

        // Cachées : aucun curseur particulier, même à l'endroit où elles seront.
        e.updateBlockHover(at: milieu(r2))
        let poignee = milieu(e.blockHandle.frame)
        let plus = milieu(e.blockAddButton.frame)
        e.hideBlockHandles()
        #expect(e.textView.cursor(at: poignee) == nil)
        #expect(e.textView.cursor(at: plus) == nil)

        e.updateBlockHover(at: milieu(r2))
        #expect(e.textView.cursor(at: poignee) === NSCursor.openHand)
        #expect(e.textView.cursor(at: plus) === NSCursor.pointingHand)
        // Sur le texte et dans la marge sans bouton : le curseur habituel du texte.
        #expect(e.textView.cursor(at: milieu(r2)) == nil)
        #expect(e.textView.cursor(at: CGPoint(x: e.blockAddButton.frame.minX - 40, y: plus.y)) == nil)

        // Pendant un glisser, la poignée est transparente et le curseur est celui du glisser : pas de main ouverte.
        e.beginBlockDrag()
        #expect(e.textView.cursor(at: poignee) == nil)
        e.cancelBlockDrag()
    }

    /// Ce que la souris pose : la main sur la poignée, le doigt sur le « + », le I une fois quittés (aucune zone de
    /// curseur n'est franchie vers le texte, il faut le rendre), puis plus rien.
    @Test func curseurPoseEtRenduAuTexte() throws {
        let e = editeur("Premier\n\nSecond")
        e.miseEnPage()
        let r2 = try #require(e.lineRect(2))
        e.updateBlockHover(at: milieu(r2))
        let v = e.textView
        #expect(v.updateCursor(at: milieu(r2)) == nil)
        #expect(v.updateCursor(at: milieu(e.blockHandle.frame)) === NSCursor.openHand)
        #expect(v.updateCursor(at: milieu(r2)) === NSCursor.iBeam)
        #expect(v.updateCursor(at: milieu(r2)) == nil)
        #expect(v.updateCursor(at: milieu(e.blockAddButton.frame)) === NSCursor.pointingHand)
        #expect(v.updateCursor(at: milieu(e.blockHandle.frame)) === NSCursor.openHand)
    }

    /// Apparition et alignement de la poignée et du « + » au survol, marge gauche et sortie.
    @Test func survolDuBloc() throws {
        let e = editeur("Premier\n\nSecond")
        e.miseEnPage()
        let r2 = try #require(e.lineRect(2))
        e.updateBlockHover(at: milieu(r2))

        #expect(!e.blockHandle.isHidden)
        #expect(!e.blockAddButton.isHidden)
        #expect(e.hoveredBlock == HandleBlock(lines: 2...2, firstVisibleLine: 2))
        #expect(e.blockHandle.frame.maxX <= r2.minX)
        #expect(abs(e.blockHandle.frame.midY - r2.midY) <= 2)
        #expect(e.blockAddButton.frame.maxX <= e.blockHandle.frame.minX + 0.5)
        #expect(abs(e.blockAddButton.frame.midY - r2.midY) <= 2)

        // Même ligne, pointeur dans la marge gauche
        e.updateBlockHover(at: CGPoint(x: 5, y: r2.midY))
        #expect(e.hoveredBlock?.firstVisibleLine == 2)

        // Pointeur sur la ligne 0
        let r0 = try #require(e.lineRect(0))
        e.updateBlockHover(at: milieu(r0))
        #expect(e.hoveredBlock?.firstVisibleLine == 0)
        #expect(abs(e.blockHandle.frame.midY - r0.midY) <= 2)

        // Pointeur bien sous le texte
        e.updateBlockHover(at: CGPoint(x: r2.midX, y: r2.maxY + 300))
        #expect(e.blockHandle.isHidden)
        #expect(e.blockAddButton.isHidden)
        #expect(e.hoveredBlock == nil)

        // Ligne 1 cachée
        #expect(e.lineRect(1) == nil)

        // Le survol ne touche pas au texte
        #expect(e.text == "Premier\n\nSecond")
    }

    /// Survol d'un sous-élément de liste et d'un bloc de code.
    @Test func survolSousElementEtCode() throws {
        // Sous-élément
        let eList = editeur("- a\n  - x")
        eList.miseEnPage()
        let rList0 = try #require(eList.lineRect(0))
        eList.updateBlockHover(at: milieu(rList0))
        let minX0 = eList.blockHandle.frame.minX
        let rList1 = try #require(eList.lineRect(1))
        eList.updateBlockHover(at: milieu(rList1))
        #expect(eList.hoveredBlock == HandleBlock(lines: 1...1, firstVisibleLine: 1))
        #expect(eList.blockHandle.frame.minX >= minX0 + 10)
        #expect(eList.blockHandle.frame.maxX <= rList1.minX - 18)

        // Code
        let eCode = editeur("Avant\n\n```\nl1\nl2\n```")
        eCode.miseEnPage()
        let rCode4 = try #require(eCode.lineRect(4))
        let rCode3 = try #require(eCode.lineRect(3))
        eCode.updateBlockHover(at: milieu(rCode4))
        #expect(eCode.hoveredBlock == HandleBlock(lines: 2...5, firstVisibleLine: 3))
        #expect(abs(eCode.blockHandle.frame.midY - rCode3.midY) <= 2)
    }

    /// Poignée et « + » masqués en mode brut et quand la souris quitte la zone de texte.
    @Test func survolModeBrutEtSortieDeSouris() throws {
        // Mode brut
        let e = editeur("Premier\n\nSecond")
        e.miseEnPage()
        let r2 = try #require(e.lineRect(2))
        let r0 = try #require(e.lineRect(0))
        e.isRaw = true
        e.updateBlockHover(at: milieu(r0))
        #expect(e.blockHandle.isHidden && e.hoveredBlock == nil, "ligne 0, à la même place en mode brut")
        e.updateBlockHover(at: milieu(r2))
        #expect(e.blockHandle.isHidden)
        #expect(e.blockAddButton.isHidden)
        #expect(e.hoveredBlock == nil)

        // Sortie de la souris
        let eNorm = editeur("Premier\n\nSecond")
        eNorm.miseEnPage()
        let rNorm2 = try #require(eNorm.lineRect(2))
        eNorm.updateBlockHover(at: milieu(rNorm2))
        #expect(!eNorm.blockHandle.isHidden)
        let exitEvent = try #require(NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [],
                                                           timestamp: 0, windowNumber: 0, context: nil,
                                                           eventNumber: 0, trackingNumber: 0, userData: nil))
        eNorm.textView.mouseExited(with: exitEvent)
        #expect(eNorm.blockHandle.isHidden)
        #expect(eNorm.blockAddButton.isHidden)
    }

    // MARK: E2. Cachés pendant la frappe

    /// Poignée et « + » cachés dès qu'on tape du texte, réapparaissent au survol.
    @Test func cachesPendantLaFrappe() throws {
        let e = editeur("Premier\n\nSecond", caret: 15)
        e.miseEnPage()
        let r2 = try #require(e.lineRect(2))
        e.updateBlockHover(at: milieu(r2))
        #expect(!e.blockHandle.isHidden)
        #expect(!e.blockAddButton.isHidden)

        e.taper("x")
        #expect(e.blockHandle.isHidden)
        #expect(e.blockAddButton.isHidden)
        #expect(e.text == "Premier\n\nSecondx")

        e.updateBlockHover(at: milieu(r2))
        #expect(!e.blockHandle.isHidden)
        #expect(!e.blockAddButton.isHidden)
    }

    // MARK: E3. Le « + »

    /// Clic sur « + » insère un « / » et ouvre le menu slash ; frappe et validation.
    @Test func clicBoutonPlusEtMenuSlash() throws {
        let e = editeur("A\n\nB", caret: 0)
        let w = e.dansUneFenetre()
        let r0 = try #require(e.lineRect(0))
        e.updateBlockHover(at: milieu(r0))
        let c = milieu(e.blockAddButton.frame)
        e.blockAddButton.mouseDown(with: souris(.leftMouseDown, c, dans: e))
        e.blockAddButton.mouseUp(with: souris(.leftMouseUp, c, dans: e))

        #expect(e.text == "A\n\n/\n\nB")
        #expect(e.slash != nil)
        #expect(e.textView.selectedRange() == NSRange(location: 4, length: 0))

        e.taper("h2\n")
        #expect(e.text == "A\n\n## \n\nB")
        #expect(e.slash == nil)
        _ = w
    }

    /// ⌥-clic sur « + » insère le nouveau bloc au-dessus.
    @Test func optionClicBoutonPlus() throws {
        let e = editeur("A\n\nB", caret: 0)
        let w = e.dansUneFenetre()
        let r0 = try #require(e.lineRect(0))
        e.updateBlockHover(at: milieu(r0))
        let c = milieu(e.blockAddButton.frame)
        e.blockAddButton.mouseDown(with: souris(.leftMouseDown, c, dans: e, option: true))
        e.blockAddButton.mouseUp(with: souris(.leftMouseUp, c, dans: e, option: true))

        #expect(e.text == "/\n\nA\n\nB")
        #expect(e.textView.selectedRange().location == 1)
        #expect(e.slash != nil)
        _ = w
    }

    /// Échap après le « + » annule l'insertion ; après une frappe, conserve le texte.
    @Test func echapApresBoutonPlus() throws {
        // Échap direct
        let e1 = editeur("A\n\nB", caret: 0)
        let w1 = e1.dansUneFenetre()
        let r0_1 = try #require(e1.lineRect(0))
        e1.updateBlockHover(at: milieu(r0_1))
        let c1 = milieu(e1.blockAddButton.frame)
        e1.blockAddButton.mouseDown(with: souris(.leftMouseDown, c1, dans: e1))
        e1.blockAddButton.mouseUp(with: souris(.leftMouseUp, c1, dans: e1))
        e1.textView.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(e1.text == "A\n\nB")
        #expect(e1.slash == nil)
        #expect(e1.textView.selectedRange().location == 0)
        _ = w1

        // Clic, taper "h", Échap
        let e2 = editeur("A\n\nB", caret: 0)
        let w2 = e2.dansUneFenetre()
        let r0_2 = try #require(e2.lineRect(0))
        e2.updateBlockHover(at: milieu(r0_2))
        let c2 = milieu(e2.blockAddButton.frame)
        e2.blockAddButton.mouseDown(with: souris(.leftMouseDown, c2, dans: e2))
        e2.blockAddButton.mouseUp(with: souris(.leftMouseUp, c2, dans: e2))
        e2.taper("h")
        e2.textView.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(e2.text == "A\n\n/h\n\nB")
        #expect(e2.slash == nil)
        _ = w2
    }

    /// Fermeture du menu « / » ouvert par « + » d'un clic ailleurs ou perte de focus :
    /// - clic ailleurs sans rien taper : enlève la ligne ajoutée, curseur là où on a cliqué.
    /// - perte de focus sans rien taper : enlève la ligne ajoutée, curseur à l'ancienne place.
    /// - « / » tapé à la main puis clic : le « / » reste.
    /// - « + », une lettre tapée, puis clic : la ligne reste.
    @Test func clicAilleursApresBoutonPlus() throws {
        // 1. « + », puis clic dans le texte à une position avant la ligne ajoutée (sur "A")
        let e1 = editeur("A\n\nB", caret: 0)
        let w1 = e1.dansUneFenetre()
        let r0_1 = try #require(e1.lineRect(0))
        e1.updateBlockHover(at: milieu(r0_1))
        let c1 = milieu(e1.blockAddButton.frame)
        e1.blockAddButton.mouseDown(with: souris(.leftMouseDown, c1, dans: e1))
        e1.blockAddButton.mouseUp(with: souris(.leftMouseUp, c1, dans: e1))
        #expect(e1.text == "A\n\n/\n\nB")
        #expect(e1.slash != nil)
        // Clic sur "A" (position 0)
        e1.textView.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(e1.text == "A\n\nB")
        #expect(e1.slash == nil)
        #expect(e1.textView.selectedRange().location == 0)
        _ = w1

        // 2. « + », puis clic dans le texte après la ligne ajoutée (sur "B")
        let e2 = editeur("A\n\nB", caret: 0)
        let w2 = e2.dansUneFenetre()
        let r0_2 = try #require(e2.lineRect(0))
        e2.updateBlockHover(at: milieu(r0_2))
        let c2 = milieu(e2.blockAddButton.frame)
        e2.blockAddButton.mouseDown(with: souris(.leftMouseDown, c2, dans: e2))
        e2.blockAddButton.mouseUp(with: souris(.leftMouseUp, c2, dans: e2))
        #expect(e2.text == "A\n\n/\n\nB")
        #expect(e2.slash != nil)
        // Dans "A\n\n/\n\nB", "B" est à la position 6
        e2.textView.setSelectedRange(NSRange(location: 6, length: 0))
        #expect(e2.text == "A\n\nB")
        #expect(e2.slash == nil)
        // Dans "A\n\nB", "B" est à la position 3 : le curseur va là où on a cliqué
        #expect(e2.textView.selectedRange().location == 3)
        _ = w2

        // 3. « + », puis perte de focus (ex. clic barre latérale ou autre fenêtre)
        let e3 = editeur("A\n\nB", caret: 0)
        let w3 = e3.dansUneFenetre()
        // La fenêtre n'est jamais affichée : le texte a le focus comme dans l'app (sinon rien ne le lui donne).
        w3.makeFirstResponder(e3.textView)
        let r0_3 = try #require(e3.lineRect(0))
        e3.updateBlockHover(at: milieu(r0_3))
        let c3 = milieu(e3.blockAddButton.frame)
        e3.blockAddButton.mouseDown(with: souris(.leftMouseDown, c3, dans: e3))
        e3.blockAddButton.mouseUp(with: souris(.leftMouseUp, c3, dans: e3))
        #expect(e3.text == "A\n\n/\n\nB")
        #expect(e3.slash != nil)
        w3.makeFirstResponder(nil)
        #expect(e3.text == "A\n\nB")
        #expect(e3.slash == nil)
        #expect(e3.textView.selectedRange().location == 0)
        _ = w3

        // 4. « / » tapé à la main puis clic : le « / » reste
        let e4 = editeur("A\n\nB", caret: 1)
        let w4 = e4.dansUneFenetre()
        e4.textView.setSelectedRange(NSRange(location: 4, length: 0))
        e4.taper("/")
        #expect(e4.text == "A\n\nB/")
        #expect(e4.slash != nil)
        e4.textView.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(e4.text == "A\n\nB/")
        #expect(e4.slash == nil)
        _ = w4

        // 5. « + », une lettre tapée, puis clic : la ligne reste
        let e5 = editeur("A\n\nB", caret: 0)
        let w5 = e5.dansUneFenetre()
        let r0_5 = try #require(e5.lineRect(0))
        e5.updateBlockHover(at: milieu(r0_5))
        let c5 = milieu(e5.blockAddButton.frame)
        e5.blockAddButton.mouseDown(with: souris(.leftMouseDown, c5, dans: e5))
        e5.blockAddButton.mouseUp(with: souris(.leftMouseUp, c5, dans: e5))
        e5.taper("h")
        #expect(e5.text == "A\n\n/h\n\nB")
        #expect(e5.slash != nil)
        e5.textView.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(e5.text == "A\n\n/h\n\nB")
        #expect(e5.slash == nil)
        _ = w5
    }

    /// Annulation unique par UndoManager et support de l'accessibilité.
    @Test func boutonPlusAnnulationEtAccessibilite() throws {
        let e = editeur("A\n\nB", caret: 0)
        let w = e.dansUneFenetre()
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        let r0 = try #require(e.lineRect(0))
        e.updateBlockHover(at: milieu(r0))
        let c = milieu(e.blockAddButton.frame)
        e.blockAddButton.mouseDown(with: souris(.leftMouseDown, c, dans: e))
        e.blockAddButton.mouseUp(with: souris(.leftMouseUp, c, dans: e))
        undo.undo()
        #expect(e.text == "A\n\nB")

        // Accessibilité
        let eAcc = editeur("A\n\nB", caret: 0)
        let wAcc = eAcc.dansUneFenetre()
        let r0Acc = try #require(eAcc.lineRect(0))
        eAcc.updateBlockHover(at: milieu(r0Acc))
        #expect(eAcc.blockAddButton.accessibilityPerformPress() == true)
        #expect(eAcc.text == "A\n\n/\n\nB")
        _ = (w, wAcc)
    }

    // MARK: E4. Le menu de la poignée

    /// Structure et options du menu contextuel de la poignée.
    @Test func menuDeLaPoigneeStructure() throws {
        let e = editeur("A\n\nB", caret: 0)
        e.miseEnPage()
        let r2 = try #require(e.lineRect(2))
        e.updateBlockHover(at: milieu(r2))
        let m = try #require(e.blockMenu())
        #expect(m.items.filter { !$0.isSeparatorItem }.map(\.title) == ["Turn into", "Duplicate", "Delete"])
        let sousMenu = try #require(m.items.first { $0.title == "Turn into" }?.submenu)
        #expect(sousMenu.items.map(\.title) == [
            "Text", "Heading 1", "Heading 2", "Heading 3", "Bulleted list",
            "Numbered list", "To-do list", "Toggle List", "Quote", "Code"
        ])
    }

    /// Action « Turn into › Heading 1 » et annulation.
    @Test func menuDeLaPoigneeTurnInto() throws {
        let e = editeur("A\n\nB", caret: 0)
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        e.miseEnPage()
        let r2 = try #require(e.lineRect(2))
        e.updateBlockHover(at: milieu(r2))
        let m = try #require(e.blockMenu())
        let sousMenu = try #require(m.items.first { $0.title == "Turn into" }?.submenu)
        choisir(sousMenu.items[1])
        #expect(e.text == "A\n\n# B")
        undo.undo()
        #expect(e.text == "A\n\nB")
    }

    /// Actions « Duplicate » et « Delete » du menu de la poignée.
    @Test func menuDeLaPoigneeDuplicateEtDelete() throws {
        // Duplicate ligne 2
        let e1 = editeur("A\n\nB", caret: 0)
        e1.miseEnPage()
        let r2_1 = try #require(e1.lineRect(2))
        e1.updateBlockHover(at: milieu(r2_1))
        let m1 = try #require(e1.blockMenu())
        let dup1 = try #require(m1.items.first { $0.title == "Duplicate" })
        choisir(dup1)
        #expect(e1.text == "A\n\nB\n\nB")

        // Delete ligne 2
        let e2 = editeur("A\n\nB", caret: 0)
        e2.miseEnPage()
        let r2_2 = try #require(e2.lineRect(2))
        e2.updateBlockHover(at: milieu(r2_2))
        let m2 = try #require(e2.blockMenu())
        let del2 = try #require(m2.items.first { $0.title == "Delete" })
        choisir(del2)
        #expect(e2.text == "A")

        // Survol ligne 0 puis Duplicate
        let e3 = editeur("A\n\nB", caret: 0)
        e3.miseEnPage()
        let r0_3 = try #require(e3.lineRect(0))
        e3.updateBlockHover(at: milieu(r0_3))
        let m3 = try #require(e3.blockMenu())
        let dup0 = try #require(m3.items.first { $0.title == "Duplicate" })
        choisir(dup0)
        #expect(e3.text == "A\n\nA\n\nB")
    }

    /// Menu sur tableau, image et code : « Turn into » désactivé.
    @Test func menuDeLaPoigneeDesactivationTurnInto() throws {
        let eTab = editeur("| a |\n|---|\n| b |")
        eTab.miseEnPage()
        let r0Tab = try #require(eTab.lineRect(0))
        eTab.updateBlockHover(at: milieu(r0Tab))
        let mTab = try #require(eTab.blockMenu())
        let turnTab = try #require(mTab.items.first { $0.title == "Turn into" })
        let dupTab = try #require(mTab.items.first { $0.title == "Duplicate" })
        let delTab = try #require(mTab.items.first { $0.title == "Delete" })
        #expect(turnTab.isEnabled == false)
        #expect(dupTab.isEnabled == true)
        #expect(delTab.isEnabled == true)
        choisir(delTab)
        #expect(eTab.text == "")

        let eImg = editeur("Texte\n\n![](x.png)")
        eImg.miseEnPage()
        let rImg = try #require(eImg.lineRect(2))
        eImg.updateBlockHover(at: milieu(rImg))
        let mImg = try #require(eImg.blockMenu())
        #expect(mImg.items.first { $0.title == "Turn into" }?.isEnabled == false)

        let eCode = editeur("```\nl1\n```")
        eCode.miseEnPage()
        let rCode = try #require(eCode.lineRect(1))
        eCode.updateBlockHover(at: milieu(rCode))
        let mCode = try #require(eCode.blockMenu())
        #expect(mCode.items.first { $0.title == "Turn into" }?.isEnabled == false)
    }

    /// Clic ou micro-déplacement sur la poignée ouvre son menu sans modifier le texte.
    @Test func clicSurLaPoigneeOuvreLeMenu() throws {
        let e = editeur("A\n\nB")
        let w = e.dansUneFenetre()
        let r2 = try #require(e.lineRect(2))
        e.updateBlockHover(at: milieu(r2))
        var ouvert: NSMenu?
        e.showBlockMenu = { m, _ in ouvert = m }
        let c = milieu(e.blockHandle.frame)

        e.blockHandle.mouseDown(with: souris(.leftMouseDown, c, dans: e))
        e.blockHandle.mouseUp(with: souris(.leftMouseUp, c, dans: e))
        #expect(ouvert != nil)
        #expect(ouvert?.items.filter { !$0.isSeparatorItem }.map(\.title) == ["Turn into", "Duplicate", "Delete"])
        #expect(e.text == "A\n\nB")

        // Un tout petit mouvement reste un clic
        ouvert = nil
        e.blockHandle.mouseDown(with: souris(.leftMouseDown, c, dans: e))
        let cPlus = CGPoint(x: c.x + 1, y: c.y + 1)
        e.blockHandle.mouseDragged(with: souris(.leftMouseDragged, cPlus, dans: e))
        e.blockHandle.mouseUp(with: souris(.leftMouseUp, cPlus, dans: e))
        #expect(ouvert != nil)
        #expect(e.text == "A\n\nB")
        _ = w
    }

    // MARK: E5. Glisser la poignée

    /// Glisser un bloc dans un document simple : masquage des poignées, trait bleu et annulation.
    @Test func glisserDocumentSimple() throws {
        let s = "A\n\nB\n\nC"
        let e = editeur(s)
        let w = e.dansUneFenetre()
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        let r0 = try #require(e.lineRect(0))
        let r4 = try #require(e.lineRect(4))

        e.updateBlockHover(at: milieu(r0))
        e.beginBlockDrag()
        // Cachés pendant le glisser ; la poignée reste en place, transparente, pour recevoir le relâchement du bouton
        // (une vue cachée ne le reçoit plus : vu au banc).
        #expect(e.blockHandle.alphaValue == 0 && !e.blockHandle.isHidden && e.blockAddButton.isHidden)
        e.hideBlockHandles()
        #expect(!e.blockHandle.isHidden, "la souris qui sort de la zone de texte ne cache pas la poignée pendant le glisser")

        let ptBas = CGPoint(x: r4.midX, y: r4.maxY - 1)
        e.updateBlockDrag(at: ptBas)
        #expect(e.currentDropGap?.before == 5)
        #expect(!e.dropIndicator.isHidden)
        #expect(e.dropIndicator.frame.midY >= r4.maxY - 1 && e.dropIndicator.frame.midY <= r4.maxY + 12)

        e.endBlockDrag(at: ptBas)
        #expect(e.text == "B\n\nC\n\nA")
        #expect(e.dropIndicator.isHidden)
        #expect(e.blockDrag == nil)
        #expect(e.blockHandle.isHidden && e.blockHandle.alphaValue == 1)

        undo.undo()
        #expect(e.text == s)
        _ = w
    }

    /// Pendant un glisser, un survol (pointeur qui bouge sans bouton, pavé tactile) ne déplace pas la poignée
    /// qui reçoit le glisser et ne change pas de bloc.
    @Test func survolPendantUnGlisser() throws {
        let e = editeur("A\n\nB\n\nC")
        e.miseEnPage()
        let r0 = try #require(e.lineRect(0))
        let r4 = try #require(e.lineRect(4))
        e.updateBlockHover(at: milieu(r0))
        let cadre = e.blockHandle.frame
        e.beginBlockDrag()
        e.updateBlockHover(at: milieu(r4))
        #expect(e.hoveredBlock?.firstVisibleLine == 0)
        #expect(e.blockHandle.frame == cadre)
        e.updateBlockDrag(at: CGPoint(x: r4.midX, y: r4.maxY - 1))
        e.endBlockDrag(at: CGPoint(x: r4.midX, y: r4.maxY - 1))
        #expect(e.text == "B\n\nC\n\nA")
    }

    /// Glisser vers les frontières de blocs voisins et neutralité du dépôt sur soi-même.
    @Test func glisserFrontieresVoisinesEtSurSoiMeme() throws {
        let s = "A\n\nB\n\nC"
        let e = editeur(s)
        e.miseEnPage()
        let r0 = try #require(e.lineRect(0))
        let r2 = try #require(e.lineRect(2))
        let r4 = try #require(e.lineRect(4))

        // Glisser au haut de B
        e.updateBlockHover(at: milieu(r4))
        e.beginBlockDrag()
        e.updateBlockDrag(at: CGPoint(x: r2.midX, y: r2.minY + 1))
        #expect(e.currentDropGap?.before == 2)
        #expect(e.dropIndicator.frame.midY >= r0.maxY - 1 && e.dropIndicator.frame.midY <= r2.minY + 1)
        e.endBlockDrag(at: CGPoint(x: r2.midX, y: r2.minY + 1))
        #expect(e.text == "A\n\nC\n\nB")

        // Glisser au bas de A
        let e2 = editeur(s)
        e2.miseEnPage()
        e2.updateBlockHover(at: milieu(r4))
        e2.beginBlockDrag()
        e2.updateBlockDrag(at: CGPoint(x: r0.midX, y: r0.maxY - 1))
        #expect(e2.currentDropGap?.before == 2)

        // Déposer à sa propre place ne change rien
        let eSame = editeur(s)
        let undo = UndoManager()
        eSame.undoManagerProvider = { undo }
        eSame.miseEnPage()
        eSame.updateBlockHover(at: milieu(r2))
        eSame.beginBlockDrag()
        eSame.updateBlockDrag(at: CGPoint(x: r2.midX, y: r2.minY + 1))
        eSame.endBlockDrag(at: CGPoint(x: r2.midX, y: r2.minY + 1))
        #expect(eSame.text == s)
        #expect(undo.canUndo == false)
    }

    /// Glisser dans un bloc repliable ouvert selon l'abscisse et le niveau.
    @Test func glisserRepliableOuvert() throws {
        let t = "A\n\n<details open>\n<summary>T</summary>\n\nC\n\n</details>\n\nX"

        // Au bas du titre -> niveau 1
        let e1 = editeur(t)
        e1.miseEnPage()
        let r3 = try #require(e1.lineRect(3))
        let r5 = try #require(e1.lineRect(5))
        let r9 = try #require(e1.lineRect(9))
        let r0 = try #require(e1.lineRect(0))

        e1.updateBlockHover(at: milieu(r0))
        e1.beginBlockDrag()
        e1.updateBlockDrag(at: CGPoint(x: r3.midX, y: r3.maxY - 1))
        #expect(e1.currentDropGap?.before == 5 && e1.currentDropGap?.level == 1)
        #expect(e1.dropIndicator.frame.minX >= r5.minX - 2)
        e1.endBlockDrag(at: CGPoint(x: r3.midX, y: r3.maxY - 1))
        #expect(e1.text == "<details open>\n<summary>T</summary>\n\nA\n\nC\n\n</details>\n\nX")

        // Entre C et X, pointeur à droite dans le corps
        let e2 = editeur(t)
        e2.miseEnPage()
        e2.updateBlockHover(at: milieu(r0))
        e2.beginBlockDrag()
        let ptCorps = CGPoint(x: r5.minX + 10, y: (r5.maxY + r9.minY) / 2)
        e2.updateBlockDrag(at: ptCorps)
        #expect(e2.currentDropGap?.before == 7 && e2.currentDropGap?.level == 1)
        e2.endBlockDrag(at: ptCorps)
        #expect(e2.text == "<details open>\n<summary>T</summary>\n\nC\n\nA\n\n</details>\n\nX")

        // Même hauteur, pointeur dans la marge -> niveau 0
        let e3 = editeur(t)
        e3.miseEnPage()
        e3.updateBlockHover(at: milieu(r0))
        e3.beginBlockDrag()
        let ptMarge = CGPoint(x: 2, y: (r5.maxY + r9.minY) / 2)
        e3.updateBlockDrag(at: ptMarge)
        #expect(e3.currentDropGap?.before == 9 && e3.currentDropGap?.level == 0)
        e3.endBlockDrag(at: ptMarge)
        #expect(e3.text == "<details open>\n<summary>T</summary>\n\nC\n\n</details>\n\nA\n\nX")
    }

    /// Glisser dans un repliable fermé, une sous-liste, via évènements de souris et en mode brut.
    @Test func glisserRepliableFermeSousListeEtSouris() throws {
        // Repliable fermé : on n'entre pas
        let closed = "A\n\n<details>\n<summary>T</summary>\n\nC\n\n</details>\n\nX"
        let eClosed = editeur(closed)
        eClosed.miseEnPage()
        let r0Closed = try #require(eClosed.lineRect(0))
        let r3Closed = try #require(eClosed.lineRect(3))
        eClosed.updateBlockHover(at: milieu(r0Closed))
        eClosed.beginBlockDrag()
        eClosed.updateBlockDrag(at: CGPoint(x: r3Closed.midX, y: r3Closed.maxY - 1))
        eClosed.endBlockDrag(at: CGPoint(x: r3Closed.midX, y: r3Closed.maxY - 1))
        #expect(eClosed.text == "<details>\n<summary>T</summary>\n\nC\n\n</details>\n\nA\n\nX")

        // Sous-liste
        let sub = "- a\n  - x\n  - y\n- b"
        let eSub = editeur(sub)
        eSub.miseEnPage()
        let r2Sub = try #require(eSub.lineRect(2))
        let r1Sub = try #require(eSub.lineRect(1))
        eSub.updateBlockHover(at: milieu(r2Sub))
        eSub.beginBlockDrag()
        eSub.updateBlockDrag(at: CGPoint(x: r1Sub.midX, y: r1Sub.minY + 1))
        eSub.endBlockDrag(at: CGPoint(x: r1Sub.midX, y: r1Sub.minY + 1))
        #expect(eSub.text == "- a\n  - y\n  - x\n- b")

        // Évènements souris sur la poignée
        let s = "A\n\nB\n\nC"
        let eMouse = editeur(s)
        let wMouse = eMouse.dansUneFenetre()
        let r0Mouse = try #require(eMouse.lineRect(0))
        let r4Mouse = try #require(eMouse.lineRect(4))
        eMouse.updateBlockHover(at: milieu(r0Mouse))
        let c = milieu(eMouse.blockHandle.frame)
        let ptDepot = CGPoint(x: r4Mouse.midX, y: r4Mouse.maxY - 1)
        eMouse.blockHandle.mouseDown(with: souris(.leftMouseDown, c, dans: eMouse))
        eMouse.blockHandle.mouseDragged(with: souris(.leftMouseDragged, ptDepot, dans: eMouse))
        eMouse.blockHandle.mouseUp(with: souris(.leftMouseUp, ptDepot, dans: eMouse))
        #expect(eMouse.text == "B\n\nC\n\nA")
        _ = wMouse

        // Mode brut
        let eRaw = editeur("A\n\nB")
        eRaw.isRaw = true
        eRaw.beginBlockDrag()
        #expect(eRaw.blockDrag == nil)
    }

    // MARK: E6. Défilement automatique près des bords

    /// Calcul du delta de défilement aux bords et pas d'avancement.
    @Test func defilementAutomatique() throws {
        let long = (1...80).map { "Ligne \($0)" }.joined(separator: "\n\n")
        let e = editeur(long)
        let w = e.dansUneFenetre(hauteur: 300)
        let r0 = try #require(e.lineRect(0))
        e.updateBlockHover(at: milieu(r0))
        e.beginBlockDrag()
        let v = e.textView.visibleRect

        #expect(e.autoscrollDelta(at: CGPoint(x: v.midX, y: v.maxY - 5)) > 0)
        #expect(e.autoscrollDelta(at: CGPoint(x: v.midX, y: v.midY)) == 0)
        #expect(e.autoscrollDelta(at: CGPoint(x: v.midX, y: v.minY + 5)) < 0)
        #expect(e.autoscrollDelta(at: CGPoint(x: v.midX, y: v.maxY + 40)) >= e.autoscrollDelta(at: CGPoint(x: v.midX, y: v.maxY - 5)))

        // Avancement du défilement vers le bas
        e.updateBlockDrag(at: CGPoint(x: v.midX, y: v.maxY - 5))
        let y0 = e.scrollView.contentView.bounds.origin.y
        e.autoscrollStep()
        #expect(e.scrollView.contentView.bounds.origin.y > y0)
        #expect(e.currentDropGap != nil)

        // En haut du document, pointeur près du haut (défilement ne devient jamais négatif)
        let eTop = editeur(long)
        let wTop = eTop.dansUneFenetre(hauteur: 300)
        let r0Top = try #require(eTop.lineRect(0))
        eTop.updateBlockHover(at: milieu(r0Top))
        eTop.beginBlockDrag()
        let vTop = eTop.textView.visibleRect
        eTop.updateBlockDrag(at: CGPoint(x: vTop.midX, y: vTop.minY + 5))
        eTop.autoscrollStep()
        #expect(eTop.scrollView.contentView.bounds.origin.y == 0)

        _ = (w, wTop)
    }

    // MARK: E7. Mise en forme après un dépôt (issue #6)

    /// La mise en forme de chaque ligne (police, paragraphe, barré), pour la comparer à celle d'un éditeur neuf.
    func formeParLigne(_ e: EditorController) -> [String] {
        let s = e.textView.textStorage!
        let lines = e.analysis.lines
        return (0..<lines.count).map { l in
            let r = NSRange(location: lines.starts[l], length: lines.nextStarts[l] - lines.starts[l])
            var runs: [String] = []
            s.enumerateAttributes(in: r, options: []) { attrs, rr, _ in
                let f = (attrs[.font] as? NSFont).map { "\($0.fontName) \($0.pointSize)" } ?? "-"
                let ps = (attrs[.paragraphStyle] as? NSParagraphStyle).map {
                    "\($0.firstLineHeadIndent)/\($0.headIndent)/\($0.paragraphSpacingBefore)/\($0.minimumLineHeight)/\($0.maximumLineHeight)/\($0.lineHeightMultiple)"
                } ?? "-"
                runs.append("\(rr.location - r.location)+\(rr.length) \(f) \(ps) \(attrs[.strikethroughStyle].map { "\($0)" } ?? "")")
            }
            return "\(l) \(lines.content(l).debugDescription) " + runs.joined(separator: " | ")
        }
    }

    /// Issue #6 : après un dépôt, une ligne vide cachée écrite par le déplacement gardait la mise en forme de sa
    /// voisine (elle s'affichait comme une ligne vide) quand son empreinte était celle de l'ancienne ligne à ce rang.
    @Test func glisserNeLaissePasDeLigneVideVisible() throws {
        // Le document de la capture : des paragraphes « numérotés » barrés, séparés par des lignes vides.
        let s = "# App idea\n\n  ~~1\\. Un~~\n\n  2. Deux\n\n  ~~3\\. Trois~~\n\n  ~~4\\. Quatre~~\n\n  ~~5\\. Cinq~~\n"
        let e = editeur(s)
        let w = e.dansUneFenetre()
        let r2 = try #require(e.lineRect(2))
        let r6 = try #require(e.lineRect(6))
        // Le premier paragraphe glissé sous le troisième, à la souris.
        e.updateBlockHover(at: milieu(r2))
        e.beginBlockDrag()
        e.updateBlockDrag(at: CGPoint(x: r6.midX, y: r6.maxY - 1))
        e.endBlockDrag(at: CGPoint(x: r6.midX, y: r6.maxY - 1))
        // Le paragraphe garde ses deux espaces de tête (décision du 2026-10-27).
        #expect(e.text == "# App idea\n\n  2. Deux\n\n  ~~3\\. Trois~~\n\n  ~~1\\. Un~~\n\n  ~~4\\. Quatre~~\n\n  ~~5\\. Cinq~~\n")
        #expect(formeParLigne(e) == formeParLigne(editeur(e.text)))
        for l in [1, 3, 5, 7, 9] {
            let font = e.textView.textStorage?.attribute(.font, at: e.analysis.lines.starts[l], effectiveRange: nil) as? NSFont
            #expect((font?.pointSize ?? 99) < 1, "ligne vide \(l) cachée")
        }
        _ = w

        // Un passage réécrit à l'identique : aucune empreinte ne change, mais le texte inséré a pris l'allure du titre
        // (le premier caractère remplacé) jusqu'à la dernière ligne écrite.
        let t = "# T\n\nP\n\nQ"
        let et = editeur(t)
        et.apply(Edit([Edit.Change(NSRange(location: 3, length: (t as NSString).length - 3), "\n\nP\n\nQ")], caret: 0))
        #expect(et.text == t && formeParLigne(et) == formeParLigne(editeur(t)))

        // Chaque dépôt possible, puis ⌘Z et ⇧⌘Z : la même mise en forme qu'un éditeur neuf.
        let docs = [s, "1. ~~Un~~\n2. Deux\n3. ~~Trois~~\n4. ~~Quatre~~\n\nFin\n", "- a\n- b\n- c", "- [ ] a\n- [x] b\n- [ ] c\n",
                    "> a\n\n> b\n\nP\n", "Avant\n\n<details>\n<summary>T</summary>\n\nC\n\n</details>\n\nApres\n",
                    "# T\n\n```\ncode\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\nP\n\n- a\n  - x\n  - y\n- b\n"]
        for d in docs {
            let a = editeur(d).analysis
            for l in 0..<a.lines.count {
                guard let b = EditRules.handleBlock(at: l, in: a), b.firstVisibleLine == l else { continue }
                for g in EditRules.dropGaps(moving: b, in: a) {
                    let e = editeur(d)
                    let undo = UndoManager()
                    e.undoManagerProvider = { undo }
                    guard let edit = EditRules.moveBlock(b, to: g, caret: 0, in: e.analysis) else { continue }
                    e.apply(edit)
                    #expect(formeParLigne(e) == formeParLigne(editeur(e.text)), "\(d.debugDescription) : ligne \(l) avant \(g.before)")
                    undo.undo()
                    #expect(e.text == d && formeParLigne(e) == formeParLigne(editeur(d)), "⌘Z")
                    undo.redo()
                    #expect(formeParLigne(e) == formeParLigne(editeur(e.text)), "⇧⌘Z")
                }
            }
        }
    }
}
