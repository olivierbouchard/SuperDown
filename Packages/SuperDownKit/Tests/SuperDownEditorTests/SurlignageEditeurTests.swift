import AppKit
import PDFKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Q152 (5/11) dans l'éditeur : `==texte==` sur un fond jaune doux (clair et sombre), symboles cachés ; Format ›
/// Highlight (⇧⌘H) ajoute ou retire les `==` ; taper `==mot==` le reconnaît ; le fichier ne change que là où on agit ;
/// impression, export PDF et aperçu Quick Look gardent le fond jaune. Rendus avec `SUPERDOWN_RENDUS=1` dans
/// `build.noindex/banc/surlignage/`.
@MainActor @Suite(.serialized) struct SurlignageEditeurTests {
    static let dossierRendus = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../../build.noindex/banc/surlignage").standardizedFileURL

    func fond(_ e: EditorController, _ i: Int) -> NSColor? {
        e.textView.textStorage?.attribute(.backgroundColor, at: i, effectiveRange: nil) as? NSColor
    }

    func surlignages(_ e: EditorController) -> [String] {
        e.analysis.spans.filter { $0.style == .highlight }.map { (e.text as NSString).substring(with: $0.range) }
    }

    // MARK: Affichage

    @Test func fondJauneSymbolesCachesOctetsInchanges() {
        let source = "Un ==mot surligné== et a == b.\r\n\r\n==`code` dedans==\r\n"
        let e = editeur(source)
        e.finishStyling()
        let s = source as NSString
        let mot = s.range(of: "mot surligné")
        #expect(fond(e, mot.location) == Styler.highlightColor)
        #expect(fond(e, mot.upperBound - 1) == Styler.highlightColor)
        // Les symboles : cachés (police minuscule, sans fond).
        for i in [mot.location - 2, mot.location - 1, mot.upperBound, mot.upperBound + 1] {
            #expect(e.analysis.hidden.isHidden(i))
            #expect((e.textView.textStorage?.attribute(.font, at: i, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 1)
            #expect(fond(e, i) == nil || fond(e, i) == NSColor.clear)
        }
        // `a == b` reste du texte, sans fond.
        let egal = s.range(of: "a == b")
        #expect(fond(e, egal.location + 2) == nil)
        #expect(!e.analysis.hidden.isHidden(egal.location + 2))
        // Le code dans un surlignage garde son propre fond.
        let code = s.range(of: "code")
        #expect(fond(e, code.location) == NSColor.quaternaryLabelColor)
        // Octet pour octet, même après un aller-retour par le mode brut ; en mode brut, ni fond ni symbole caché.
        #expect(Data(e.text.utf8) == Data(source.utf8))
        e.isRaw = true
        #expect(fond(e, mot.location) == nil)
        e.isRaw = false
        #expect(Data(e.text.utf8) == Data(source.utf8))
        #expect(fond(e, mot.location) == Styler.highlightColor)
    }

    @Test func surDeuxLignesPasDeFondSousLaFinDeLigne() {
        let e = editeur("==un\ndeux==")
        e.finishStyling()
        #expect(surlignages(e) == ["un\ndeux"])
        #expect(fond(e, 2) == Styler.highlightColor)
        #expect(fond(e, 4) == nil, "fin de ligne")
        #expect(fond(e, 5) == Styler.highlightColor)
    }

