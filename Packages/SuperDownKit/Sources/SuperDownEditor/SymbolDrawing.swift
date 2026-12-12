import AppKit

extension NSImage {
    /// Dessine un symbole SF (icône d'encadré, chevron, image manquante) par une image bitmap, 4 pixels par point.
    /// Dessiné tel quel dans un PDF (impression, File › Export as PDF…, aperçu Quick Look), un symbole coloré perd son
    /// masque et devient un carré plein de sa couleur ; dans un bitmap, il est juste. Couleurs résolues dans
    /// l'apparence du dessin en cours (clair ou sombre).
    nonisolated func drawSymbol(in rect: CGRect) {
        let scale: CGFloat = 4
        let w = Int((rect.width * scale).rounded(.up)), h = Int((rect.height * scale).rounded(.up))
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        bitmap.scaleBy(x: scale, y: scale)
        let appearance = NSAppearance.currentDrawing()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
        appearance.performAsCurrentDrawingAppearance { draw(in: CGRect(origin: .zero, size: rect.size)) }
        NSGraphicsContext.restoreGraphicsState()
        guard let image = bitmap.makeImage() else { return }
        NSImage(cgImage: image, size: rect.size)
            .draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
