import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Tests de l'image fantôme et de l'annulation par Échap pendant le glisser d'un bloc ⋮⋮ (décision 0.3.0, Q16).
@MainActor @Suite struct FantomeEditeurTests {

    /// L'image fantôme apparaît au début du glisser, posée sur le bloc, à l'échelle d'écran.
    @Test func imageFantomeAuDebutDuGlisser() throws {
        let s = "A\n\nB\n\nC"
        let e = editeur(s)
        let w = e.dansUneFenetre()
        let r2 = try #require(e.lineRect(2))
        e.updateBlockHover(at: milieu(r2))
        let h = milieu(e.blockHandle.frame)
        let bloc = try #require(e.hoveredBlock)
        let cadre = try #require(e.blockRect(bloc))
        e.beginBlockDrag(at: h)

        #expect(!e.dragGhost.isHidden)
        #expect(e.dragGhost.image != nil)
        let image = try #require(e.dragGhost.image)
        #expect(abs(e.dragGhost.alphaValue - EditorController.ghostOpacity) <= 0.01)
        #expect(e.dragGhost.fades == false)

        #expect(abs(e.dragGhost.frame.origin.x - cadre.origin.x) <= 0.5)
        #expect(abs(e.dragGhost.frame.origin.y - cadre.origin.y) <= 0.5)
        #expect(abs(e.dragGhost.frame.width - cadre.width) <= 0.5)
        #expect(abs(e.dragGhost.frame.height - cadre.height) <= 0.5)

        #expect(cadre.minY <= r2.minY + 1)
        #expect(cadre.maxY >= r2.maxY - 1)
        #expect(cadre.height < 100)

        #expect(abs(CGFloat(image.width) - cadre.width * w.backingScaleFactor) <= 2)
        #expect(abs(CGFloat(image.height) - cadre.height * w.backingScaleFactor) <= 2)
        #expect(e.text == s)
        _ = w
    }

    /// Le bloc d'origine reste en place sous un voile atténué pendant le glisser.
    @Test func blocOrigineResteEnPlaceAttenue() throws {
        let s = "A\n\nB\n\nC"
        let e = editeur(s)
        let w = e.dansUneFenetre()
        let r2 = try #require(e.lineRect(2))
        e.updateBlockHover(at: milieu(r2))
        let h = milieu(e.blockHandle.frame)
        let bloc = try #require(e.hoveredBlock)
        let cadre = try #require(e.blockRect(bloc))
        e.beginBlockDrag(at: h)

        #expect(!e.dragDim.isHidden)
        #expect(abs(e.dragDim.frame.origin.x - cadre.origin.x) <= 0.5)
        #expect(abs(e.dragDim.frame.origin.y - cadre.origin.y) <= 0.5)
        #expect(abs(e.dragDim.frame.width - cadre.width) <= 0.5)
        #expect(abs(e.dragDim.frame.height - cadre.height) <= 0.5)
        #expect(e.text == s)
        _ = w
    }

    /// L'image fantôme suit le pointeur en conservant le décalage de la prise initiale.
    @Test func imageFantomeSuitLePointeur() throws {
        let s = "A\n\nB\n\nC"
        let e = editeur(s)
        let w = e.dansUneFenetre()
        let r2 = try #require(e.lineRect(2))
        e.updateBlockHover(at: milieu(r2))
        let h = milieu(e.blockHandle.frame)
        let bloc = try #require(e.hoveredBlock)
        _ = try #require(e.blockRect(bloc))
        e.beginBlockDrag(at: h)

        let o = e.dragGhost.frame.origin
        e.updateBlockDrag(at: CGPoint(x: h.x + 30, y: h.y + 50))
        #expect(abs(e.dragGhost.frame.origin.x - (o.x + 30)) <= 0.5)
        #expect(abs(e.dragGhost.frame.origin.y - (o.y + 50)) <= 0.5)

        e.updateBlockDrag(at: CGPoint(x: h.x - 10, y: h.y - 20))
        #expect(abs(e.dragGhost.frame.origin.x - (o.x - 10)) <= 0.5)
        #expect(abs(e.dragGhost.frame.origin.y - (o.y - 20)) <= 0.5)
        #expect(!e.dropIndicator.isHidden)
        _ = w
    }

    /// Au dépôt du bloc, l'image fantôme et le voile sont libérés et cachés.
    @Test func toutEstLibereAuDepot() throws {
        let s = "A\n\nB\n\nC"
        let e = editeur(s)
        let w = e.dansUneFenetre()
        let r0 = try #require(e.lineRect(0))
        let r4 = try #require(e.lineRect(4))
        e.updateBlockHover(at: milieu(r0))
        e.beginBlockDrag(at: milieu(e.blockHandle.frame))
        e.endBlockDrag(at: CGPoint(x: r4.midX, y: r4.maxY - 1))

        #expect(e.text == "B\n\nC\n\nA")
        #expect(e.dragGhost.isHidden)
        #expect(e.dragGhost.image == nil)
        #expect(e.dragDim.isHidden)
        _ = w
    }

