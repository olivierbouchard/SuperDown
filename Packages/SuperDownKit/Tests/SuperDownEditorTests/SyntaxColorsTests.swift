import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

@Suite struct SyntaxColorsTests {
    @Test func couleursDynamiquesClairEtSombre() {
        let clair = NSAppearance(named: .aqua)!
        let sombre = NSAppearance(named: .darkAqua)!

        func rgb(for color: NSColor, in appearance: NSAppearance) -> (CGFloat, CGFloat, CGFloat) {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            appearance.performAsCurrentDrawingAppearance {
                // Pour évaluer un NSColor dynamique avec closure, on le convertit ou on lit ses composantes
                let converted = color.usingColorSpace(.sRGB) ?? color
                converted.getRed(&r, green: &g, blue: &b, alpha: &a)
            }
            return (r, g, b)
        }

        let categories: [SyntaxCategory] = [.keyword, .string, .comment, .number, .key]
        for cat in categories {
            let col = SyntaxColors.color(for: cat)
            let (r1, g1, b1) = rgb(for: col, in: clair)
            let (r2, g2, b2) = rgb(for: col, in: sombre)
            #expect((r1, g1, b1) != (r2, g2, b2), "La catégorie \(cat) doit avoir des couleurs différentes en clair et sombre")
        }
    }
}
