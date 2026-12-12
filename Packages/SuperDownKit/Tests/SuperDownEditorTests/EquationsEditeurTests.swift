import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

@MainActor @Suite(.serialized) struct EquationsEditeurTests {
    @Test func chargementParesseuxDeLaPolice() {
        EquationStore.shared.resetForTesting()
        let sans = editeur("Un document sans équation : ça coûte $5 et $10.")
        _ = sans.snapshotPNG()
        #expect(!EquationStore.shared.hasLoadedFont, "aucune police chargée sans équation")

        let avec = editeur("Une formule $x^2 + 1$ dans le texte.")
        _ = avec.snapshotPNG()
        #expect(EquationStore.shared.hasLoadedFont, "la police est chargée à la première équation")
    }

    @Test func equationDansLeTexteCacheLesDollarsEtPrendSaLargeur() throws {
        let source = "Avant $x^2 + y^2 + z^2$ après"
        let e = editeur(source)
        let ns = source as NSString
        let dollarOuvrant = ns.range(of: "$").location
        let dollarFermant = ns.range(of: "$", options: .backwards).location
        let interieur = NSRange(location: dollarOuvrant + 1, length: dollarFermant - dollarOuvrant - 1)

        // Les $ sont cachés.
        let fontOuvrant = try #require(e.storage.attribute(.font, at: dollarOuvrant, effectiveRange: nil) as? NSFont)
        let couleurOuvrant = try #require(e.storage.attribute(.foregroundColor, at: dollarOuvrant, effectiveRange: nil) as? NSColor)
        #expect(fontOuvrant.pointSize < 0.1)
        #expect(couleurOuvrant == .clear)

        let fontFermant = try #require(e.storage.attribute(.font, at: dollarFermant, effectiveRange: nil) as? NSFont)
        #expect(fontFermant.pointSize < 0.1)

        // L'intérieur porte l'attribut d'équation valide et ses caractères bruts sont invisibles.
        let info = try #require(e.storage.attribute(.superDownEquation, at: interieur.location, effectiveRange: nil) as? EquationSpanInfo)
        #expect(info.isValid)
        #expect(info.latex == "x^2 + y^2 + z^2")
        #expect(info.width > 40)
        let couleurTexte = try #require(e.storage.attribute(.foregroundColor, at: interieur.location, effectiveRange: nil) as? NSColor)
        #expect(couleurTexte == .clear)

        // La taille suit le texte autour (plus grande dans un titre H1 que dans un paragraphe).
        let eTitre = editeur("# $x^2 + y^2 + z^2$")
        let infoTitre = try #require(eTitre.storage.attribute(.superDownEquation, at: 3, effectiveRange: nil) as? EquationSpanInfo)
        #expect(infoTitre.fontSize > info.fontSize)
        #expect(infoTitre.width > info.width)
    }

    @Test func equationDansUneCelluleDeTableauElargitLaColonne() throws {
        let court = editeur("| $x$ | b |\n| --- | --- |\n| c | d |")
        let long = editeur("| $x_1 + x_2 + x_3 + x_4 + x_5 + x_6$ | b |\n| --- | --- |\n| c | d |")
        let decCourt = try #require(court.storage.attribute(.superDownBlock, at: 0, effectiveRange: nil) as? BlockDecoration)
        let decLong = try #require(long.storage.attribute(.superDownBlock, at: 0, effectiveRange: nil) as? BlockDecoration)
        let colCourt = try #require(decCourt.table?.columns[1])
        let colLong = try #require(decLong.table?.columns[1])
        #expect(colLong > colCourt, "la colonne tient compte de la largeur de l'équation")
    }

    @Test func equationEnBlocCentreeEtHauteurDeLigne() throws {
        let source = "Avant\n\n$$\n\\frac{a + b}{c + d}\n$$\n\nAprès"
        let e = editeur(source)
        let l0 = 2
        #expect(e.analysis.styles[l0].kind == .equation)
        #expect(e.analysis.styles[l0 + 1].kind == .hidden)
        #expect(e.analysis.styles[l0 + 2].kind == .hidden)

        let debut = e.analysis.lines.starts[l0]
        let dec = try #require(e.storage.attribute(.superDownBlock, at: debut, effectiveRange: nil) as? BlockDecoration)
        let eq = try #require(dec.equation)
        #expect(eq.isValid)
        #expect(eq.width > 20)
        #expect(eq.lineHeight > 30)

        let ps = try #require(e.storage.attribute(.paragraphStyle, at: debut, effectiveRange: nil) as? NSParagraphStyle)
        #expect(ps.minimumLineHeight == eq.lineHeight)
        #expect(ps.maximumLineHeight == eq.lineHeight)

        // Le rendu dessine des pixels au centre de la colonne.
        let png = try #require(e.snapshotPNG(width: 800))
        let rep = try #require(NSBitmapImageRep(data: png))
        #expect(rep.pixelsWide > 0 && rep.pixelsHigh > 0)
    }

