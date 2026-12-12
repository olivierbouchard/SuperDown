import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Une fenêtre jamais affichée qui se dit active : AppKit y pose son vrai curseur (`NSTextInsertionIndicator`).
private final class FenetreActive: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

/// Issue #24 : Entrée sur la ligne au-dessus d'une image la faisait disparaître 1 à 2 s (le curseur aussi). Cause :
/// `apply` fait défiler jusqu'au curseur (`scrollRangeToVisible`) avant la mise en page ; dans une page plus haute que
/// la fenêtre, la mise en page de TextKit qui suit laissait alors sa partie visible vide (`viewportRange`) :
/// `updateImageViews`, qui n'y trouvait plus l'image, retirait sa vue, et le curseur restait caché, jusqu'à la mise en
/// page ou au clignotement suivant. L'image n'était pas redécodée (elle restait dans le cache).
@MainActor @Suite(.serialized) struct ImageSautDeLigneTests {
    /// Huit lignes de texte, l'image (710 × 473 pt), puis du texte : plus haut que la fenêtre de 500 pt.
    static let texte = String(repeating: "Ligne de texte assez longue pour remplir.\n\n", count: 8) + "![](Page/rouge.png)\n\nAprès"
    /// La fin de la huitième ligne, juste au-dessus de l'image (une ligne vide cachée entre les deux).
    static let finDeLigne = 41 + 43 * 7

    func dansUneFenetre(_ e: EditorController, hauteur: CGFloat = 500) -> NSWindow {
        _ = NSApplication.shared
        let w = FenetreActive(contentRect: NSRect(x: 0, y: 0, width: 900, height: hauteur), styleMask: [.titled],
                         backing: .buffered, defer: false)
        w.contentView = e.scrollView
        e.scrollView.frame = NSRect(x: 0, y: 0, width: 900, height: hauteur)
        e.scrollView.wantsLayer = true
        w.makeFirstResponder(e.textView)
        afficher(w)
        return w
    }

    /// Une image à l'écran : mise en page des vues, puis des calques ; sans laisser passer de temps (pas de minuterie).
    func afficher(_ w: NSWindow) {
        w.displayIfNeeded()
        func calques(_ l: CALayer) { l.layoutIfNeeded(); l.displayIfNeeded(); for s in l.sublayers ?? [] { calques(s) } }
        if let l = w.contentView?.layer { calques(l) }
        CATransaction.flush()
    }

    func vues(_ e: EditorController) -> [ImageBlockView] { e.textView.subviews.compactMap { $0 as? ImageBlockView } }

    /// La partie visible de TextKit, en caractères.
    func partieVisible(_ e: EditorController) -> NSRange? {
        guard let lm = e.textView.textLayoutManager, let r = lm.textViewportLayoutController.viewportRange else { return nil }
        let a = lm.offset(from: lm.documentRange.location, to: r.location)
        return NSRange(location: a, length: lm.offset(from: r.location, to: r.endLocation))
    }

    enum Geste: String, CaseIterable { case entreeEnFin, entreeAuMilieu, entreeAuDebut, texte }

    @Test(arguments: Geste.allCases)
    func imageGardeeQuandLeTexteAuDessusChange(_ geste: Geste) throws {
        let p = try PageAvecImages()
        try p.image("Page/rouge.png", 3000, 2000)
        let e = p.editeur(Self.texte)
        let w = dansUneFenetre(e)
        e.attendreImages()
        afficher(w)
        let v = try #require(vues(e).first)
        let bitmap = try #require(v.bitmap)
        let chargements = ImageStore.shared.loads
        switch geste {
        case .entreeEnFin: e.textView.setSelectedRange(NSRange(location: Self.finDeLigne, length: 0))
        case .entreeAuMilieu: e.textView.setSelectedRange(NSRange(location: Self.finDeLigne - 10, length: 0))
        case .entreeAuDebut: e.textView.setSelectedRange(NSRange(location: 43 * 7, length: 0))
        case .texte: e.textView.setSelectedRange(NSRange(location: Self.finDeLigne, length: 0))
        }
        afficher(w)
        e.taper(geste == .texte ? "abc" : "\n")
        afficher(w)
        let l = try #require(e.analysis.images.first?.line)
        let d = try #require(e.affichage(l))
        let visible = try #require(partieVisible(e))
        #expect(visible.length > 0, "la partie visible de TextKit n'est pas vide : \(visible)")
        #expect(vues(e).count == 1, "l'image reste affichée")
        #expect(vues(e).first === v, "la même vue")
        #expect(v.bitmap === bitmap, "la même image décodée")
        #expect(v.layer?.contents as AnyObject? === bitmap.surface)
        #expect(!v.isHidden && v.superview === e.textView)
        let ligne = try #require(e.lineRect(l))
        #expect(v.frame == EditorController.pixelAligned(NSRect(x: ligne.minX, y: ligne.minY + ImageDisplay.margin,
                                                               width: d.size.width, height: d.size.height),
                                                        scale: e.imageBackingScale), "à sa nouvelle place")
        #expect(ImageStore.shared.loads == chargements, "aucun nouveau décodage")
        #expect(ImageStore.shared.pendingCount == 0)
        // Et rien ne change ensuite (la mise en page entière, 0,3 s plus tard, comprise).
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        afficher(w)
        #expect(vues(e).first === v && v.bitmap === bitmap)
        #expect(ImageStore.shared.loads == chargements, "aucun nouveau décodage")
    }

    /// Le curseur reste affiché sur la nouvelle ligne, à sa place, sans attendre le clignotement suivant (il était caché
    /// et laissé sur l'ancienne ligne). Aussi dans une longue page sans image : la partie visible y était vide de même.
    @Test(arguments: [true, false]) func curseurGardeQuandEntreeAuDessus(_ image: Bool) throws {
        let p = try PageAvecImages()
        try p.image("Page/rouge.png", 3000, 2000)
        let texte = image ? Self.texte : Self.texte.replacingOccurrences(of: "![](Page/rouge.png)",
                                                                       with: String(repeating: "Encore du texte.\n\n", count: 20))
        let e = p.editeur(texte)
        let w = dansUneFenetre(e)
        e.attendreImages()
        afficher(w)
        e.textView.setSelectedRange(NSRange(location: Self.finDeLigne, length: 0))
        afficher(w)
        e.taper("\n")
        afficher(w)
        let visible = try #require(partieVisible(e))
        #expect(visible.length > 0, "la partie visible de TextKit n'est pas vide : \(visible)")
        let indicateur = try #require(e.textView.subviews.first { $0 is NSTextInsertionIndicator } as? NSTextInsertionIndicator)
        #expect(!indicateur.isHidden && indicateur.displayMode != .hidden, "le curseur est affiché")
        let caret = e.textView.selectedRange().location
        let ligne = try #require(e.lineRect(e.analysis.lines.line(containing: caret)))
        #expect(abs(indicateur.frame.midY - ligne.midY) < 1, "sur sa ligne : \(indicateur.frame) dans \(ligne)")
    }
}
