import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Issue Gitea #2, bug 1 : en remontant une page qui finit par une grande image, ce qui est à l'écran sautait vers le
/// bas de 80 à 200 pt d'un coup (mesuré sur le second Mac). Cause : TextKit estime la hauteur de ce qu'il n'a pas encore
/// mis en page ; en remontant, les paragraphes d'au-dessus prennent leur vraie hauteur, plus grande (ici 1 975 → 2 532 pt),
/// et tout ce qui est à l'écran descend d'autant. La page entière est donc mise en page d'emblée : sa hauteur ne bouge
/// plus quand on la parcourt.
@MainActor @Suite(.serialized) struct DefilementImageTests {
    static func texte(image: String) -> String {
        var s = "# Notes de voyage\n\n"
        for i in 1...6 {
            s += "## Jour \(i)\n\nUne journée tranquille, avec une longue marche le long de la côte, quelques arrêts pour "
            s += "regarder la mer et un repas simple au village. Le soir, retour par le chemin des crêtes.\n\n"
            s += "- Départ à 9 h\n- Pique-nique\n- Retour vers 18 h\n\n"
        }
        return s + "Photo de la fin du séjour :\n\n" + image + "\n"
    }

    /// La hauteur de la page à l'ouverture, puis après l'avoir descendue jusqu'en bas et remontée par petits pas.
    func hauteurs(_ texte: String) throws -> (ouverte: CGFloat, remontee: CGFloat) {
        let p = try PageAvecImages()
        try p.image("Page/photo.png", 4000, 3000)
        let e = p.editeur(texte)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        w.contentView = e.scrollView
        e.scrollView.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        func afficher() {
            w.layoutIfNeeded()
            w.displayIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        afficher()
        e.attendreImages()
        let clip = e.scrollView.contentView
        let lm = try #require(e.textView.textLayoutManager)
        // La hauteur que TextKit connaît une fois la page ouverte (estimée pour ce qui n'est pas mis en page).
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        afficher()
        let ouverte = lm.usageBoundsForTextContainer.maxY
        clip.scroll(to: NSPoint(x: 0, y: max(0, e.textView.frame.height - clip.bounds.height)))
        e.scrollView.reflectScrolledClipView(clip)
        afficher()
        for _ in 1...90 {
            let y = clip.bounds.minY
            guard y > 0 else { break }
            clip.scroll(to: NSPoint(x: 0, y: max(0, y - 15)))
            e.scrollView.reflectScrolledClipView(clip)
            afficher()
        }
        return (ouverte, lm.usageBoundsForTextContainer.maxY)
    }

    @Test func hauteurStableEnRemontantUnePageAvecUneImage() throws {
        let h = try hauteurs(Self.texte(image: "![photo](Page/photo.png)"))
        #expect(abs(h.remontee - h.ouverte) < 1, "à l'ouverture \(h.ouverte), après la remontée \(h.remontee)")
    }
}
