import AppKit
import PDFKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Impression et export en PDF (audit MD-7, Q109) : le PDF est produit hors écran par la même opération que File ›
/// Export as PDF… (`EditorController.printOperation`, travail « enregistrer » vers un fichier), puis relu par PDFKit.
/// Les rendus PNG vont dans `build.noindex/banc/impression-pdf/`.
@MainActor @Suite(.serialized) struct ImpressionTests {
    /// Un document varié : titres, gras, liste, tâches, citation, tableau, code, équations, séparateur, image locale.
    static let documentVarie = """
    # Titre principal

    Un paragraphe avec du **gras**, de l'*italique*, du `code` et un [lien](https://example.com).

    ## Listes

    - Premier point
    - Second point
      - Sous-point

    1. Un
    2. Deux

    - [ ] Tâche à faire
    - [x] Tâche faite

    > Une citation assez longue pour voir la barre à gauche du texte cité.

    | Nom | Valeur |
    |-----|-------:|
    | Alpha | 1 |
    | Beta | 22 |

    ```swift
    let x = 42 // réponse
    print("Bonjour")
    ```

    Une équation $E = mc^2$ dans la phrase.

    $$
    \\int_0^1 x^2 \\, dx = \\frac{1}{3}
    $$

    ---

    ![](Page/rouge.png)

    Fin du document.
    """

