import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Miniatures des fichiers `.md` dans le Finder (reportées par Q156, faites le 2026-12-10) : l'icône d'un fichier
/// markdown montre le haut de sa première page, mise en forme comme dans SuperDown, toujours sur fond clair comme une
/// feuille. `QuickLookPreview.thumbnail(contentsOf:maximumSize:scale:)` est la fonction que l'extension appelle.
/// Les rendus PNG vont dans `build.noindex/banc/miniatures-finder/`.
@MainActor @Suite(.serialized) struct MiniaturesFinderTests {
    static var dossierRendus: URL {
        ApercuQuickLookTests.dossierRendus.deletingLastPathComponent().appendingPathComponent("miniatures-finder")
    }

    let impression = ImpressionTests()

    func fichier(_ texte: String) throws -> URL {
        let p = try PageAvecImages()
        try Data(texte.utf8).write(to: p.page)
        return p.page
    }

    func rep(_ image: CGImage) -> NSBitmapImageRep { NSBitmapImageRep(cgImage: image) }

    /// Les pixels foncés (texte) d'une partie de l'image (pixels, y vers le bas).
    func fonces(_ rep: NSBitmapImageRep, x xs: Range<Int>? = nil, y ys: Range<Int>? = nil) -> Int {
        var n = 0
        for y in ys ?? 0..<rep.pixelsHigh {
            for x in xs ?? 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent < 0.5 { n += 1 }
            }
        }
        return n
    }

    @Test func formatDeLaFeuilleDansLaTailleDemandee() throws {
        let url = try fichier(ApercuQuickLookTests.document)
        for (taille, echelle) in [(CGSize(width: 256, height: 256), 2.0), (CGSize(width: 64, height: 64), 1.0),
                                  (CGSize(width: 512, height: 300), 2.0)] {
            let image = try QuickLookPreview.thumbnail(contentsOf: url, maximumSize: taille, scale: echelle)
            let largeur = CGFloat(image.width) / echelle, hauteur = CGFloat(image.height) / echelle
            // La forme de la page (Letter, plus haute que large), dans la taille demandée, en touchant un bord.
            #expect(largeur <= taille.width + 0.5 && hauteur <= taille.height + 0.5, "\(taille)")
            #expect(abs(largeur / hauteur - QuickLookPreview.pageSize.width / QuickLookPreview.pageSize.height) < 0.02)
            #expect(abs(hauteur - taille.height) < 1 || abs(largeur - taille.width) < 1)
        }
    }

    @Test func feuilleClaireAvecLeTexteMisEnForme() throws {
        let url = try fichier(ApercuQuickLookTests.document)
        let image = try QuickLookPreview.thumbnail(contentsOf: url, maximumSize: CGSize(width: 256, height: 256), scale: 2)
        let r = rep(image)
        try FileManager.default.createDirectory(at: Self.dossierRendus, withIntermediateDirectories: true)
        try r.representation(using: .png, properties: [:])?.write(to: Self.dossierRendus.appendingPathComponent("miniature-256@2x.png"))
        let c = impression.clarte(r)
        // Fond clair comme une feuille, du texte foncé dessus.
        #expect(c.moyenne > 0.85)
        #expect(c.fonces > 300)
        // Le haut de la page (le titre, en gros) a du texte ; la marge de gauche n'en a pas.
        let haut = r.pixelsHigh / 4
        #expect(fonces(r, y: 0..<haut) > 100)
        #expect(fonces(r, x: 0..<(r.pixelsWide * 3 / 100)) == 0)
    }

    @Test func claireMemeQuandLeMacEstSombre() throws {
        let url = try fichier("# Titre\n\nUn paragraphe.")
        let avant = NSApp?.appearance
        NSApp?.appearance = NSAppearance(named: .darkAqua)
        defer { NSApp?.appearance = avant }
        let image = try QuickLookPreview.thumbnail(contentsOf: url, maximumSize: CGSize(width: 128, height: 128), scale: 2)
        #expect(impression.clarte(rep(image)).moyenne > 0.85)
    }

    @Test func seulementLeDebutDuFichierEstLu() throws {
        // Une feuille ne montre qu'une page : le texte lu est borné bien plus bas que celui de l'aperçu.
        #expect(QuickLookPreview.thumbnailByteLimit <= 16 * 1024)
        let gros = (1...20_000).map { "Ligne \($0) avec du **gras**." }.joined(separator: "\n")
        let url = try fichier(gros)
        let image = try QuickLookPreview.thumbnail(contentsOf: url, maximumSize: CGSize(width: 128, height: 128), scale: 1)
        #expect(image.width > 0)
    }

    @Test func leFichierNeChangePas() throws {
        let url = try fichier(ApercuQuickLookTests.document)
        let date = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        let octets = try Data(contentsOf: url)
        _ = try QuickLookPreview.thumbnail(contentsOf: url, maximumSize: CGSize(width: 128, height: 128), scale: 2)
        #expect(try Data(contentsOf: url) == octets)
        #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date == date)
    }

    @Test func fichierIllisibleOuPasDuTexte() throws {
        let absent = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-absent-\(UUID().uuidString).md")
        #expect(throws: (any Error).self) {
            try QuickLookPreview.thumbnail(contentsOf: absent, maximumSize: CGSize(width: 64, height: 64), scale: 1)
        }
        let p = try PageAvecImages()
        try Data([0xFF, 0xFE, 0x41, 0x00, 0xC3]).write(to: p.page)
        #expect(throws: (any Error).self) {
            try QuickLookPreview.thumbnail(contentsOf: p.page, maximumSize: CGSize(width: 64, height: 64), scale: 1)
        }
    }
}
