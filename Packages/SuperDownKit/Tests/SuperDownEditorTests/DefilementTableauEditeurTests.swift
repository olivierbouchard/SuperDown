import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Un tableau plus large que la colonne défile horizontalement (issue #9) : seul le tableau bouge, curseur, clic et
/// grille suivent, le texte ne change pas.
@MainActor @Suite struct DefilementTableauEditeurTests {
    let large = """
    Avant le tableau.

    | Nom | Une colonne assez longue pour déborder | Encore une colonne très large ici | Fin |
    | --- | --- | --- | --- |
    | a | une cellule avec beaucoup de texte dedans | une autre cellule avec du texte | zz |

    Après le tableau.
    """
    let etroit = "Avant.\n\n| a | b |\n|---|---|\n| c | d |\n\nAprès."

    /// Abscisse (dans la vue) de la place du curseur en `i`, même hors de la colonne (`firstRect` ne la donne pas).
    func x(_ e: EditorController, _ i: Int) -> CGFloat {
        let lm = e.textView.textLayoutManager!, cs = lm.textContentManager!
        let location = cs.location(cs.documentRange.location, offsetBy: i)!
        lm.ensureLayout(for: NSTextRange(location: location))
        var x = CGFloat.nan
        lm.enumerateTextSegments(in: NSTextRange(location: location), type: .standard, options: []) { _, f, _, _ in
            x = f.minX
            return false
        }
        return e.textView.textContainerOrigin.x + x
    }

    /// Le bord droit de la partie visible du tableau (bord droit de la colonne de texte), en coordonnées de la vue.
    func bordDroit(_ e: EditorController) -> CGFloat {
        e.textView.textContainerOrigin.x + (e.textView.textContainer?.lineFragmentPadding ?? 0) + e.columnWidth
    }

    @Test func unTableauQuiTientNeBougePas() throws {
        let e = editeur(etroit)
        e.miseEnPage(largeur: 700)
        let s = etroit as NSString
        let d = s.range(of: "d").location
        let avant = x(e, d)
        e.scrollTable(0, by: 80)
        #expect(e.tableOffset(0) == 0)
        #expect(x(e, d) == avant)
    }

    @Test func leTableauDefileEtResteBorne() throws {
        let e = editeur(large)
        e.miseEnPage(largeur: 600)
        let s = large as NSString
        let zz = s.range(of: "zz").location
        let fin = s.range(of: "Fin").location
        let a = s.range(of: "| a").location + 2
        let avant = x(e, zz)
        #expect(avant > bordDroit(e), "la dernière colonne est cachée à droite")
        let xa = x(e, a)
        let xFin = x(e, fin)
        let xApres = x(e, s.range(of: "Après").location)
        e.scrollTable(0, by: 100)
        #expect(e.tableOffset(0) == 100)
        #expect(abs(x(e, zz) - (avant - 100)) < 0.5, "les cases suivent")
        #expect(abs(x(e, fin) - (xFin - 100)) < 0.5, "l'en-tête aussi")
        #expect(x(e, s.range(of: "Après").location) == xApres, "le reste de la page ne bouge pas")
        e.scrollTable(0, by: 100_000)
        let max = e.tableOffset(0)
        #expect(max > 100)
        // Au bout : le bord droit du tableau est au bord droit de la colonne.
        let frame = try #require(e.tableFrame(0))
        #expect(abs(frame.maxX - bordDroit(e)) < 1.5)
        #expect(x(e, zz) < bordDroit(e))
        e.scrollTable(0, by: -100_000)
        #expect(e.tableOffset(0) == 0)
        #expect(x(e, a) == xa)
    }

    @Test func leDefilementNeChangePasLeTexte() {
        let e = editeur(large)
        e.miseEnPage(largeur: 600)
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        e.scrollTable(0, by: 150)
        e.miseEnPage(largeur: 600)
        #expect(e.textView.string == large, "octet pour octet")
        #expect(!undo.canUndo)
    }

    @Test func leCurseurDansUneCaseCacheeLaMontre() throws {
        let e = editeur(large)
        e.miseEnPage(largeur: 600)
        let s = large as NSString
        let zz = s.range(of: "zz").location
        e.textView.setSelectedRange(NSRange(location: zz + 2, length: 0))
        #expect(e.tableOffset(0) > 0, "le tableau a défilé")
        let xc = x(e, zz + 2)
        let gauche = e.textView.textContainerOrigin.x + (e.textView.textContainer?.lineFragmentPadding ?? 0)
        #expect(xc <= bordDroit(e) && xc >= gauche, "le curseur est visible")
        // Retour au début de la ligne : le tableau revient.
        let a = s.range(of: "| a").location + 2
        e.textView.setSelectedRange(NSRange(location: a, length: 0))
        #expect(e.tableOffset(0) < 1)
    }

    @Test func laFrappeDansLaDerniereCaseResteVisible() throws {
        let e = editeur(large)
        e.miseEnPage(largeur: 600)
        let s = large as NSString
        let zz = s.range(of: "zz").location
        let xApres = x(e, s.range(of: "Après").location)
        e.textView.setSelectedRange(NSRange(location: zz + 2, length: 0))
        for _ in 0..<5 { e.textView.insertText(" encore du texte", replacementRange: NSRange(location: NSNotFound, length: 0)) }
        let caret = e.textView.selectedRange().location
        #expect(e.textView.string.contains("zz encore du texte encore"))
        #expect(x(e, caret) <= bordDroit(e) + 0.5, "le curseur suit la frappe")
        #expect(e.tableOffset(0) > 0)
        // Une fois remise en page, la page ne part pas à droite (NSTextView décalait le conteneur de ce qui
        // dépassait à gauche).
        e.textView.layoutSubtreeIfNeeded()
        let marge = e.textView.textContainerInset
        #expect(e.textView.textContainerOrigin == NSPoint(x: marge.width, y: marge.height))
        #expect(x(e, (e.textView.string as NSString).range(of: "Après").location) == xApres)
    }

    @Test func unClicVaDansLaCaseDecalee() throws {
        let e = editeur(large)
        e.miseEnPage(largeur: 600)
        let s = large as NSString
        let zz = s.range(of: "zz").location
        e.scrollTable(0, by: 100_000)
        let rect = e.textView.firstRect(forCharacterRange: NSRange(location: zz, length: 1), actualRange: nil)
        let window = try #require(e.textView.window)
        let point = e.textView.convert(window.convertFromScreen(rect), from: nil)
        let i = e.textView.characterIndexForInsertion(at: NSPoint(x: point.midX - 1, y: point.midY))
        #expect(i == zz || i == zz + 1, "le clic tombe sur la case montrée")
    }

    /// TextKit relit le cadre décalé en remettant une ligne en page : le décalage ne doit pas s'y ajouter.
    @Test func laMiseEnPageNAccumulePasLeDecalage() throws {
        let e = editeur(large)
        e.miseEnPage(largeur: 600)
        let s = large as NSString
        let zz = s.range(of: "zz").location
        let lm = try #require(e.textView.textLayoutManager)
        let avant = x(e, zz)
        e.scrollTable(0, by: 100)
        for _ in 0..<3 {
            lm.invalidateLayout(for: lm.documentRange)
            lm.ensureLayout(for: lm.documentRange)
            #expect(abs(x(e, zz) - (avant - 100)) < 0.5)
        }
        // Lu à la nouvelle place avant la remise en page : TextKit garde encore l'ancien cadre décalé.
        e.scrollTable(0, by: 50)
        #expect(abs(x(e, zz) - (avant - 150)) < 0.5)
        #expect(abs(x(e, zz) - (avant - 150)) < 0.5)
        lm.invalidateLayout(for: lm.documentRange)
        lm.ensureLayout(for: lm.documentRange)
        #expect(abs(x(e, zz) - (avant - 150)) < 0.5)
        e.scrollTable(0, by: -150)
        lm.invalidateLayout(for: lm.documentRange)
        lm.ensureLayout(for: lm.documentRange)
        #expect(abs(x(e, zz) - avant) < 0.5)
    }

    @Test func leDecalageSurvitALaMiseEnFormeDuTableau() {
        let e = editeur(large)
        e.miseEnPage(largeur: 600)
        e.scrollTable(0, by: 120)
        e.restyleAll()
        e.miseEnPage(largeur: 600)
        #expect(e.tableOffset(0) == 120)
    }

    /// Les pixels d'une autre couleur que le fond (pris dans le coin) dans une bande de l'image, en points de la vue.
    func encre(_ png: Data, x: ClosedRange<CGFloat>, y: ClosedRange<CGFloat>) throws -> Int {
        let rep = try #require(NSBitmapImageRep(data: png))
        let scale = CGFloat(rep.pixelsWide) / 600
        let fond = try #require(rep.colorAt(x: 2, y: 2)?.usingColorSpace(.deviceRGB))
        let reference = fond.redComponent + fond.greenComponent + fond.blueComponent
        var n = 0
        for py in Int(y.lowerBound * scale)..<Int(y.upperBound * scale) {
            for px in Int(x.lowerBound * scale)..<Int(x.upperBound * scale) {
                guard let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.deviceRGB) else { continue }
                if abs(c.redComponent + c.greenComponent + c.blueComponent - reference) > 0.1 { n += 1 }
            }
        }
        return n
    }

    @Test func leDessinEstCoupeALaColonneEtLaBarreApparait() throws {
        let e = editeur(large)
        e.textView.appearance = NSAppearance(named: .aqua)
        e.miseEnPage(largeur: 600)
        let frame = try #require(e.tableFrame(0))
        let png0 = try #require(e.snapshotPNG(width: 600))
        e.scrollTable(0, by: 150)
        let png1 = try #require(e.snapshotPNG(width: 600))
        #expect(png0 != png1, "le tableau a bougé")
        // À gauche du tableau (marge de la page) : rien du tableau, même défilé.
        #expect(try encre(png1, x: 2...(frame.minX - 2), y: frame.minY...frame.maxY) == 0)
        // À droite de la colonne : rien non plus.
        #expect(try encre(png1, x: (bordDroit(e) + 2)...598, y: frame.minY...frame.maxY) == 0)
        // La barre de défilement, sous la grille.
        #expect(try encre(png1, x: frame.minX...bordDroit(e), y: (frame.maxY + 1)...(frame.maxY + 6)) > 0)
    }

    @Test func unTableauQuiTientSeDessineCommeAvant() throws {
        let e = editeur(etroit)
        e.textView.appearance = NSAppearance(named: .aqua)
        e.miseEnPage(largeur: 600)
        let frame = try #require(e.tableFrame(0))
        let png0 = try #require(e.snapshotPNG(width: 600))
        e.scrollTable(0, by: 80)
        let png1 = try #require(e.snapshotPNG(width: 600))
        #expect(png0 == png1)
        #expect(try encre(png0, x: frame.minX...bordDroit(e), y: (frame.maxY + 1)...(frame.maxY + 6)) == 0, "pas de barre")
    }

    /// La surface de dessin d'une ligne d'un tableau trop large garde la largeur du conteneur (RAM).
    @Test func laSurfaceGardeLaLargeurDuConteneur() throws {
        let e = editeur(large)
        e.miseEnPage(largeur: 600)
        let lm = try #require(e.textView.textLayoutManager)
        let cs = try #require(lm.textContentManager as? NSTextContentStorage)
        let width = try #require(e.textView.textContainer?.size.width)
        for row in e.analysis.tables[0].rows {
            let location = try #require(cs.location(cs.documentRange.location, offsetBy: e.analysis.lines.starts[row.line]))
            let f = try #require(lm.textLayoutFragment(for: location) as? BlockLayoutFragment)
            #expect(f.renderingSurfaceBounds.width <= width + 0.5)
        }
    }
}
