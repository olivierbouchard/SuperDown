import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Les encadrés (`> [!NOTE]`) dans l'éditeur : boîte colorée par type, icône et titre en tête, marqueur caché,
/// Entrée qui continue l'encadré, menu « / », texte gardé octet pour octet.
@MainActor @Suite struct EncadresEditeurTests {
    static let types: [(String, CalloutKind)] = [("NOTE", .note), ("TIP", .tip), ("IMPORTANT", .important),
                                                 ("WARNING", .warning), ("CAUTION", .caution)]

    func decoration(_ e: EditorController, ligne l: Int) -> BlockDecoration? {
        e.finishStyling()
        return e.storage.attribute(.superDownBlock, at: e.analysis.lines.starts[l], effectiveRange: nil) as? BlockDecoration
    }

    func paragraphe(_ e: EditorController, à p: Int) -> NSParagraphStyle? {
        e.storage.attribute(.paragraphStyle, at: p, effectiveRange: nil) as? NSParagraphStyle
    }

    // MARK: Attributs

    @Test func titreColoreEtDecaleMarqueurCache() throws {
        let s = "> [!WARNING] Attention\n> Corps"
        let e = editeur(s)
        let d = try #require(decoration(e, ligne: 0))
        #expect(d.style.callout == .warning && d.style.calloutFirst)
        let titre = (s as NSString).range(of: "Attention").location
        let corps = (s as NSString).range(of: "Corps").location
        let couleur = e.storage.attribute(.foregroundColor, at: titre, effectiveRange: nil) as? NSColor
        #expect(couleur == CalloutStyle.color(.warning), "le titre prend la couleur du type")
        #expect(e.storage.attribute(.foregroundColor, at: corps, effectiveRange: nil) as? NSColor == NSColor.labelColor)
        let gras = try #require(e.storage.attribute(.font, at: titre, effectiveRange: nil) as? NSFont)
        #expect(gras.fontDescriptor.symbolicTraits.contains(.bold), "titre en gras")
        // Le marqueur `[!WARNING]` est caché, comme les autres symboles.
        let marqueur = (s as NSString).range(of: "[!WARNING]").location
        #expect((e.storage.attribute(.font, at: marqueur, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 1)
        // La place de l'icône : le titre commence plus loin que le corps.
        let pt = try #require(paragraphe(e, à: titre))
        let pc = try #require(paragraphe(e, à: corps))
        #expect(pt.firstLineHeadIndent >= pc.firstLineHeadIndent + CalloutStyle.iconWidth)
        #expect(pc.tailIndent < 0, "le texte ne touche pas le bord droit de la boîte")
        // Un marge intérieure en haut (titre) et en bas (dernière ligne).
        #expect(pt.paragraphSpacingBefore >= CalloutStyle.padding)
        #expect(pc.paragraphSpacing >= CalloutStyle.padding)
    }

    @Test func citationNormaleSansEncadre() throws {
        let e = editeur("> Citation\n> suite")
        let d = try #require(decoration(e, ligne: 0))
        #expect(d.style.callout == nil)
        #expect(paragraphe(e, à: 2)?.tailIndent == 0)
    }

