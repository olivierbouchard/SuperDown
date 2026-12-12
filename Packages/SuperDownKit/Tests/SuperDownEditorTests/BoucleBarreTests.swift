import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Barre de défilement et largeur de la colonne. Avec les barres classiques (toujours visibles), quand la hauteur du
/// contenu tombait à quelques points de celle de la fenêtre, la barre apparaissait et rétrécissait la colonne (donc les
/// images, donc le contenu), le contenu rentrait, la barre disparaissait, la colonne s'élargissait, et ainsi de suite :
/// `-[NSTextView layout] failed to converge after 5 iterations` et une image dessinée sur le titre. La colonne ne
/// dépend plus de la barre : le contenu a la même hauteur avec ou sans elle.
@MainActor @Suite(.serialized) struct BoucleBarreTests {
    static let texte = "# Titre\n\nUn mot.\n\n![photo](Page/photo.png)\n\nAjout de texte après l'image.\n"
    static let largeur: CGFloat = 700

    func page(_ texte: String = BoucleBarreTests.texte) throws -> EditorController {
        let p = try PageAvecImages()
        try p.image("Page/photo.png", 1200, 800)
        return p.editeur(texte)
    }

    /// L'éditeur dans une fenêtre de cette taille (barres classiques ou en surimpression), mis en page quelques fois.
    func fenetre(_ e: EditorController, largeur: CGFloat = BoucleBarreTests.largeur, hauteur: CGFloat,
                 style: NSScroller.Style = .legacy, apres: (() -> Void)? = nil) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: largeur, height: hauteur), styleMask: [.titled], backing: .buffered, defer: false)
        e.scrollView.scrollerStyle = style
        w.contentView = e.scrollView
        e.scrollView.frame = NSRect(x: 0, y: 0, width: largeur, height: hauteur)
        e.textView.postsFrameChangedNotifications = true
        apres?()
        for _ in 0..<4 {
            w.layoutIfNeeded(); w.displayIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        return w
    }

    func contenu(_ e: EditorController) -> CGFloat {
        (e.textView.textLayoutManager?.usageBoundsForTextContainer.maxY ?? 0) + 2 * e.textView.textContainerInset.height
    }

    /// La largeur de la colonne, la hauteur du contenu, la barre, et toutes les largeurs de colonne vues pendant la mise en
    /// page de la fenêtre (la boucle les faisait alterner).
    func mesure(hauteur: CGFloat, style: NSScroller.Style = .legacy, largeur: CGFloat = BoucleBarreTests.largeur,
                texte: String = BoucleBarreTests.texte) throws -> (colonne: CGFloat, contenu: CGFloat, barre: Bool, vues: Set<CGFloat>) {
        let e = try page(texte)
        var vues = Set<CGFloat>()
        var obs: NSObjectProtocol?
        _ = fenetre(e, largeur: largeur, hauteur: hauteur, style: style) {
            obs = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: e.textView, queue: nil) { _ in
                MainActor.assumeIsolated { vues.insert(e.columnWidth) }
            }
        }
        obs.map { NotificationCenter.default.removeObserver($0) }
        return (e.columnWidth, contenu(e), !(e.scrollView.verticalScroller?.isHidden ?? true), vues)
    }

    /// Autour de la hauteur où la barre apparaît (ici 589 pt), la colonne est la même que sans barre et la zone de texte
    /// ne change de largeur à aucun moment.
    @Test func colonneIndependanteDeLaBarre() throws {
        let sans = try mesure(hauteur: 2000)
        #expect(!sans.barre)
        for h in stride(from: 570, through: 610, by: 1) {
            let m = try mesure(hauteur: CGFloat(h))
            #expect(m.colonne == sans.colonne, "fenêtre \(h) : colonne \(m.colonne), sans barre \(sans.colonne)")
            #expect(abs(m.contenu - sans.contenu) < 0.5, "fenêtre \(h) : contenu \(m.contenu), sans barre \(sans.contenu)")
            #expect(m.vues.subtracting([sans.colonne]).isEmpty, "fenêtre \(h) : largeurs de colonne vues \(m.vues.sorted())")
            #expect(m.barre == (m.contenu > CGFloat(h)), "fenêtre \(h) : barre \(m.barre), contenu \(m.contenu)")
        }
    }

    /// Fenêtre large : la colonne reste à 720 pt (710 sans les 2 × 5 pt de marge du conteneur), barre ou non.
    @Test func fenetreLargeColonneDe720() throws {
        let sans = try mesure(hauteur: 3000, largeur: 1000)
        let avec = try mesure(hauteur: 300, largeur: 1000)
        #expect(!sans.barre && avec.barre)
        #expect(sans.colonne == 710 && avec.colonne == 710, "colonne \(sans.colonne) sans barre, \(avec.colonne) avec")
    }

    /// Barres en surimpression (réglage par défaut avec un trackpad) : rien ne change, la marge est celle d'avant.
    @Test(arguments: [600, 700, 800, 816, 900, 1200] as [CGFloat])
    func surimpressionMargesInchangees(largeur: CGFloat) throws {
        let e = try page()
        _ = fenetre(e, largeur: largeur, hauteur: 300, style: .overlay)
        #expect(e.textView.textContainerInset.width == max(48, ((largeur - 720) / 2).rounded()))
    }

    /// Barres classiques sans barre affichée : marge d'avant aussi.
    @Test(arguments: [600, 700, 800, 816, 900, 1200] as [CGFloat])
    func classiquesSansBarreMargesInchangees(largeur: CGFloat) throws {
        let e = try page()
        _ = fenetre(e, largeur: largeur, hauteur: 3000)
        #expect(e.scrollView.verticalScroller?.isHidden ?? true)
        #expect(e.textView.textContainerInset.width == max(48, ((largeur - 720) / 2).rounded()))
    }
}