    /// Le texte reste lisible sur le fond, en clair comme en sombre (WCAG AA : 4,5:1 au moins), et le fond se
    /// distingue de la page.
    @Test func lisibleEnClairEtEnSombre() {
        func luminance(_ c: NSColor) -> CGFloat {
            let s = c.usingColorSpace(.sRGB)!
            func lin(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(s.redComponent) + 0.7152 * lin(s.greenComponent) + 0.0722 * lin(s.blueComponent)
        }
        func sur(_ c: NSColor, _ fond: NSColor) -> NSColor {
            let a = c.usingColorSpace(.sRGB)!
            let b = fond.usingColorSpace(.sRGB)!
            let k = a.alphaComponent
            return NSColor(srgbRed: a.redComponent * k + b.redComponent * (1 - k), green: a.greenComponent * k + b.greenComponent * (1 - k),
                           blue: a.blueComponent * k + b.blueComponent * (1 - k), alpha: 1)
        }
        func contraste(_ a: NSColor, _ b: NSColor) -> CGFloat {
            let (x, y) = (luminance(a), luminance(b))
            return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }
        for nom in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: nom)!.performAsCurrentDrawingAppearance {
                let jaune = Styler.highlightColor.usingColorSpace(.sRGB)!
                let page = EditorTheme.pageBackground.usingColorSpace(.sRGB)!
                let texte = sur(NSColor.labelColor, jaune)
                #expect(contraste(texte, jaune) >= 4.5, "\(nom.rawValue) : \(contraste(texte, jaune))")
                // Un jaune pâle est presque aussi lumineux que la page claire : c'est la teinte qui le distingue.
                let ecart = abs(jaune.redComponent - page.redComponent) + abs(jaune.greenComponent - page.greenComponent)
                    + abs(jaune.blueComponent - page.blueComponent)
                #expect(ecart >= 0.3, "\(nom.rawValue) : fond trop proche de la page (\(ecart))")
                // Un jaune : plus de rouge et de vert que de bleu.
                #expect(jaune.redComponent > jaune.blueComponent + 0.2 && jaune.greenComponent > jaune.blueComponent + 0.15)
            }
        }
    }

    // MARK: Saisie

    @Test func formatHighlightAjouteEtRetire() {
        let e = editeur("Un mot ici\r\nsuite")
        let undo = UndoManager()
        undo.groupsByEvent = false
        e.undoManagerProvider = { undo }
        e.textView.setSelectedRange(NSRange(location: 3, length: 3))
        #expect(e.textView.validateMenuItem(NSMenuItem(title: "Highlight", action: #selector(MarkdownTextView.toggleHighlightMarkdown(_:)), keyEquivalent: "h")))
        undo.beginUndoGrouping()
        e.textView.toggleHighlightMarkdown(nil)
        undo.endUndoGrouping()
        #expect(e.text == "Un ==mot== ici\r\nsuite", "seul le passage change")
        #expect(surlignages(e) == ["mot"])
        #expect(e.textView.selectedRange() == NSRange(location: 5, length: 3), "la sélection reste sur le mot")
        undo.beginUndoGrouping()
        e.textView.toggleHighlightMarkdown(nil)
        undo.endUndoGrouping()
        #expect(e.text == "Un mot ici\r\nsuite")
        undo.undo()
        #expect(e.text == "Un ==mot== ici\r\nsuite")
        undo.undo()
        #expect(e.text == "Un mot ici\r\nsuite")
        // Mode brut et fichiers de code : grisé.
        e.isRaw = true
        #expect(!e.textView.validateMenuItem(NSMenuItem(title: "Highlight", action: #selector(MarkdownTextView.toggleHighlightMarkdown(_:)), keyEquivalent: "h")))
    }

    @Test func raccourciSansSelectionPuisFrappe() {
        let e = editeur("Un ")
        e.textView.setSelectedRange(NSRange(location: 3, length: 0))
        e.textView.toggleHighlightMarkdown(nil)
        for c in "mot" { e.textView.insertText(String(c), replacementRange: e.textView.selectedRange()) }
        #expect(e.text == "Un ==mot==")
        #expect(surlignages(e) == ["mot"])
        // Un `=` tapé dans un surlignage vide ne casse pas ses symboles.
        let f = editeur("")
        f.textView.toggleHighlightMarkdown(nil)
        f.textView.insertText("=", replacementRange: f.textView.selectedRange())
        #expect(surlignages(f) == ["\\="])
    }

    @Test func taperLeSurlignageLeReconnait() {
        let e = editeur("")
        for c in "Un ==mot==" { e.textView.insertText(String(c), replacementRange: e.textView.selectedRange()) }
        #expect(e.text == "Un ==mot==")
        #expect(surlignages(e) == ["mot"])
        // Les deux étapes du raccourci (⌘Z laisse les symboles en texte) sont testées dans le Core
        // (`SurlignageTests.frappeDuRaccourci`) : sans boucle d'événements, l'éditeur les met dans le même groupe.
        // En prose, rien n'est protégé.
        let f = editeur("")
        for c in "si a == b et c == d" { f.textView.insertText(String(c), replacementRange: f.textView.selectedRange()) }
        #expect(f.text == "si a == b et c == d")
    }

    // MARK: Rendus

    func rendu(_ e: EditorController, apparence: NSAppearance.Name) throws -> NSBitmapImageRep {
        e.finishStyling()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 420), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: apparence)
        window.contentView = e.scrollView
        defer { window.contentView = nil }
        e.scrollView.frame = NSRect(x: 0, y: 0, width: 760, height: 420)
        let lm = try #require(e.textView.textLayoutManager)
        lm.ensureLayout(for: lm.documentRange)
        e.textView.layoutSubtreeIfNeeded()
        lm.textViewportLayoutController.layoutViewport()
        let r = e.textView.visibleRect
        let rep = try #require(e.textView.bitmapImageRepForCachingDisplay(in: r))
        e.textView.effectiveAppearance.performAsCurrentDrawingAppearance { e.textView.cacheDisplay(in: r, to: rep) }
        rep.size = r.size
        return rep
    }

    /// Les pixels de la couleur du surlignage (à quelques unités près) dans une image.
    func pixelsJaunes(_ rep: NSBitmapImageRep, sombre: Bool) -> Int {
        var cible: NSColor!
        NSAppearance(named: sombre ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            // Comparée dans l'espace de couleur de l'image (celui de l'écran pour un rendu de la vue).
            cible = Styler.highlightColor.usingColorSpace(rep.colorSpace)!
        }
        var n = 0
        for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                guard let c = rep.colorAt(x: x, y: y) else { continue }
                if abs(c.redComponent - cible.redComponent) < 0.03, abs(c.greenComponent - cible.greenComponent) < 0.03,
                   abs(c.blueComponent - cible.blueComponent) < 0.03 { n += 1 }
            }
        }
        return n
    }

    func enregistrer(_ rep: NSBitmapImageRep, _ nom: String) throws {
        guard ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS"] == "1" else { return }
        try FileManager.default.createDirectory(at: Self.dossierRendus, withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])?.write(to: Self.dossierRendus.appendingPathComponent(nom))
    }

    static let texte = """
    # Le ==surligneur==

    Un passage ==important à retenir== dans une phrase, et ==**du gras**, *de l'italique*, `du code`, [un lien](https://exemple.fr)== dedans.

    - Dans une liste : ==à relire==
    > Dans une citation : ==cité==

    | Colonne | Note |
    | - | - |
    | ==cellule== | a == b reste du texte |

    Un ==paragraphe sur
    deux lignes== aussi.
    """

    @Test func renduClairEtSombre() throws {
        for nom in [NSAppearance.Name.aqua, .darkAqua] {
            let e = editeur(Self.texte)
            let rep = try rendu(e, apparence: nom)
            #expect(e.text == Self.texte)
            #expect(pixelsJaunes(rep, sombre: nom == .darkAqua) > 500, "\(nom.rawValue)")
            try enregistrer(rep, nom == .aqua ? "editeur-clair.png" : "editeur-sombre.png")
        }
        // Sans surlignage : aucun pixel jaune (le compte ne vient pas d'autre chose).
        let e = editeur(Self.texte.replacingOccurrences(of: "==", with: ""))
        #expect(pixelsJaunes(try rendu(e, apparence: .aqua), sombre: false) == 0)
    }

    /// Une page de PDF en image, 1 pixel par point, sur du blanc.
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

    @Test func exportPDFEtApercuQuickLook() throws {
        // Export PDF (comme File › Export as PDF…) : toujours clair, même si le Mac est en sombre.
        let e = editeur(Self.texte)
        e.textView.appearance = NSAppearance(named: .darkAqua)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-surlignage-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 595, height: 842)
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        let op = e.printOperation(printInfo: info, title: "Page")
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        #expect(op.run())
        let doc = try #require(PDFDocument(data: try Data(contentsOf: url)))
        let page = try #require(doc.page(at: 0))
        #expect(page.string?.contains("==important") == false, "symboles ni copiés ni cherchés")
        #expect(page.string?.contains("retenir==") == false)
        #expect(page.string?.contains("important à retenir") == true)
        let pdfClair = image(page)
        #expect(pixelsJaunes(pdfClair, sombre: false) > 300)
        try enregistrer(pdfClair, "pdf-export.png")
        #expect(e.text == Self.texte)

        // Aperçu Quick Look : en clair et en sombre comme le Mac.
        for sombre in [false, true] {
            let data = QuickLookPreview.pdf(text: Self.texte, documentURL: nil, dark: sombre, truncated: false)
            let ql = try #require(PDFDocument(data: data)?.page(at: 0))
            let rep = image(ql)
            #expect(pixelsJaunes(rep, sombre: sombre) > 300, "Quick Look \(sombre ? "sombre" : "clair")")
            try enregistrer(rep, sombre ? "quicklook-sombre.png" : "quicklook-clair.png")
        }
    }
}