    @Test func couleursEtIconesDistinctesLisiblesEnClairEtEnSombre() {
        var vues = Set<String>()
        for (_, type) in Self.types {
            #expect(NSImage(systemSymbolName: CalloutStyle.symbol(type), accessibilityDescription: nil) != nil, "\(type)")
            vues.insert(CalloutStyle.symbol(type))
        }
        #expect(vues.count == 5)
        for nom in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: nom)!.performAsCurrentDrawingAppearance {
                var couleurs = Set<String>()
                for (_, type) in Self.types {
                    let fond = Contraste.sur(CalloutStyle.fill(type), EditorTheme.pageBackground)
                    let c = Contraste.ratio(CalloutStyle.color(type), fond)
                    #expect(c >= 4.5, "titre \(type) en \(nom.rawValue) : \(c)")
                    #expect(Contraste.ratio(.labelColor, fond) >= 7, "corps \(type) en \(nom.rawValue)")
                    couleurs.insert(CalloutStyle.color(type).usingColorSpace(.sRGB)!.description)
                }
                #expect(couleurs.count == 5, "une couleur par type en \(nom.rawValue)")
            }
        }
    }

    @Test func fondDePageCommeLeTheme() {
        for nom in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: nom)!.performAsCurrentDrawingAppearance {
                #expect(Contraste.distance(CalloutStyle.pageBackground, EditorTheme.pageBackground) < 0.001, "\(nom.rawValue)")
            }
        }
    }

    // MARK: Le fichier

    @Test func ouvertPuisEnregistreSansModificationIdentique() {
        for s in ["> [!NOTE]\n> Corps\n", "> [!warning] Titre **gras**\r\n> a\r\n\r\nFin", "> [!bidule]-\n> x\nsuite\n\n> [!TIP]"] {
            let e = editeur(s)
            e.finishStyling()
            #expect(Data(e.text.utf8) == Data(s.utf8), "\(s.debugDescription)")
        }
    }

    // MARK: Édition

    @Test func entreeContinueLEncadre() {
        let s = "> [!NOTE] Titre"
        let e = editeur(s, caret: (s as NSString).length)
        e.textView.insertNewline(nil)
        e.textView.insertText("abc", replacementRange: e.textView.selectedRange())
        e.textView.insertNewline(nil)
        #expect(e.text == "> [!NOTE] Titre\n> abc\n> ")
        e.textView.insertNewline(nil)
        #expect(e.text == "> [!NOTE] Titre\n> abc\n\n", "Entrée sur la dernière ligne vide sort de l'encadré")
        #expect(e.analysis.styles[3].callout == nil)
    }

    @Test func menuSlashInsereUnEncadre() {
        let e = editeur("abc\n\n/", caret: 6)
        e.openSlashMenu(at: 5)
        e.chooseSlashItem(SlashMenu.callout)
        #expect(e.text == "abc\n\n> [!NOTE]\n> ")
        #expect(e.textView.selectedRange().location == 17, "le curseur dans le corps")
        #expect(e.analysis.styles[2].callout == .note)
    }

    @Test func pasDeTexteFantomeSurLeTitreVide() {
        let s = "> [!NOTE]\n> x"
        let e = editeur(s, caret: 9)
        e.updatePlaceholder()
        #expect(e.placeholderLabel.isHidden, "le titre du type est dessiné à cet endroit")
    }

    // MARK: Rendu

    /// Les cinq types dessinés hors écran, en clair et en sombre : la boîte est peinte de la couleur du type à droite
    /// du titre (aucun texte à cet endroit). Avec `SUPERDOWN_RENDUS=1`, les images vont dans
    /// `build.noindex/banc/encadres/`.
    @Test func renduDesCinqTypes() throws {
        var s = "Avant l'encadré.\n\n"
        for (nom, _) in Self.types { s += "> [!\(nom)]\n> Le corps de l'encadré, avec du **gras** et un [lien](https://example.com).\n\n" }
        s += "> [!warning] Un titre écrit\n> Deux lignes\n> de corps.\n\n> Une citation normale.\n\nAprès."
        let dossier = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../build.noindex/banc/encadres").standardizedFileURL
        for nom in [NSAppearance.Name.aqua, .darkAqua] {
            let e = editeur(s)
            let (image, rep) = try rendu(e, apparence: nom)
            // La couleur peinte à droite du titre de chaque encadré.
            for (k, (_, type)) in Self.types.enumerated() {
                let l = 2 + 3 * k
                let y = try ligneY(e, ligne: l)
                let echelle = CGFloat(rep.pixelsWide) / rep.size.width
                // Les valeurs brutes : le bitmap est dessiné en sRGB mais étiqueté « calibrated RGB » (convertir avec
                // `colorAt` décalait de 0,02 en clair et 0,06 en sombre).
                var brut = [Int](repeating: 0, count: 4)
                rep.getPixel(&brut, atX: Int(600 * echelle), y: Int(y * echelle))
                let px = NSColor(srgbRed: CGFloat(brut[0]) / 255, green: CGFloat(brut[1]) / 255, blue: CGFloat(brut[2]) / 255, alpha: 1)
                let attendu = NSAppearance(named: nom)!.performAsCurrentDrawingAppearanceResult {
                    Contraste.sur(CalloutStyle.fill(type), EditorTheme.pageBackground)
                }
                #expect(Contraste.distance(px, attendu) < 0.02, "\(type) en \(nom.rawValue) : \(px) au lieu de \(attendu)")
            }
            if ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS"] == "1" {
                try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
                try image.write(to: dossier.appendingPathComponent(nom == .aqua ? "encadres-clair.png" : "encadres-sombre.png"))
            }
        }
    }

    /// Le milieu de la ligne `l`, en points de l'image (la zone de texte entière).
    func ligneY(_ e: EditorController, ligne l: Int) throws -> CGFloat {
        let lm = try #require(e.textView.textLayoutManager)
        let cs = try #require(lm.textContentManager as? NSTextContentStorage)
        let loc = try #require(cs.location(cs.documentRange.location, offsetBy: e.analysis.lines.starts[l]))
        let frag = try #require(lm.textLayoutFragment(for: loc))
        let line = try #require(frag.textLineFragments.first)
        return e.textView.textContainerOrigin.y + frag.layoutFragmentFrame.minY + line.typographicBounds.midY
    }

    func rendu(_ e: EditorController, apparence: NSAppearance.Name) throws -> (Data, NSBitmapImageRep) {
        e.finishStyling()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 1100), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: apparence)
        window.contentView = e.scrollView
        defer { window.contentView = nil }
        e.scrollView.frame = NSRect(x: 0, y: 0, width: 760, height: 1100)
        let lm = try #require(e.textView.textLayoutManager)
        lm.ensureLayout(for: lm.documentRange)
        e.textView.layoutSubtreeIfNeeded()
        lm.textViewportLayoutController.layoutViewport()
        let r = e.textView.visibleRect
        let rep = try #require(e.textView.bitmapImageRepForCachingDisplay(in: r))
        e.textView.effectiveAppearance.performAsCurrentDrawingAppearance { e.textView.cacheDisplay(in: r, to: rep) }
        rep.size = r.size
        return (try #require(rep.representation(using: .png, properties: [:])), rep)
    }

    // MARK: Petits bugs d'affichage

    @Test func titreSurLaLigneDeLaPuceDansLEditeur() throws {
        let s = "- # Titre\n* ## Sous-titre\n1. # Numéroté"
        let e = editeur(s)
        e.finishStyling()
        #expect(Data(e.text.utf8) == Data(s.utf8), "le fichier ne change pas")
        let ns = s as NSString
        for (mot, niveau) in [("Titre", 1), ("Sous-titre", 2), ("Numéroté", 1)] {
            let p = ns.range(of: mot).location
            let police = try #require(e.storage.attribute(.font, at: p, effectiveRange: nil) as? NSFont)
            #expect(police == e.theme.heading(niveau), "\(mot)")
            let dieses = p - (niveau + 1)
            #expect((e.storage.attribute(.font, at: dieses, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 1, "# caché avant \(mot)")
        }
        for nom in [NSAppearance.Name.aqua, .darkAqua] {
            let (_, rep) = try rendu(e, apparence: nom)
            let echelle = CGFloat(rep.pixelsWide) / rep.size.width
            let fond = NSAppearance(named: nom)!.performAsCurrentDrawingAppearanceResult {
                EditorTheme.pageBackground.usingColorSpace(.sRGB)!
            }
            for l in 0..<3 {
                let y = try Int((ligneY(e, ligne: l) * echelle).rounded())
                var puce = 0, texte = 0
                for dy in -24...24 {
                    for x in Int(48 * echelle)..<Int(74 * echelle) {
                        var b = [Int](repeating: 0, count: 4)
                        rep.getPixel(&b, atX: x, y: y + dy)
                        let px = NSColor(srgbRed: CGFloat(b[0]) / 255, green: CGFloat(b[1]) / 255, blue: CGFloat(b[2]) / 255, alpha: 1)
                        if Contraste.distance(px, fond) > 0.25 { puce += 1 }
                    }
                    for x in Int(76 * echelle)..<Int(260 * echelle) {
                        var b = [Int](repeating: 0, count: 4)
                        rep.getPixel(&b, atX: x, y: y + dy)
                        let px = NSColor(srgbRed: CGFloat(b[0]) / 255, green: CGFloat(b[1]) / 255, blue: CGFloat(b[2]) / 255, alpha: 1)
                        if Contraste.distance(px, fond) > 0.25 { texte += 1 }
                    }
                }
                #expect(puce > 5, "puce ou numéro visible ligne \(l) en \(nom.rawValue)")
                #expect(texte > 40, "texte du titre visible ligne \(l) en \(nom.rawValue)")
            }
        }
    }

    /// Marge basse (en points) entre le bas du texte et le bas de la boîte (encadré ou bloc de code) dans l'éditeur.
    func margeBasseEditeur(_ s: String, apparence: NSAppearance.Name = .aqua) throws -> CGFloat {
        let e = editeur(s)
        let (_, rep) = try rendu(e, apparence: apparence)
        let echelle = CGFloat(rep.pixelsWide) / rep.size.width
        let fond = NSAppearance(named: apparence)!.performAsCurrentDrawingAppearanceResult {
            EditorTheme.pageBackground.usingColorSpace(.sRGB)!
        }
        var boite = 0, basTexte = 0
        for y in 0..<Int(400 * echelle) {
            var b = [Int](repeating: 0, count: 4)
            rep.getPixel(&b, atX: Int(600 * echelle), y: y)
            let droite = NSColor(srgbRed: CGFloat(b[0]) / 255, green: CGFloat(b[1]) / 255, blue: CGFloat(b[2]) / 255, alpha: 1)
            if Contraste.distance(droite, fond) > 0.02 { boite = y }
            // À partir de x = 100 (après l'icône d'un encadré) : le texte de la ligne.
            for x in Int(100 * echelle)..<Int(320 * echelle) {
                rep.getPixel(&b, atX: x, y: y)
                let px = NSColor(srgbRed: CGFloat(b[0]) / 255, green: CGFloat(b[1]) / 255, blue: CGFloat(b[2]) / 255, alpha: 1)
                if Contraste.distance(px, fond) > 0.25 { basTexte = max(basTexte, y) }
            }
        }
        return CGFloat(boite - basTexte) / echelle
    }

    /// Marge basse (en pixels = points) entre le bas du texte et le bas de la boîte (ou grille) dans le PDF exporté / imprimé.
    func margeBassePDF(_ s: String, xBoite: Int = 450) throws -> Int {
        let imp = ImpressionTests()
        let e = editeur(s)
        e.finishStyling()
        let doc = try imp.pdf(e)
        let rep = imp.image(try #require(doc.page(at: 0)))
        var boite = 0, basTexte = 0
        for y in 0..<350 {
            if let c = rep.colorAt(x: xBoite, y: y)?.usingColorSpace(.deviceRGB),
               c.redComponent < 0.99 || c.greenComponent < 0.99 || c.blueComponent < 0.99 { boite = y }
            for x in 100..<320 {
                if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                   c.redComponent < 0.4, c.greenComponent < 0.4, c.blueComponent < 0.4 { basTexte = max(basTexte, y) }
            }
        }
        return boite - basTexte
    }

    @Test func margeBasseEnFinDeFichierSansRetourALaLigne() throws {
        // 1. Encadré en fin de fichier sans \n : même marge basse (~10 pt) qu'avec \n, dans l'éditeur (clair et sombre)
        // et à l'impression / export PDF ; le fichier ne change pas.
        let encadreSans = "> [!NOTE]\n> Un encadré."
        let encadreAvec = encadreSans + "\n"
        for nom in [NSAppearance.Name.aqua, .darkAqua] {
            let avec = try margeBasseEditeur(encadreAvec, apparence: nom)
            let sans = try margeBasseEditeur(encadreSans, apparence: nom)
            #expect(avec >= 8, "encadré avec \\n en \(nom.rawValue) : \(avec)")
            #expect(abs(sans - avec) <= 1, "encadré sans \\n en \(nom.rawValue) : \(sans) au lieu de \(avec)")
            let titreSeul = try margeBasseEditeur("> [!NOTE] Titre seul", apparence: nom)
            let titreSeulAvec = try margeBasseEditeur("> [!NOTE] Titre seul\n", apparence: nom)
            #expect(abs(titreSeul - titreSeulAvec) <= 1, "encadré d'une ligne sans \\n en \(nom.rawValue) : \(titreSeul) au lieu de \(titreSeulAvec)")
        }
        let pdfEncadreAvec = try margeBassePDF(encadreAvec)
        let pdfEncadreSans = try margeBassePDF(encadreSans)
        #expect(pdfEncadreAvec >= 8)
        #expect(abs(pdfEncadreSans - pdfEncadreAvec) <= 1, "PDF encadré sans \\n : \(pdfEncadreSans) au lieu de \(pdfEncadreAvec)")

        // 2. Bloc de code en fin de fichier sans \n (clôturé, non refermé, indenté) : même marge basse qu'avec \n.
        for code in ["```swift\nlet x = 1\n```", "```swift\nlet x = 1", "    let x = 1"] {
            let avec = try margeBasseEditeur(code + "\n")
            let sans = try margeBasseEditeur(code)
            #expect(avec >= 9, "code avec \\n (\(code.debugDescription)) : \(avec)")
            #expect(abs(sans - avec) <= 1, "code sans \\n (\(code.debugDescription)) : \(sans) au lieu de \(avec)")
            let pdfAvec = try margeBassePDF(code + "\n")
            let pdfSans = try margeBassePDF(code)
            #expect(pdfAvec >= 9)
            #expect(abs(pdfSans - pdfAvec) <= 1, "PDF code sans \\n (\(code.debugDescription)) : \(pdfSans) au lieu de \(pdfAvec)")
        }

        // 3. Tableau en fin de fichier : sans \n, `PrintPageView.contentHeight` gardait la hauteur sans `below` (62,6 pt
        // au lieu de 68,6 pt, coupant les 6 pt du bas) ; avec \n, `drawGrid` prenait la ligne vide fantôme après \n (27 pt
        // de marge basse au lieu de 7 pt).
        let tableau = "| Nom | Valeur |\n|---|---|\n| Alpha | 42 |"
        let eTabSans = editeur(tableau)
        eTabSans.finishStyling()
        #expect(Data(eTabSans.text.utf8) == Data(tableau.utf8))
        let vueSans = eTabSans.makePrintView(printInfo: ImpressionTests().miseEnPage())
        #expect(vueSans.contentHeight >= 68, "hauteur imprimée du tableau sans \\n : \(vueSans.contentHeight)")
        let pdfTabSans = try margeBassePDF(tableau, xBoite: 140)
        let pdfTabAvec = try margeBassePDF(tableau + "\n", xBoite: 140)
        #expect((6...9).contains(pdfTabAvec), "PDF tableau avec \\n : \(pdfTabAvec)")
        #expect(abs(pdfTabSans - pdfTabAvec) <= 1, "PDF tableau sans \\n : \(pdfTabSans) au lieu de \(pdfTabAvec)")
    }

    @Test func rendusPetitsBugs() throws {
        guard let mode = ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS_PETITS_BUGS"] else { return }
        let s = """
        - # Titre dans une liste
        * ## Sous-titre à puce
        1. # Titre numéroté

        | Nom | Valeur |
        |---|---|
        | Alpha | 42 |

            let codeIndente = 1

        > [!NOTE]
        > Un encadré en fin de fichier sans retour à la ligne.
        """
        let dossier = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../build.noindex/banc/petits-bugs").standardizedFileURL
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        for (nom, suffixe) in [(NSAppearance.Name.aqua, "clair"), (.darkAqua, "sombre")] {
            let e = editeur(s)
            let (_, rep) = try rendu(e, apparence: nom)
            let echelle = CGFloat(rep.pixelsWide) / rep.size.width
            // Recadrer sur la hauteur utile du document (les 420 premiers points).
            let h = min(rep.pixelsHigh, Int(420 * echelle))
            let cg = try #require(rep.cgImage?.cropping(to: CGRect(x: 0, y: 0, width: rep.pixelsWide, height: h)))
            let coupe = NSBitmapImageRep(cgImage: cg)
            let png = try #require(coupe.representation(using: .png, properties: [:]))
            try png.write(to: dossier.appendingPathComponent("\(mode)-\(suffixe).png"))
        }
    }
}