    /// Un bloc très haut n'affiche que son haut, avec une hauteur plafonnée et un fondu en bas.
    @Test func blocTresHautHautEtFonduEnBas() throws {
        let long = (1...60).map { "Ligne \($0)" }.joined(separator: "\n") + "\n\nFin"
        let e = editeur(long)
        let w = e.dansUneFenetre()
        let r0 = try #require(e.lineRect(0))
        e.updateBlockHover(at: milieu(r0))
        let bloc = try #require(e.hoveredBlock)
        #expect(bloc.lines == 0...59)
        let cadre = try #require(e.blockRect(bloc))
        #expect(cadre.height > EditorController.ghostMaxHeight)

        e.beginBlockDrag(at: milieu(e.blockHandle.frame))
        #expect(abs(e.dragGhost.frame.height - EditorController.ghostMaxHeight) <= 0.5)
        #expect(e.dragGhost.fades == true)
        let image = try #require(e.dragGhost.image)
        #expect(CGFloat(image.height) <= EditorController.ghostMaxHeight * w.backingScaleFactor + 1)
        #expect(abs(e.dragGhost.frame.minY - cadre.minY) <= 0.5)
        _ = w
    }

    /// Un bloc bien plus haut que la fenêtre : le voile couvre tout le bloc, jusqu'à sa dernière ligne, même mise en
    /// page plus tard par TextKit 2 (défilement) ; il ne déborde pas sur le bloc suivant.
    @Test func voileSurToutUnBlocPlusHautQueLaFenetre() throws {
        let n = 300
        let long = (1...n).map { "Ligne \($0) d'un long paragraphe" }.joined(separator: "\n") + "\n\nFin"
        let e = editeur(long)
        // Fenêtre basse, mise en page laissée à TextKit 2 (pas de mise en page de tout le document).
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 300), styleMask: [.titled],
                         backing: .buffered, defer: false)
        w.contentView = e.scrollView
        e.scrollView.frame = NSRect(x: 0, y: 0, width: 900, height: 300)
        w.displayIfNeeded()
        let r0 = try #require(e.lineRect(0))
        e.updateBlockHover(at: milieu(r0))
        let bloc = try #require(e.hoveredBlock)
        #expect(bloc.lines == 0...(n - 1))
        let h = milieu(e.blockHandle.frame)
        e.beginBlockDrag(at: h)
        #expect(!e.dragDim.isHidden)
        #expect(abs(e.dragDim.frame.minY - r0.minY) <= 0.5, "le voile part du haut du bloc")

        // La suite du bloc est mise en page (comme pendant le défilement automatique), le pointeur bouge.
        let lm = try #require(e.textView.textLayoutManager)
        lm.ensureLayout(for: lm.documentRange)
        e.updateBlockDrag(at: CGPoint(x: h.x, y: h.y + 40))
        let derniere = try #require(e.lineRect(n - 1))
        let fin = try #require(e.lineRect(n + 1))
        #expect(e.dragDim.frame.maxY >= derniere.maxY - 0.5, "la dernière ligne du bloc est sous le voile")
        #expect(e.dragDim.frame.maxY <= fin.minY, "le voile ne couvre pas « Fin »")
        #expect(abs(e.dragDim.frame.minY - r0.minY) <= 0.5)
        _ = w
    }

    /// Le cadre d'un bloc inclut sa puce et toutes ses lignes de texte.
    @Test func cadreDuBlocInclutPuceEtToutesLesLignes() throws {
        let eList = editeur("- a\n- b")
        eList.miseEnPage()
        let cadreList = try #require(eList.blockRect(HandleBlock(lines: 0...0, firstVisibleLine: 0)))
        let rList0 = try #require(eList.lineRect(0))
        #expect(cadreList.minX <= rList0.minX - 10)

        let code = "Avant\n\n```\nl1\nl2\n```"
        let eCode = editeur(code)
        eCode.miseEnPage()
        let cadreCode = try #require(eCode.blockRect(HandleBlock(lines: 2...5, firstVisibleLine: 3)))
        let rCode3 = try #require(eCode.lineRect(3))
        let rCode4 = try #require(eCode.lineRect(4))
        #expect(cadreCode.minY <= rCode3.minY + 1)
        #expect(cadreCode.maxY >= rCode4.maxY - 1)
    }

    /// Le glisser par la souris déplace l'image fantôme selon le vecteur depuis la saisie initiale.
    @Test func glisserParLaSourisPrendLeBlocOuOnLAAttrape() throws {
        let s = "A\n\nB\n\nC"
        let e = editeur(s)
        let w = e.dansUneFenetre()
        let r0 = try #require(e.lineRect(0))
        e.updateBlockHover(at: milieu(r0))
        // Saisie hors du milieu de la poignée : l'image doit garder ce décalage-là, pas celui du milieu.
        let m = milieu(e.blockHandle.frame)
        let c = CGPoint(x: m.x + 4, y: m.y + 3)
        let bloc = try #require(e.hoveredBlock)
        let cadre = try #require(e.blockRect(bloc))

        e.blockHandle.mouseDown(with: souris(.leftMouseDown, c, dans: e))
        let p = CGPoint(x: c.x + 40, y: c.y + 60)
        e.blockHandle.mouseDragged(with: souris(.leftMouseDragged, p, dans: e))
        #expect(abs(e.dragGhost.frame.origin.x - (cadre.minX + 40)) <= 0.5)
        #expect(abs(e.dragGhost.frame.origin.y - (cadre.minY + 60)) <= 0.5)

        e.blockHandle.mouseUp(with: souris(.leftMouseUp, p, dans: e))
        #expect(e.dragGhost.image == nil)
        _ = w
    }

    /// Échap pendant un glisser annule l'opération et rétablit l'état sans modifier le texte ni l'historique.
    @Test func echapAnnuleLeGlisser() throws {
        let s = "A\n\nB\n\nC"
        let e = editeur(s)
        let w = e.dansUneFenetre()
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        let r0 = try #require(e.lineRect(0))
        let r4 = try #require(e.lineRect(4))

        e.updateBlockHover(at: milieu(r0))
        let c = milieu(e.blockHandle.frame)
        let p = CGPoint(x: r4.midX, y: r4.maxY - 1)

        e.blockHandle.mouseDown(with: souris(.leftMouseDown, c, dans: e))
        e.blockHandle.mouseDragged(with: souris(.leftMouseDragged, p, dans: e))
        #expect(e.blockDrag != nil)
        #expect(!e.dropIndicator.isHidden)

        e.textView.doCommand(by: #selector(NSResponder.cancelOperation(_:)))

        #expect(e.blockDrag == nil)
        #expect(e.currentDropGap == nil)
        #expect(e.dropIndicator.isHidden)
        #expect(e.dragGhost.isHidden)
        #expect(e.dragGhost.image == nil)
        #expect(e.dragDim.isHidden)
        #expect(e.text == s)

        e.blockHandle.mouseUp(with: souris(.leftMouseUp, p, dans: e))
        #expect(e.text == s)
        #expect(undo.canUndo == false)

        e.updateBlockHover(at: milieu(r0))
        #expect(!e.blockHandle.isHidden)
        #expect(e.blockHandle.alphaValue == 1)

        let nouveauC = milieu(e.blockHandle.frame)
        e.blockHandle.mouseDown(with: souris(.leftMouseDown, nouveauC, dans: e))
        e.blockHandle.mouseDragged(with: souris(.leftMouseDragged, p, dans: e))
        e.blockHandle.mouseUp(with: souris(.leftMouseUp, p, dans: e))
        #expect(e.text == "B\n\nC\n\nA")
        _ = w
    }

    /// Échap hors d'un glisser ne change rien et ne plante pas.
    @Test func echapHorsGlisserNeChangeRien() {
        let e = editeur("A")
        e.textView.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(e.text == "A")
        #expect(e.blockDrag == nil)
    }

    /// Le défilement automatique emmène l'image fantôme avec le déplacement vertical.
    @Test func defilementAutomatiqueEmmeneImageFantome() throws {
        let long = (1...80).map { "Ligne \($0)" }.joined(separator: "\n\n")
        let e = editeur(long)
        let w = e.dansUneFenetre(hauteur: 300)
        let r0 = try #require(e.lineRect(0))
        e.updateBlockHover(at: milieu(r0))
        e.beginBlockDrag(at: milieu(e.blockHandle.frame))

        let v = e.textView.visibleRect
        e.updateBlockDrag(at: CGPoint(x: v.midX, y: v.maxY - 5))
        let g0 = e.dragGhost.frame.minY
        let y0 = e.scrollView.contentView.bounds.origin.y
        e.autoscrollStep()

        #expect(e.scrollView.contentView.bounds.origin.y > y0)
        #expect(abs((e.dragGhost.frame.minY - g0) - (e.scrollView.contentView.bounds.origin.y - y0)) <= 0.5)
        _ = w
    }

    /// En mode brut, aucune image fantôme n'est créée ni affichée.
    @Test func modeBrutPasDImageFantome() {
        let e = editeur("A\n\nB")
        e.isRaw = true
        e.beginBlockDrag()
        #expect(e.dragGhost.isHidden)
        #expect(e.dragGhost.image == nil)
    }
}
