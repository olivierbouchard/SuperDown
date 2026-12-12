import AppKit
import PDFKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Aperçu Quick Look des fichiers `.md` (Q152) : la barre d'espace du Finder montre la page mise en forme, en
/// lecture seule. `QuickLookPreview.pdf(contentsOf:dark:)` est la fonction que l'extension appelle : un fichier, un PDF.
/// Les rendus PNG vont dans `build.noindex/banc/apercu-quicklook/`.
@MainActor @Suite(.serialized) struct ApercuQuickLookTests {
    static var dossierRendus: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("build.noindex/banc/apercu-quicklook")
    }

    /// Le document varié de l'impression, plus un encadré.
    static let document = ImpressionTests.documentVarie + """


    > [!NOTE]
    > Un encadré pour la note.
    """

    let impression = ImpressionTests()

    func page(_ texte: String, _ p: PageAvecImages) throws -> URL {
        try Data(texte.utf8).write(to: p.page)
        return p.page
    }

    func pdf(_ url: URL, sombre: Bool, limite: Int = QuickLookPreview.byteLimit) throws -> PDFDocument {
        let data = try QuickLookPreview.pdf(contentsOf: url, dark: sombre, limit: limite)
        return try #require(PDFDocument(data: data))
    }

    /// Une page du PDF en image, sans fond ajouté (le PDF peint le sien).
    func image(_ page: PDFPage) -> NSBitmapImageRep {
        let box = page.bounds(for: .mediaBox)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(box.width), pixelsHigh: Int(box.height),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = ctx
        page.draw(with: .mediaBox, to: ctx.cgContext)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    func enregistrer(_ rep: NSBitmapImageRep, _ nom: String) throws {
        try FileManager.default.createDirectory(at: Self.dossierRendus, withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])?.write(to: Self.dossierRendus.appendingPathComponent(nom))
    }

    /// Les pixels clairs (texte en sombre) d'une image, ou d'une partie (x, y : pixels, y vers le bas).
    func clairs(_ rep: NSBitmapImageRep, x xs: Range<Int>? = nil, y ys: Range<Int>? = nil) -> Int {
        var n = 0
        for y in ys ?? 0..<rep.pixelsHigh {
            for x in xs ?? 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.75 { n += 1 }
            }
        }
        return n
    }

    // MARK: Le texte lu

    @Test func petitFichierEntier() throws {
        let e = try #require(QuickLookPreview.excerpt(Data("# Titre\n\nTexte é.".utf8)))
        #expect(e.text == "# Titre\n\nTexte é.")
        #expect(!e.truncated)
        // La marque d'ordre des octets (BOM) n'est pas du texte.
        let b = try #require(QuickLookPreview.excerpt(Data([0xEF, 0xBB, 0xBF]) + Data("Bonjour".utf8)))
        #expect(b.text == "Bonjour")
    }

    @Test func grosFichierCoupeEnFinDeLigne() throws {
        let texte = (1...100).map { "Ligne \($0) avec des accents é à ç." }.joined(separator: "\n")
        let e = try #require(QuickLookPreview.excerpt(Data(texte.utf8), limit: 500))
        #expect(e.truncated)
        #expect(e.text.utf8.count <= 500)
        #expect(e.text.utf8.count > 400)
        #expect(e.text.hasSuffix("\n"))
        #expect(texte.hasPrefix(e.text))
    }

    @Test func uneSeuleLongueLigneCoupeeEntreDeuxCaracteres() throws {
        // Pas de fin de ligne avant la limite : coupé avant la limite, jamais au milieu d'un « é » (deux octets).
        let texte = String(repeating: "é", count: 400)
        for limite in [99, 100, 101] {
            let e = try #require(QuickLookPreview.excerpt(Data(texte.utf8), limit: limite))
            #expect(e.truncated)
            #expect(e.text.utf8.count <= limite && e.text.utf8.count >= limite - 1)
            #expect(texte.hasPrefix(e.text))
        }
    }

    @Test func pasDuUTF8() {
        #expect(QuickLookPreview.excerpt(Data([0xFF, 0xFE, 0x41, 0x00, 0xC3])) == nil)
    }

    // MARK: Le PDF

    @Test func apercuClairSansSymbolesAvecImageLocale() throws {
        let p = try PageAvecImages()
        try p.image("Page/rouge.png", 300, 120)
        let doc = try pdf(try page(Self.document, p), sombre: false)
        let texte = try #require(doc.string)
        for attendu in ["Titre principal", "gras", "italique", "Premier point", "Tâche à faire", "citation", "Alpha", "Beta",
                        "Bonjour", "Fin du document.", "Un encadré pour la note."] {
            #expect(texte.contains(attendu), "« \(attendu) » manque")
        }
        for symbole in ["**", "# ", "- [ ]", "- [x]", "```", "|", "](https", "$", "![]", "[!NOTE]", "\u{2060}"] {
            #expect(!texte.contains(symbole), "« \(symbole) » est montré")
        }
        var rouges = 0
        for i in 0..<doc.pageCount {
            let page = try #require(doc.page(at: i))
            #expect(page.bounds(for: .mediaBox).size == QuickLookPreview.pageSize)
            let rep = image(page)
            rouges += impression.clarte(rep).rouges
            try enregistrer(rep, "clair-page\(i + 1).png")
        }
        // L'image à côté du fichier est montrée (300 × 120 pixels rouges).
        #expect(rouges > 300 * 120 / 2)
        let c = impression.clarte(image(try #require(doc.page(at: 0))))
        // Le fond clair de l'éditeur, texte foncé.
        #expect(c.moyenne > 0.85)
        #expect(c.fonces > 2_000)
    }

    @Test func apercuSombre() throws {
        let p = try PageAvecImages()
        try p.image("Page/rouge.png", 300, 120)
        let doc = try pdf(try page(Self.document, p), sombre: true)
        var rouges = 0
        for i in 0..<doc.pageCount {
            let rep = image(try #require(doc.page(at: i)))
            rouges += impression.clarte(rep).rouges
            try enregistrer(rep, "sombre-page\(i + 1).png")
        }
        #expect(rouges > 300 * 120 / 2)
        let rep = image(try #require(doc.page(at: 0)))
        // Fond sombre jusqu'au bord de la page (marges comprises), texte clair.
        #expect(impression.clarte(rep).moyenne < 0.3)
        #expect(clairs(rep) > 2_000)
        // Le grand titre (en haut, de x 48 à 260) est écrit en clair : pas un texte foncé sur le fond sombre.
        #expect(clairs(rep, x: 48..<260, y: 50..<95) > 400)
        let coin = try #require(rep.colorAt(x: 2, y: 2)?.usingColorSpace(.deviceRGB))
        #expect(coin.redComponent < 0.3 && coin.alphaComponent > 0.99)
    }

    /// Un symbole SF dessiné tel quel dans un PDF perd son masque : l'icône « i » d'un encadré devenait un carré plein
    /// (dans l'aperçu comme dans File › Export as PDF…). Mesuré par la part des pixels bleus dans le cadre de l'icône.
    @Test func iconeDEncadreDessineeEtPasUnCarre() throws {
        let p = try PageAvecImages()
        let doc = try pdf(try page("> [!NOTE]\n> Un encadré.", p), sombre: false)
        let rep = image(try #require(doc.page(at: 0)))
        try enregistrer(rep, "encadre-icone.png")
        // L'icône est à gauche du titre, après la barre de l'encadré (x de 48 à 51) et avant le titre (x 100) : x de 60 à 98, en haut de page.
        var bleus: [(Int, Int)] = []
        for y in 0..<200 {
            for x in 60..<99 {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if c.blueComponent > 0.6, c.redComponent < 0.35 { bleus.append((x, y)) }
            }
        }
        let xs = bleus.map(\.0), ys = bleus.map(\.1)
        let l = try #require(xs.min()), r = try #require(xs.max()), h = try #require(ys.min()), b = try #require(ys.max())
        let cadre = (r - l + 1) * (b - h + 1)
        // Un cercle et un « i » au trait : bien moins que le cadre entier (un carré plein le remplit).
        #expect(cadre >= 100)
        #expect(Double(bleus.count) / Double(cadre) < 0.7, "\(bleus.count) pixels bleus pour un cadre de \(cadre)")
    }

    /// Les pixels clairs et très foncés (plus foncés que le fond sombre) d'une image.
    func extremes(_ rep: NSBitmapImageRep) -> (clairs: Int, tresFonces: Int) {
        var clairs = 0, fonces = 0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let l = 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
                if l > 0.6 { clairs += 1 }
                if l < 0.06 { fonces += 1 }
            }
        }
        return (clairs, fonces)
    }

    /// Des équations seules (en ligne et en bloc) : en sombre, dessinées en clair comme dans l'éditeur sombre, pas en
    /// noir sur le fond sombre. File › Export as PDF…, lui, garde des équations foncées sur le papier blanc, même quand
    /// le Mac est en sombre.
    @Test func equationsSuiventLApparence() throws {
        let p = try PageAvecImages()
        let texte = "$E = mc^2$\n\n$$\n\\int_0^1 x^2 \\, dx = \\frac{1}{3}\n$$\n"
        let sombre = image(try #require(try pdf(try page(texte, p), sombre: true).page(at: 0)))
        try enregistrer(sombre, "equations-sombre.png")
        let s = extremes(sombre)
        #expect(s.clairs > 300, "\(s.clairs) pixels clairs")
        #expect(s.tresFonces < 20, "\(s.tresFonces) pixels noirs sur le fond sombre")
        // L'export en PDF (papier blanc), depuis un éditeur dont le Mac est en sombre.
        let e = p.editeur(texte)
        e.textView.appearance = NSAppearance(named: .darkAqua)
        e.finishStyling()
        let papier = impression.image(try #require(try impression.pdf(e).page(at: 0)))
        try enregistrer(papier, "equations-export-pdf.png")
        let f = impression.clarte(papier).fonces
        #expect(f > 150, "\(f) pixels foncés")
    }

    /// La dernière ligne d'un encadré a une marge basse (`CalloutStyle.adjust`), que TextKit 2 n'ajoute pas après le
    /// dernier paragraphe du texte : un encadré en fin de fichier (sans fin de ligne) avait son texte collé au bas de la
    /// boîte. Dans l'aperçu, il a la même marge qu'ailleurs.
    @Test func encadreEnFinDeFichierGardeSaMargeBasse() throws {
        func marge(_ texte: String) throws -> Int {
            let p = try PageAvecImages()
            let rep = image(try #require(try pdf(try page(texte, p), sombre: false).page(at: 0)))
            var boite = 0, bas = 0
            for y in 0..<300 {
                // Le bas de la boîte, à droite du texte ; le bas du texte, à gauche.
                if let c = rep.colorAt(x: 600, y: y)?.usingColorSpace(.deviceRGB),
                   abs(c.redComponent - 0xF8 / 255.0) > 0.02 || abs(c.blueComponent - 0xF7 / 255.0) > 0.02 { boite = y }
                for x in 77..<300 {
                    if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                       c.redComponent < 0.4, c.greenComponent < 0.4, c.blueComponent < 0.4 { bas = max(bas, y) }
                }
            }
            return boite - bas
        }
        let ailleurs = try marge("> [!NOTE]\n> Un encadré.\n")
        #expect(ailleurs >= 8)
        #expect(try marge("> [!NOTE]\n> Un encadré.") == ailleurs)
    }

    @Test func imageDuWebJamaisChargee() throws {
        let p = try PageAvecImages()
        let avant = ImageStore.shared.pendingCount
        let doc = try pdf(try page("Avant.\n\n![logo](https://example.com/logo.png)\n\nAprès.", p), sombre: false)
        let texte = try #require(doc.string)
        // Le cadre gris le dit, comme dans une page hors d'un Space quand le réglage est « Never ».
        #expect(texte.contains("Remote image not loaded"))
        #expect(ImageStore.shared.pendingCount == avant)
    }

    @Test func grosFichierSeulementLeDebut() throws {
        let p = try PageAvecImages()
        let texte = (1...4_000).map { "Paragraphe \($0) avec un peu de **gras** pour remplir la ligne." }.joined(separator: "\n\n")
        let url = try page(texte, p)
        let debut = Date()
        let doc = try pdf(url, sombre: false, limite: 20_000)
        print("Aperçu de 20 Ko : \(Date().timeIntervalSince(debut)) s, \(doc.pageCount) pages")
        let lu = try #require(doc.string)
        #expect(lu.contains("Paragraphe 1 avec"))
        #expect(!lu.contains("Paragraphe 4000 "))
        #expect(lu.contains("Preview shows only the beginning of this file."))
        // Des pages de la taille prévue, la mention sur la dernière.
        #expect(doc.pageCount > 3)
        for i in 0..<doc.pageCount {
            #expect(doc.page(at: i)?.bounds(for: .mediaBox).size == QuickLookPreview.pageSize)
        }
        #expect(doc.page(at: doc.pageCount - 1)?.string?.contains("beginning of this file") == true)
        #expect(doc.page(at: 0)?.string?.contains("beginning of this file") == false)
        try enregistrer(image(try #require(doc.page(at: 1))), "long-page2.png")
        // Un petit fichier n'a pas la mention.
        let petit = try pdf(try page("Court.", p), sombre: false)
        #expect(!(petit.string ?? "").contains("beginning of this file"))
    }

    @Test func leFichierNeChangePas() throws {
        let p = try PageAvecImages()
        let url = try page(Self.document, p)
        let date = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        let octets = try Data(contentsOf: url)
        _ = try QuickLookPreview.pdf(contentsOf: url, dark: false)
        #expect(try Data(contentsOf: url) == octets)
        #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date == date)
    }

    @Test func fichierIllisible() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-absent-\(UUID().uuidString).md")
        #expect(throws: (any Error).self) { try QuickLookPreview.pdf(contentsOf: url, dark: false) }
    }
}

/// Mesure de l'aperçu d'un gros fichier (2 Mo de markdown riche, motif S9 de l'audit) : seuls les premiers Ko
/// (`QuickLookPreview.byteLimit`) sont lus et mis en forme. Opt-in (temps et mémoire mesurés, à lancer en Release) :
/// `SUPERDOWN_PERF=1 swift test --package-path Packages/SuperDownKit -c release --filter ApercuQuickLookMesureTests`
@MainActor @Suite(.serialized) struct ApercuQuickLookMesureTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SUPERDOWN_PERF"] == "1"))
    func grosFichier() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-apercu-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(OuvertureRapideTests.texte().utf8).write(to: url)
        let avant = OuvertureRapideTests.ram().footprint
        for passage in 1...3 {
            let t = Date()
            let data = autoreleasepool { try? QuickLookPreview.pdf(contentsOf: url, dark: passage == 2) }
            let duree = Date().timeIntervalSince(t)
            let pages = data.flatMap { PDFDocument(data: $0) }?.pageCount ?? 0
            print("APERÇU 2 Mo (\(QuickLookPreview.byteLimit / 1024) Ko lus), passage \(passage) : \(String(format: "%.2f", duree)) s, \(pages) pages,"
                  + " PDF \((data?.count ?? 0) / 1024) Ko, empreinte \(String(format: "%.0f", avant)) → "
                  + "\(String(format: "%.0f", OuvertureRapideTests.ram().footprint)) Mio")
        }
    }
}