/// Contraste WCAG et mélange de couleurs.
enum Contraste {
    static func luminance(_ c: NSColor) -> CGFloat {
        let s = c.usingColorSpace(.sRGB)!
        func lin(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(s.redComponent) + 0.7152 * lin(s.greenComponent) + 0.0722 * lin(s.blueComponent)
    }

    /// `c` posée sur `fond` (opaque).
    static func sur(_ c: NSColor, _ fond: NSColor) -> NSColor {
        let a = c.usingColorSpace(.sRGB)!
        let b = fond.usingColorSpace(.sRGB)!
        let k = a.alphaComponent
        return NSColor(srgbRed: a.redComponent * k + b.redComponent * (1 - k), green: a.greenComponent * k + b.greenComponent * (1 - k),
                       blue: a.blueComponent * k + b.blueComponent * (1 - k), alpha: 1)
    }

    static func ratio(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    static func distance(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let x = a.usingColorSpace(.sRGB)!, y = b.usingColorSpace(.sRGB)!
        return max(abs(x.redComponent - y.redComponent), abs(x.greenComponent - y.greenComponent), abs(x.blueComponent - y.blueComponent))
    }
}

extension NSAppearance {
    func performAsCurrentDrawingAppearanceResult<T>(_ f: () -> T) -> T {
        var r: T?
        performAsCurrentDrawingAppearance { r = f() }
        return r!
    }
}