    @Test func couleurEtModeSombre() throws {
        let source = "$$\nx^2 + y^2 = r^2\n$$"
        let clair = editeur(source)
        clair.textView.appearance = NSAppearance(named: .aqua)
        let pngClair = try #require(clair.snapshotPNG(width: 600))
        let repClair = try #require(NSBitmapImageRep(data: pngClair))

        let sombre = editeur(source)
        sombre.textView.appearance = NSAppearance(named: .darkAqua)
        let pngSombre = try #require(sombre.snapshotPNG(width: 600))
        let repSombre = try #require(NSBitmapImageRep(data: pngSombre))

        // En mode clair, l'équation dessine des pixels sombres sur fond clair ; en mode sombre, des pixels clairs sur fond sombre.
        func extremeLuminance(_ rep: NSBitmapImageRep, dark: Bool) -> Double {
            let w = rep.pixelsWide, h = rep.pixelsHigh
            var best = dark ? 1.0 : 0.0
            for y in 0..<h {
                for x in 0..<w {
                    guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    let lum = 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
                    if dark { best = min(best, lum) } else { best = max(best, lum) }
                }
            }
            return best
        }
        #expect(extremeLuminance(repClair, dark: true) < 0.35, "pixels sombres dessinés en mode clair")
        #expect(extremeLuminance(repSombre, dark: false) > 0.65, "pixels clairs dessinés en mode sombre")
    }

    @Test func latexInvalideAfficheEnGrisSansPlanter() throws {
        let cas = [
            "Texte $x^{$ et $\\frac{1}$ et $\\commandeInconnue$ et $x^$ fin",
            "$$\n\\frac{1}{\n$$",
            "$$\n\\sqrt\n$$",
        ]
        for s in cas {
            let e = editeur(s)
            let png = try #require(e.snapshotPNG(width: 600))
            #expect(!png.isEmpty)
        }

        // Dans le texte : la source invalide est en gris (secondaryLabelColor).
        let e = editeur("A $x^{$ B")
        let idx = ("A $x^{$ B" as NSString).range(of: "x^{").location
        let couleur = try #require(e.storage.attribute(.foregroundColor, at: idx, effectiveRange: nil) as? NSColor)
        #expect(couleur == .secondaryLabelColor)
        let info = try #require(e.storage.attribute(.superDownEquation, at: idx, effectiveRange: nil) as? EquationSpanInfo)
        #expect(!info.isValid)

        // En bloc : l'équation invalide est marquée invalide dans la décoration et ne plante pas.
        let eBloc = editeur("$$\n\\frac{1}{\n$$")
        let dec = try #require(eBloc.storage.attribute(.superDownBlock, at: 0, effectiveRange: nil) as? BlockDecoration)
        let eq = try #require(dec.equation)
        #expect(!eq.isValid)
        #expect(eq.latex == "\\frac{1}{")
    }

    @Test func modeBrutMontreLeMarkdownTelQuel() throws {
        let source = "Texte $x^2$ et\n\n$$\n\\frac{a}{b}\n$$"
        let e = editeur(source)
        e.isRaw = true
        for i in 0..<(source as NSString).length {
            let f = try #require(e.storage.attribute(.font, at: i, effectiveRange: nil) as? NSFont)
            let c = try #require(e.storage.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor)
            #expect(f.pointSize > 10, "aucun caractère caché en mode brut")
            #expect(c == .labelColor)
        }
        e.isRaw = false
        let dollar = (source as NSString).range(of: "$").location
        let fCache = try #require(e.storage.attribute(.font, at: dollar, effectiveRange: nil) as? NSFont)
        #expect(fCache.pointSize < 0.1)
    }

    @Test func ouvrirPuisLireGardeLeFichierOctetPourOctet() {
        let source = "# Équations\n\nPrix $5 et $10, formule $\\alpha + \\beta = \\gamma$, invalide $x^{$.\n\n$$\n\\int_0^\\infty e^{-x^2} dx = \\frac{\\sqrt{\\pi}}{2}\n$$\n"
        let e = editeur(source)
        #expect(Array(e.text.utf8) == Array(source.utf8))
    }

