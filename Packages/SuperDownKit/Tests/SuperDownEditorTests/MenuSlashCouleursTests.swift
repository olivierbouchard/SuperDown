import AppKit
import Testing
@testable import SuperDownEditor

/// Le menu « / » est dans un panneau vibrant (matériau « menu ») : ses couleurs se lisent en clair et en sombre,
/// sur la ligne choisie comme sur les autres (capture `build/banc/edition/menu-image.png` avant correctif).
@MainActor @Suite struct MenuSlashCouleursTests {
    /// Luminance relative (WCAG) d'une couleur opaque.
    private func luminance(_ c: NSColor) -> CGFloat {
        let s = c.usingColorSpace(.sRGB)!
        func lin(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(s.redComponent) + 0.7152 * lin(s.greenComponent) + 0.0722 * lin(s.blueComponent)
    }

    /// `c` posée sur `fond` (opaque).
    private func sur(_ c: NSColor, _ fond: NSColor) -> NSColor {
        let a = c.usingColorSpace(.sRGB)!
        let b = fond.usingColorSpace(.sRGB)!
        let k = a.alphaComponent
        return NSColor(srgbRed: a.redComponent * k + b.redComponent * (1 - k), green: a.greenComponent * k + b.greenComponent * (1 - k),
                       blue: a.blueComponent * k + b.blueComponent * (1 - k), alpha: 1)
    }

    private func contraste(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test func sousTitreLisibleEnClairEtEnSombre() {
        for nom in [NSAppearance.Name.aqua, .darkAqua, .vibrantLight, .vibrantDark] {
            let apparence = SlashListView.drawingAppearance(NSAppearance(named: nom)!)
            #expect([NSAppearance.Name.aqua, .darkAqua].contains(apparence.name), "jamais les couleurs « vibrantes » : \(nom.rawValue)")
            apparence.performAsCurrentDrawingAppearance {
                let choisie = SlashListView.colors(selected: true)
                let fond = sur(choisie.fill ?? .clear, .windowBackgroundColor)
                #expect(contraste(sur(choisie.subtitle, fond), fond) >= 3, "sous-titre de la ligne choisie : \(nom.rawValue)")
                #expect(contraste(sur(choisie.title, fond), fond) >= 3, "titre de la ligne choisie : \(nom.rawValue)")
                let autre = SlashListView.colors(selected: false)
                let menu = NSColor.windowBackgroundColor
                #expect(contraste(sur(autre.subtitle, menu), menu) >= 3, "sous-titre des autres lignes : \(nom.rawValue)")
            }
        }
    }
}
