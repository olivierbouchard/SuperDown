import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Le titre est centré dans sa pastille, au repos comme pendant le renommage (retour du propriétaire sur la 0.8.7 :
/// « General » avait 14 pt à gauche et 19,5 pt à droite, mesuré au pixel sur sa capture). Mesuré sur ce qui est
/// dessiné : l'encre du texte dans la pastille.
@MainActor @Suite(.serialized) struct TitreCentreTests {
    private func fenetre(_ t: SpaceTemp, page: String) -> SpaceWindowController {
        let c = SpaceWindowController(space: t.space, theme: EditorTheme(), preferences: AppDefaults.temporary())
        c.window?.appearance = NSAppearance(named: .darkAqua)
        c.open(t.url.appendingPathComponent(page))
        dessine(c)
        return c
    }

    private func dessine(_ c: SpaceWindowController) {
        for _ in 0..<3 {
            c.window?.setFrame(NSRect(x: 0, y: 0, width: 1100, height: 760), display: true)
            c.window?.layoutIfNeeded(); c.window?.displayIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
    }

    /// Les marges entre l'encre du titre et les bords de la pastille, en points : (gauche, droite, haut, bas). Mesurées
    /// sur le rendu de la fenêtre (le texte posé dans le verre n'est pas dessiné par la pastille seule) : l'encre est ce
    /// qui s'écarte du fond de la pastille, sans son contour (3 pt).
    private func marges(_ c: SpaceWindowController) -> (g: CGFloat, d: CGFloat, h: CGFloat, b: CGFloat) {
        let p = c.titreBarre.pastille
        let cadre = c.window!.contentView!.superview!
        let rect = p.convert(p.bounds, to: cadre)
        let rep = cadre.bitmapImageRepForCachingDisplay(in: rect)!
        cadre.cacheDisplay(in: rect, to: rep)
        let echelle = CGFloat(rep.pixelsWide) / rect.width
        func lum(_ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)?.brightnessComponent ?? 0 }
        let bord = Int(3 * echelle)
        let fond = lum(bord + 2, rep.pixelsHigh / 2)
        var x0 = Int.max, x1 = -1, y0 = Int.max, y1 = -1
        for y in bord..<(rep.pixelsHigh - bord) { for x in bord..<(rep.pixelsWide - bord) where abs(lum(x, y) - fond) > 0.12 {
            x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
        }}
        let largeur = CGFloat(rep.pixelsWide), hauteur = CGFloat(rep.pixelsHigh)
        return (CGFloat(x0) / echelle, (largeur - CGFloat(x1) - 1) / echelle,
                CGFloat(y0) / echelle, (hauteur - CGFloat(y1) - 1) / echelle)
    }

    /// Le centrage vertical qui se voit (centrage optique) : le milieu entre le haut des capitales et la ligne de base,
    /// par rapport au milieu de la pastille, en points (positif : texte trop bas). L'encre ne convient pas : les lettres
    /// rondes descendent un peu sous la ligne de base, les hampes (l, d) dépassent les capitales.
    private func ecartVertical(_ c: SpaceWindowController) -> CGFloat {
        let p = c.titreBarre.pastille, titre = c.titreBarre.titre
        let police = try! #require(titre.font)
        let cadre = titre.convert(titre.bounds, to: p)
        // La pastille n'est pas retournée : y vers le haut ; la ligne de base est à `firstBaselineOffsetFromTop` sous le haut.
        let ligneDeBase = cadre.maxY - titre.firstBaselineOffsetFromTop
        let milieuOptique = ligneDeBase + police.capHeight / 2
        return p.bounds.midY - milieuOptique
    }

    /// Au repos : autant de place à gauche qu'à droite, et centré verticalement sur les capitales.
    @Test(arguments: ["General", "Notes", "Accueil", "Plan du projet", "WWWWWWWW"])
    func centreAuRepos(nom: String) throws {
        let t = try SpaceTemp(["\(nom).md": "# x"])
        let c = fenetre(t, page: "\(nom).md")
        let m = marges(c)
        #expect(abs(m.g - m.d) <= 0.5, "« \(nom) » : \(m.g) pt à gauche, \(m.d) pt à droite")
        #expect(abs(ecartVertical(c)) <= 0.5, "« \(nom) » : \(ecartVertical(c)) pt trop bas")
        // La marge elle-même : 14 pt et la place du × (toujours là, même avec un seul onglet : retour du propriétaire sur
        // la 0.8.50), plus jusqu'à 1 pt de l'arrondi des largeurs au nombre pair et un demi-point d'approche des lettres.
        let voulue = TitreBarre.marge + TitreBarre.margeFermer
        #expect(abs(m.g - voulue) <= 1.5, "« \(nom) » : marge de \(m.g) pt au lieu de \(voulue)")
    }

    /// Pendant le renommage aussi, avant et après la frappe.
    @Test func centrePendantLeRenommage() throws {
        let t = try SpaceTemp(["General.md": "# x"])
        let c = fenetre(t, page: "General.md")
        let tb = c.titreBarre
        tb.beginEditing()
        let editeur = try #require(tb.titre.currentEditor() as? NSTextView)
        editeur.selectedRange = NSRange(location: (editeur.string as NSString).length, length: 0)
        dessine(c)
        var m = marges(c)
        #expect(abs(m.g - m.d) <= 1, "au double-clic : \(m.g) pt à gauche, \(m.d) pt à droite")
        #expect(abs(ecartVertical(c)) <= 0.5, "au double-clic : \(ecartVertical(c)) pt trop bas")
        editeur.insertText(" Notes", replacementRange: editeur.selectedRange())
        dessine(c)
        m = marges(c)
        #expect(abs(m.g - m.d) <= 1, "après la frappe : \(m.g) pt à gauche, \(m.d) pt à droite")
        #expect(abs(ecartVertical(c)) <= 0.5, "après la frappe : \(ecartVertical(c)) pt trop bas")
        tb.endEditing(rename: false)
    }
}
