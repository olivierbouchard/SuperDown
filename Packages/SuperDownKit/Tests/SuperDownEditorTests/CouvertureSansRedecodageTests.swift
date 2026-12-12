import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Pic de RAM du document à couverture (2026-11-10) : à l'ouverture d'une fenêtre de Space en cartes, la page rétrécit
/// de 17 pt (la barre de défilement classique paraît) et la couverture était décodée une deuxième fois, plus petite :
/// les deux images en mémoire, +9 Mo au pic (mesuré sur le second Mac). Une couverture qui rétrécit garde maintenant
/// l'image déjà prête (plus grande, réduite à l'affichage) ; elle ne décode de nouveau que pour grandir.
@MainActor @Suite(.serialized) struct CouvertureSansRedecodageTests {
    /// Une image de 1 600 × 1 200 dans un dossier temporaire (un nom neuf : rien dans le cache).
    private func image() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("couverture-\(UUID().uuidString).png")
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 1200, bitsPerSample: 8,
                                                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                bytesPerRow: 0, bitsPerPixel: 0))
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
        return url
    }

    private func attendsLImage(_ v: PageCoverView) async throws {
        for _ in 0..<250 where v.bitmap == nil || v.store.pendingCount > 0 {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func largeur(_ v: PageCoverView, _ w: CGFloat) {
        v.frame = NSRect(x: 0, y: 0, width: w, height: PageHeaderView.coverHeight)
        v.layoutSubtreeIfNeeded()
        v.layout()
    }

    @Test func retrecirNeRedecodePas() async throws {
        let url = try image()
        defer { try? FileManager.default.removeItem(at: url) }
        let fenetre = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
        let v = PageCoverView(frame: .zero)
        v.store = ImageStore()
        fenetre.contentView?.addSubview(v)
        largeur(v, 846)
        v.set(location: .file(url))
        try await attendsLImage(v)
        let premiere = try #require(v.bitmap)
        let grande = v.maxPixel(for: CGSize(width: 1600, height: 1200))
        // La barre de défilement paraît : 17 pt de moins. Pas de nouveau décodage, la même image reste montrée.
        largeur(v, 829)
        let petite = v.maxPixel(for: CGSize(width: 1600, height: 1200))
        #expect(petite < grande, "le cas mesuré : une taille plus petite était demandée (\(petite) < \(grande))")
        #expect(v.store.pendingCount == 0, "aucun décodage lancé en rétrécissant")
        #expect(v.bitmap === premiere)
        #expect(v.store.bitmap(.file(url), maxPixel: petite) == nil, "pas de deuxième image en mémoire")
        // Plus large que l'image prête : là, il faut une image plus grande.
        largeur(v, 1100)
        let plusGrande = v.maxPixel(for: CGSize(width: 1600, height: 1200))
        #expect(plusGrande > grande)
        try await attendsLImage(v)
        #expect(v.bitmap !== premiere, "une image plus grande est décodée pour grandir")
        #expect(v.store.bitmap(.file(url), maxPixel: plusGrande) != nil)
        v.removeFromSuperview()
    }

    /// Une autre couverture (autre fichier) ne garde pas l'image de la précédente.
    @Test func autreCouvertureAutreImage() async throws {
        let a = try image(), b = try image()
        defer { for u in [a, b] { try? FileManager.default.removeItem(at: u) } }
        let fenetre = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
        let v = PageCoverView(frame: .zero)
        v.store = ImageStore()
        fenetre.contentView?.addSubview(v)
        largeur(v, 846)
        v.set(location: .file(a))
        try await attendsLImage(v)
        let deA = try #require(v.bitmap)
        largeur(v, 829)
        v.set(location: .file(b))
        #expect(v.bitmap !== deA)
        try await attendsLImage(v)
        #expect(v.bitmap != nil && v.bitmap !== deA)
        v.removeFromSuperview()
    }
}