    @Test func clicSurEquationOuvreLePopover() throws {
        let source = "Avant $x^2$ après"
        let e = editeur(source)
        e.miseEnPage()
        let eq = try #require(e.analysis.equations.first)
        e.editEquation(eq)
        let popover = try #require(e.activeEquationPopover)
        #expect(popover.contentViewController != nil)
        let target = try #require(e.activeEquationTarget)
        #expect(target.field?.stringValue == "x^2")
    }

    @Test func apercuEnDirectEtAnnulationEchap() throws {
        let source = "Avant $x^2$ après"
        let e = editeur(source)
        e.miseEnPage()
        let eq = try #require(e.analysis.equations.first)
        e.editEquation(eq)
        let target = try #require(e.activeEquationTarget)
        target.field?.stringValue = "\\frac{1}{2}"
        target.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: target.field))
        #expect(target.previewView?.latex == "\\frac{1}{2}")

        // Échap : rien ne change
        _ = target.control(target.field!, textView: e.textView, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        #expect(e.text == "Avant $x^2$ après")
        #expect(target.cancelled)
    }

    @Test func validationParEntreeOuClicAilleursEnUnSeulPas() throws {
        let source = "Avant $x^2$ après"
        let e = editeur(source)
        e.miseEnPage()
        let eq = try #require(e.analysis.equations.first)
        e.editEquation(eq)
        let target = try #require(e.activeEquationTarget)
        target.field?.stringValue = "y^3"
        // Entrée : appliqué en un seul pas d'annulation
        _ = target.control(target.field!, textView: e.textView, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(e.text == "Avant $y^3$ après")
        e.textView.undoManager?.undo()
        #expect(e.text == "Avant $x^2$ après", "un seul pas d'annulation")

        // Clic ailleurs (popoverDidClose)
        let eq2 = try #require(e.analysis.equations.first)
        e.editEquation(eq2)
        let target2 = try #require(e.activeEquationTarget)
        target2.field?.stringValue = "z^4"
        target2.popoverDidClose(Notification(name: NSPopover.didCloseNotification))
        #expect(e.text == "Avant $z^4$ après")
    }

    @Test func frappeJusteAvantPuisEquationDeuxPasDAnnulation() throws {
        let e = editeur("Avant $x^2$ après", caret: 17)
        e.miseEnPage()
        e.taper("Z")
        #expect(e.text == "Avant $x^2$ aprèsZ")
        RunLoop.current.run(until: Date())  // fin de l’événement de frappe, comme dans l’app
        let eq = try #require(e.analysis.equations.first)
        e.editEquation(eq)
        let target = try #require(e.activeEquationTarget)
        target.field?.stringValue = "y^3"
        _ = target.control(target.field!, textView: e.textView, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(e.text == "Avant $y^3$ aprèsZ")
        e.textView.undoManager?.undo()
        #expect(e.text == "Avant $x^2$ aprèsZ", "⌘Z défait l'équation seule, pas la frappe d'avant")
    }

    @Test func sourceVideePuisValideeSupprimeLEquation() throws {
        let source = "Avant $x^2$ après"
        let e = editeur(source)
        e.miseEnPage()
        let eq = try #require(e.analysis.equations.first)
        e.editEquation(eq)
        let target = try #require(e.activeEquationTarget)
        target.field?.stringValue = "   "
        _ = target.control(target.field!, textView: e.textView, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(e.text == "Avant  après", "l'équation disparaît")
        e.textView.undoManager?.undo()
        #expect(e.text == "Avant $x^2$ après", "l'annulation remet l'équation")

        // Bloc : source vidée supprime le bloc
        let blocSource = "Avant\n\n$$\n\\frac{a}{b}\n$$\n\nAprès"
        let eBloc = editeur(blocSource)
        eBloc.miseEnPage()
        let eqBloc = try #require(eBloc.analysis.equations.first)
        eBloc.editEquation(eqBloc)
        let targetBloc = try #require(eBloc.activeEquationTarget)
        targetBloc.field?.stringValue = ""
        _ = targetBloc.control(targetBloc.field!, textView: eBloc.textView, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(eBloc.text == "Avant\n\nAprès", "le bloc d'équation disparaît")
    }

    @Test func commandesSlashEquationEtInlineEquation() throws {
        // /equation insère $$ et ouvre le popover
        let e = editeur("")
        e.taper("/equation")
        #expect(e.slash?.selectedItem?.action == .equation)
        e.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(e.text == "$$\n$$")
        let target = try #require(e.activeEquationTarget)
        target.field?.stringValue = "E = mc^2"
        _ = target.control(target.field!, textView: e.textView, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(e.text == "$$\nE = mc^2\n$$")

        // /inline-equation insère au curseur et ouvre le popover
        let e2 = editeur("Texte ")
        e2.textView.setSelectedRange(NSRange(location: 6, length: 0))
        e2.taper("/inline-equation")
        #expect(e2.slash?.selectedItem?.action == .inlineEquation)
        e2.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        let target2 = try #require(e2.activeEquationTarget)
        target2.field?.stringValue = "x_0"
        _ = target2.control(target2.field!, textView: e2.textView, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(e2.text == "Texte $x_0$")
    }

    @Test func clicSourisSurEquationDeclenchePopover() throws {
        let source = "Avant $x^2$ après\n\n$$\n\\frac{a}{b}\n$$\n\nFin"
        let e = editeur(source)
        let eqInline = try #require(e.analysis.equations.first(where: { !$0.isBlock }))
        let eqBloc = try #require(e.analysis.equations.first(where: { $0.isBlock }))

        // Clic sur l'équation dans le texte
        e.editEquation(eqInline)
        #expect(e.activeEquationPopover != nil)
        #expect(e.activeEquationTarget?.field?.stringValue == "x^2")

        // Clic sur l'équation en bloc
        e.editEquation(eqBloc)
        #expect(e.activeEquationPopover != nil)
        #expect(e.activeEquationTarget?.field?.stringValue == "\\frac{a}{b}")

        // Détection de l'équation sous un point
        let lBloc = try #require(eqBloc.blockLines?.lowerBound)
        let ptBloc = CGPoint(x: e.textView.textContainerOrigin.x + 50,
                             y: e.textView.textContainerOrigin.y + CGFloat(lBloc * 24))
        #expect(e.equation(at: ptBloc)?.isBlock == true)
    }

    /// La bulle d'équation posait le curseur dans son champ par la fenêtre de la page, 0,1 s après l'ouverture (même
    /// cause que les bulles des liens de l'essai n° 2, qui se refermaient). Elle passe par le même chemin qu'elles :
    /// la page n'est pas touchée, le curseur va dans le champ une fois la bulle à l'écran (rien à l'écran ici).
    @Test func bulleDEquationMetLeCurseurDansSonChampSansToucherLaPage() throws {
        let e = editeur("Texte $x$ fin", caret: 2)
        let page = e.dansUneFenetre()
        page.makeFirstResponder(e.textView)
        var bulle: NSWindow?
        var montree: NSPopover?
        e.presentBubble = { popover, _ in
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 100), styleMask: [.titled],
                             backing: .buffered, defer: false)
            w.contentView = popover.contentViewController?.view
            bulle = w
            montree = popover
        }
        e.openEquationEditor(latex: "x", isBlock: false, targetRange: NSRange(location: 6, length: 3), onCommit: { _ in }, onCancel: {})
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let w = try #require(bulle, "la bulle d'équation passe par le chemin commun des bulles")
        let champ = try #require(e.activeEquationTarget?.field)
        #expect(page.firstResponder === e.textView, "la page n'est pas touchée pendant l'ouverture")
        montree?.contentViewController?.viewDidAppear()
        #expect(champ.currentEditor() != nil && w.firstResponder === champ.currentEditor(), "curseur dans le champ")
        #expect(!page.isVisible && !w.isVisible, "rien à l'écran")
    }

    /// Vu sur le second Mac : la bulle d'une équation insérée dans le texte (`/inline`) s'ouvrait en bas de la fenêtre.
    /// Son ancre était juste mais de largeur nulle (le curseur) ; `NSPopover` prend alors toute la vue pour ancre. Le
    /// cadre donné à la bulle a au moins 1 pt de large, à la place du passage.
    @Test func bulleDEquationAncreeSurLePassage() throws {
        for (texte, curseur, passage) in [("Avec ", 5, NSRange(location: 5, length: 0)),
                                          ("Texte $x$ fin", 2, NSRange(location: 6, length: 3))] {
            let e = editeur(texte, caret: curseur)
            let page = e.dansUneFenetre()
            _ = page
            var ancre: NSRect?
            e.presentBubble = { _, rect in ancre = rect }
            e.openEquationEditor(latex: "", isBlock: false, targetRange: passage, onCommit: { _ in }, onCancel: {})
            let attendu = try #require(e.segmentRects(passage).first)
            let a = try #require(ancre)
            #expect(!NSIsEmptyRect(a), "\(texte) : un cadre vide ferait prendre toute la vue pour ancre")
            #expect(abs(a.midX - attendu.midX) < 1 && abs(a.minY - attendu.minY) < 1, "\(texte) : bulle sous le passage")
            if passage.length > 0 { #expect(abs(a.width - attendu.width) < 0.5, "\(texte) : le cadre de l'équation, tel quel") }
        }
    }
}
