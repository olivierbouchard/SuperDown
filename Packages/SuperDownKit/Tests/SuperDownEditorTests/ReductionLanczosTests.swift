import AppKit
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SuperDownEditor

/// Q181 (issue #20) : une image réduite au décodage l'est par vImage (Lanczos, `kvImageHighQualityResampling`), plus
/// net que CGContext .high pour le texte d'une capture ; alpha prémultiplié, espace de couleur gardé, images 16 bits
/// ou en niveaux de gris, orientation EXIF ; jamais agrandie.
@Suite struct ReductionLanczosTests {
    /// Écrit `image` en PNG (ou autre `type`) avec ses propriétés, et rend sa source.
    func source(_ image: CGImage, orientation: Int = 1, type: UTType = .png) -> CGImageSource {
        let data = NSMutableData()
        let d = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, image, [kCGImagePropertyOrientation: orientation, kCGImagePropertyDPIWidth: 72,
                                              kCGImagePropertyDPIHeight: 72] as CFDictionary)
        #expect(CGImageDestinationFinalize(d))
        return CGImageSourceCreateWithData(data, nil)!
    }

    /// Une capture de texte rendue à l'échelle 1 (1182 px de large).
    func captureDeTexte() -> CGImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1182, pixelsHigh: 240, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: 1182, height: 240)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 1182, height: 240).fill()
        let lignes = ["The new onboarding flow ships next week; the checklist is in the shared folder (v3, not v2).",
                      "Numbers to check: 0.61, 0.84, 1.25, 7/16, #A3B2C1, x² + y² = r², 1Il|O0o — small glyphs matter.",
                      "Keyboard shortcuts: ⌘K link, ⌘B bold, ⌘I italic, ⇧⌘H highlight, ⌥⌘1 heading 1, ⌘/ comment.",
                      "Performance: cold launch is 412 ms on the test machine, warm launch 96 ms, memory 38.2 MB."]
        for (i, l) in lignes.enumerated() {
            (l as NSString).draw(at: NSPoint(x: 12, y: 200 - CGFloat(i) * 26),
                                 withAttributes: [.font: NSFont.systemFont(ofSize: i == 1 ? 11 : 13), .foregroundColor: NSColor.black])
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage!
    }

    /// La réduction d'avant Q181 : CGContext, interpolation .high.
    func reductionCG(_ image: CGImage, _ w: Int, _ h: Int) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: ImageStore.bgra)!
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()!
    }

    /// Pixels BGRA prémultipliés de `image`, lus tels quels.
    func pixels(_ image: CGImage) -> [UInt8] {
        let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                          bytesPerRow: image.width * 4, space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: ImageStore.bgra)!
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: image.width * image.height * 4))
    }

    /// Couleur (r, g, b, a) au point (fraction de la largeur, fraction de la hauteur depuis le haut).
    func couleur(_ image: CGImage, _ fx: Double, _ fy: Double) -> (r: Int, g: Int, b: Int, a: Int) {
        let p = pixels(image)
        let x = min(image.width - 1, Int(fx * Double(image.width))), y = min(image.height - 1, Int(fy * Double(image.height)))
        let o = (y * image.width + x) * 4
        return (Int(p[o + 2]), Int(p[o + 1]), Int(p[o]), Int(p[o + 3]))
    }

    /// Énergie du gradient de la luminance (moyenne de dx² + dy²) : plus elle est haute, plus les bords sont nets.
    func energie(_ image: CGImage) -> Double {
        let p = pixels(image), w = image.width, h = image.height
        func l(_ x: Int, _ y: Int) -> Double {
            let o = (y * w + x) * 4
            return (0.0722 * Double(p[o]) + 0.7152 * Double(p[o + 1]) + 0.2126 * Double(p[o + 2])) / 255
        }
        var e = 0.0
        for y in 0..<(h - 1) { for x in 0..<(w - 1) {
            let dx = l(x + 1, y) - l(x, y), dy = l(x, y + 1) - l(x, y)
            e += dx * dx + dy * dy
        } }
        return e / Double((w - 1) * (h - 1))
    }

    /// Une image unie, dans l'espace et le format donnés.
    func unie(_ w: Int, _ h: Int, rouge: CGFloat, vert: CGFloat, bleu: CGFloat, alpha: CGFloat = 1, bits: Int = 8,
              espace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!) -> CGImage {
        let info = bits == 16 ? CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
                              : CGImageAlphaInfo.premultipliedLast.rawValue
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: bits, bytesPerRow: 0, space: espace, bitmapInfo: info)!
        c.setFillColor(CGColor(colorSpace: espace, components: [rouge, vert, bleu, alpha])!)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()!
    }

    // MARK: Plus net

    @Test func captureDeTextePlusNetteQuAvecCGContext() throws {
        let capture = captureDeTexte()
        let src = source(capture)
        let lanczos = try #require(ImageStore.decode(src, maxPixel: 710))
        #expect(lanczos.width == 710 && lanczos.height == 144)
        let avant = reductionCG(capture, 710, 144)
        let gain = energie(lanczos) / energie(avant)
        #expect(gain > 1.08, "Lanczos : \(energie(lanczos)), CGContext .high : \(energie(avant)), gain ×\(gain)")
    }

    @Test func tailleExacteGardee() throws {
        let src = source(captureDeTexte())
        let image = try #require(ImageStore.decode(src, maxPixel: 710, exact: CGSize(width: 710, height: 145)))
        #expect(image.width == 710 && image.height == 145)
    }

    @Test func jamaisAgrandie() throws {
        let src = source(captureDeTexte())
        let image = try #require(ImageStore.decode(src, maxPixel: 2400, exact: CGSize(width: 2364, height: 480)))
        #expect(image.width == 1182 && image.height == 240)
    }

    // MARK: Formats

    @Test func alphaPremultiplieSansDebordement() throws {
        // Rouge à moitié transparent : prémultiplié, le rouge vaut la moitié et ne dépasse jamais l'alpha.
        let src = source(unie(400, 200, rouge: 1, vert: 0, bleu: 0, alpha: 0.5))
        let image = try #require(ImageStore.decode(src, maxPixel: 150))
        #expect(image.width == 150)
        let c = couleur(image, 0.5, 0.5)
        #expect(abs(c.a - 128) <= 2 && abs(c.r - 128) <= 3 && c.g <= 2 && c.b <= 2, "\(c)")
    }

    @Test func bordNetSurFondTransparentResteValide() throws {
        // Un aplat opaque à bords francs sur fond transparent : Lanczos dépasse un peu au bord ; prémultiplié, aucune
        // couleur ne doit passer au-dessus de l'alpha.
        let c = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        for x in stride(from: 0, to: 400, by: 6) { c.fill(CGRect(x: x, y: 0, width: 3, height: 200)) }
        let image = try #require(ImageStore.decode(source(c.makeImage()!), maxPixel: 150))
        #expect(image.width == 150)
        let p = pixels(image)
        let fautifs = stride(from: 0, to: p.count, by: 4).filter { p[$0] > p[$0 + 3] || p[$0 + 1] > p[$0 + 3] || p[$0 + 2] > p[$0 + 3] }
        #expect(fautifs.isEmpty, "\(fautifs.count) pixels avec une couleur au-dessus de l'alpha")
    }

    @Test func seizeBitsEtNiveauxDeGris() throws {
        let seize = try #require(ImageStore.decode(source(unie(400, 200, rouge: 0.2, vert: 0.6, bleu: 0.9, bits: 16)), maxPixel: 150))
        #expect(seize.width == 150 && seize.bitsPerComponent == 8)
        let c = couleur(seize, 0.5, 0.5)
        #expect(abs(c.r - 51) <= 3 && abs(c.g - 153) <= 3 && abs(c.b - 230) <= 3, "\(c)")
        let gris = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                             space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        gris.setFillColor(gray: 0.5, alpha: 1)
        gris.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        let g = try #require(ImageStore.decode(source(gris.makeImage()!), maxPixel: 150))
        #expect(g.width == 150)
        let cg = couleur(g, 0.5, 0.5)
        #expect(abs(cg.r - cg.g) <= 2 && abs(cg.g - cg.b) <= 2 && abs(cg.g - 128) <= 6 && cg.a == 255, "\(cg)")
    }

    @Test func espaceDeCouleurGarde() throws {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let image = try #require(ImageStore.decode(source(unie(400, 200, rouge: 0.9, vert: 0.3, bleu: 0.1, espace: p3)), maxPixel: 150))
        #expect(image.colorSpace?.name == CGColorSpace.displayP3)
        let c = couleur(image, 0.5, 0.5)
        #expect(abs(c.r - 230) <= 3 && abs(c.g - 77) <= 3 && abs(c.b - 26) <= 3, "valeurs P3 gardées telles quelles : \(c)")
    }

    // MARK: Orientation

    @Test(arguments: [1, 3, 6, 8])
    func orientationRedressee(_ orientation: Int) throws {
        // Moitié gauche rouge, moitié droite bleue ; comparée à la vignette d'ImageIO, redressée par lui.
        let c = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(red: 1, green: 0, blue: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        c.setFillColor(red: 0, green: 0, blue: 1, alpha: 1); c.fill(CGRect(x: 200, y: 0, width: 200, height: 200))
        let src = source(c.makeImage()!, orientation: orientation)
        // 150 : ImageIO lit l'image à moitié (200 px), vImage la réduit ensuite (à 100, ImageIO la lirait déjà réduite).
        let image = try #require(ImageStore.decode(src, maxPixel: 150))
        let reference = try #require(ImageStore.thumbnail(src, maxPixel: 150))
        #expect(image.width == reference.width && image.height == reference.height)
        for (fx, fy) in [(0.15, 0.15), (0.85, 0.15), (0.15, 0.85), (0.85, 0.85)] {
            let a = couleur(image, fx, fy), b = couleur(reference, fx, fy)
            #expect(abs(a.r - b.r) < 40 && abs(a.b - b.b) < 40, "orientation \(orientation) en (\(fx), \(fy)) : \(a) contre \(b)")
        }
    }
}