    static var dossierRendus: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("build.noindex/banc/impression-pdf")
    }

    /// Une page A4, marges de 72 pt (comme Page Setup… le donnerait).
    func miseEnPage(marge: CGFloat = 72) -> NSPrintInfo {
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 595, height: 842)
        info.topMargin = marge
        info.bottomMargin = marge
        info.leftMargin = marge
        info.rightMargin = marge
        return info
    }

    /// Le PDF de la page, écrit comme File › Export as PDF… l'écrit, puis relu.
    func pdf(_ e: EditorController, info: NSPrintInfo? = nil) throws -> PDFDocument {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-impression-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let info = (info ?? miseEnPage()).copy() as! NSPrintInfo
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        let op = e.printOperation(printInfo: info, title: "Page")
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        #expect(op.run())
        let data = try Data(contentsOf: url)
        return try #require(PDFDocument(data: data))
    }

    /// Une page du PDF en image (fond blanc, comme le papier), 1 pixel par point.
    func image(_ page: PDFPage) -> NSBitmapImageRep {
        let box = page.bounds(for: .mediaBox)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(box.width), pixelsHigh: Int(box.height),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = ctx
        ctx.cgContext.setFillColor(.white)
        ctx.cgContext.fill(CGRect(origin: .zero, size: box.size))
        page.draw(with: .mediaBox, to: ctx.cgContext)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// Les pixels foncés (texte) et la clarté moyenne d'une image.
    func clarte(_ rep: NSBitmapImageRep) -> (fonces: Int, rouges: Int, moyenne: Double) {
        var fonces = 0, rouges = 0
        var somme = 0.0
        for y in stride(from: 0, to: rep.pixelsHigh, by: 1) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 1) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let l = 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
                somme += l
                if l < 0.35 { fonces += 1 }
                if c.redComponent > 0.9, c.greenComponent < 0.15, c.blueComponent < 0.15 { rouges += 1 }
            }
        }
        return (fonces, rouges, somme / Double(rep.pixelsWide * rep.pixelsHigh))
    }

    func enregistrer(_ rep: NSBitmapImageRep, _ nom: String) throws {
        try FileManager.default.createDirectory(at: Self.dossierRendus, withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])?.write(to: Self.dossierRendus.appendingPathComponent(nom))
    }

    /// L'éditeur de la page variée, dans l'apparence donnée (sombre : le Mac en mode sombre).
    func editeurVarie(_ p: PageAvecImages, apparence: NSAppearance.Name) throws -> EditorController {
        try p.image("Page/rouge.png", 300, 120)
        let e = p.editeur(Self.documentVarie)
        e.textView.appearance = NSAppearance(named: apparence)
        e.finishStyling()
        return e
    }

    // MARK: Coupure des pages

    @Test func uneLigneQuiDepasseCommenceLaPageSuivante() {
        // Lignes de 20 pt séparées de 4 pt ; page de 100 pt : la 5e ligne (96 à 116) passe sur la page suivante.
        let lignes = (0..<12).map { i -> ClosedRange<CGFloat> in CGFloat(i * 24)...CGFloat(i * 24 + 20) }
        let hauts = PrintPagination.pageTops(lines: lignes, pageHeight: 100)
        #expect(hauts == [0, 96, 192])
        for haut in hauts.dropFirst() {
            #expect(!lignes.contains { $0.lowerBound < haut && $0.upperBound > haut })
        }
    }

    @Test func uneLigneTropHauteEstCoupeeAuBasDeLaPage() {
        let hauts = PrintPagination.pageTops(lines: [0...10, 20...270, 280...290], pageHeight: 100)
        // L'image de 250 pt commence une page, puis est coupée toutes les 100 pt ; la ligne d'après suit.
        #expect(hauts == [0, 20, 120, 220])
    }

    // MARK: PDF

    @Test func pdfSansSymbolesMarkdownEtSansLigneCoupee() throws {
        let p = try PageAvecImages()
        let e = try editeurVarie(p, apparence: .aqua)
        let doc = try pdf(e)
        let texte = try #require(doc.string)
        for attendu in ["Titre principal", "gras", "italique", "Premier point", "Tâche à faire", "citation", "Alpha", "Beta",
                        "Bonjour", "Fin du document."] {
            #expect(texte.contains(attendu), "« \(attendu) » manque")
        }
        for symbole in ["**", "# ", "- [ ]", "- [x]", "```", "|", "](https", "$", "![]", "\u{2060}", "\u{200B}"] {
            #expect(!texte.contains(symbole), "« \(symbole) » est imprimé")
        }
        // Les pages ne coupent aucune ligne.
        let vue = e.makePrintView(printInfo: miseEnPage())
        for haut in vue.pageTops.dropFirst() {
            #expect(!vue.lineBoxes.contains { $0.lowerBound + 0.5 < haut && $0.upperBound > haut + 0.5 })
        }
        // L'image locale est imprimée (pixels rouges), le texte aussi.
        var rouges = 0
        for i in 0..<doc.pageCount {
            let rep = image(try #require(doc.page(at: i)))
            rouges += clarte(rep).rouges
            try enregistrer(rep, "page\(i + 1)-clair.png")
        }
        #expect(rouges > 300 * 120 / 2)
    }

    @Test func modeSombreImprimeEnClair() throws {
        let p = try PageAvecImages()
        let e = try editeurVarie(p, apparence: .darkAqua)
        let doc = try pdf(e)
        let rep = image(try #require(doc.page(at: 0)))
        try enregistrer(rep, "page1-mac-en-sombre.png")
        let c = clarte(rep)
        // Papier blanc, texte foncé : en sombre, le texte serait blanc sur blanc (aucun pixel foncé).
        #expect(c.moyenne > 0.9)
        #expect(c.fonces > 2_000)
        // L'éditeur à l'écran garde son apparence.
        #expect(e.textView.appearance?.name == .darkAqua)
    }

    @Test func plusieursPagesSelonLesMarges() throws {
        let texte = (1...120).map { "Paragraphe numéro \($0) avec un peu de texte pour remplir la ligne." }.joined(separator: "\n\n")
        let e = editeur(texte)
        e.finishStyling()
        let larges = try pdf(e, info: miseEnPage(marge: 36))
        let etroites = try pdf(e, info: miseEnPage(marge: 144))
        #expect(larges.pageCount >= 3)
        #expect(etroites.pageCount > larges.pageCount)
        // Chaque page fait la taille du papier choisi.
        let papier = miseEnPage().paperSize
        let taille = try #require(larges.page(at: 0)?.bounds(for: .mediaBox).size)
        #expect(abs(taille.width - papier.width) < 1 && abs(taille.height - papier.height) < 1)
        let vue = e.makePrintView(printInfo: miseEnPage(marge: 144))
        #expect(abs(vue.bounds.width - (papier.width - 288)) < 1)
        // Le dernier paragraphe est sur la dernière page.
        #expect(etroites.page(at: etroites.pageCount - 1)?.string?.contains("numéro 120") == true)
    }

    @Test func toutEstMisEnFormeMemeEnCoursDeMiseEnFormeParMorceaux() throws {
        // Plus de 2 000 lignes : à l'écran, seule la partie visible est mise en forme tout de suite.
        let texte = (1...1_200).map { "Ligne **\($0)** en gras" }.joined(separator: "\n\n")
        let e = EditorController(text: "")
        e.styleTuning = StyleTuning(lazyThreshold: 5, chunkLines: 6, sliceBudget: 0, visibleBefore: 2, visibleAfter: 6)
        e.replaceAll(with: texte + "\n\n# Dernier titre")
        #expect(e.isStylingPending)
        // La copie à imprimer est toute en forme dès sa création (sans attendre la boucle d'évènements).
        let vue = e.makePrintView(printInfo: miseEnPage())
        #expect(!vue.copy.isStylingPending)
        #expect(!vue.copy.storage.string.contains("**"))
        let doc = try pdf(e)
        let fin = try #require(doc.page(at: doc.pageCount - 1)?.string)
        #expect(fin.contains("Dernier titre"))
        #expect(!fin.contains("**"))
        #expect(!fin.contains("# Dernier"))
        // La page à l'écran n'a pas été mise en forme d'un coup par l'impression.
        #expect(e.isStylingPending)
    }

    /// L'abscisse et l'ordonnée du caractère `i` dans la mise en page.
    func position(_ e: EditorController, _ i: Int) throws -> CGPoint {
        let lm = try #require(e.textView.textLayoutManager)
        let cs = try #require(lm.textContentManager as? NSTextContentStorage)
        let loc = try #require(cs.location(cs.documentRange.location, offsetBy: i))
        lm.ensureLayout(for: lm.documentRange)
        var frame = CGRect.null
        lm.enumerateTextSegments(in: NSTextRange(location: loc), type: .standard) { _, f, _, _ in
            frame = f
            return false
        }
        return frame.origin
    }

    @Test func remplacerLesSymbolesCachesNeDeplaceRien() throws {
        let texte = "| Nom | Valeur |\n|-----|-------:|\n| Alpha | 1 |\n| Beta | 22 |\n\nUne équation $E = mc^2$ dans **la** phrase."
        let e = editeur(texte)
        e.textView.setFrameSize(NSSize(width: 700, height: 600))
        e.finishStyling()
        let ns = texte as NSString
        let reperes = ["Valeur", "Alpha", "1 |", "22", "dans", "la**", "phrase"].map { ns.range(of: $0).location }
        let avant = try reperes.map { try position(e, $0) }
        e.removeHiddenGlyphs()
        #expect(e.storage.length == ns.length)
        #expect(!e.storage.string.contains("|"))
        #expect(!e.storage.string.contains("**"))
        let apres = try reperes.map { try position(e, $0) }
        for (a, b) in zip(avant, apres) {
            #expect(abs(a.x - b.x) < 0.5 && abs(a.y - b.y) < 0.5, "\(a) → \(b)")
        }
    }

    @Test func laPageOuverteNeChangePas() throws {
        let p = try PageAvecImages()
        let e = try editeurVarie(p, apparence: .aqua)
        e.textView.setSelectedRange(NSRange(location: 5, length: 7))
        let avant = e.text
        let attributs = NSAttributedString(attributedString: e.storage)
        _ = try pdf(e)
        #expect(e.text == avant)
        #expect(e.storage.isEqual(to: attributs))
        #expect(e.textView.selectedRange() == NSRange(location: 5, length: 7))
        // La copie imprimée n'a ni sélection ni curseur.
        let vue = e.makePrintView(printInfo: miseEnPage())
        #expect(vue.copy.textView.textLayoutManager?.textSelections.isEmpty == true)
    }
}

/// Le temps d'impression d'un gros document (2 Mo, motif S9 de l'audit), à la demande :
/// `SUPERDOWN_PERF=1 swift test --package-path Packages/SuperDownKit -c release --filter ImpressionMesureTests`
@MainActor @Suite(.serialized) struct ImpressionMesureTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SUPERDOWN_PERF"] == "1"))
    func grosDocument() throws {
        let e = EditorController(text: "")
        e.replaceAll(with: OuvertureRapideTests.texte())
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 595, height: 842)
        let t0 = Date()
        let vue = e.makePrintView(printInfo: info)
        let copie = Date().timeIntervalSince(t0)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-gros-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let op = NSPrintOperation.pdfOperation(with: vue, inside: vue.bounds, toPath: url.path, printInfo: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        let t1 = Date()
        #expect(op.run())
        let ecriture = Date().timeIntervalSince(t1)
        print("IMPRESSION gros document : copie mise en forme et en page \(copie) s, PDF \(ecriture) s, \(vue.pageTops.count) pages")
    }
}
