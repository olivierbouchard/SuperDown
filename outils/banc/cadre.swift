// Génère l'image de test de l'ajustement de l'aperçu : 1600 × 1200, un cadre rouge de 24 pixels, les diagonales et
// « HAUT GAUCHE » / « BAS DROITE » dans les coins. Si l'aperçu l'ajuste à la fenêtre, le cadre est visible partout.
//   cadre <fichier.png>
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let (l, h) = (1600, 1200)
let ctx = CGContext(data: nil, width: l, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.setFillColor(CGColor(red: 0.95, green: 0.95, blue: 0.9, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: l, height: h))
ctx.setStrokeColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)); ctx.setLineWidth(6)
ctx.move(to: .zero); ctx.addLine(to: CGPoint(x: l, y: h)); ctx.move(to: CGPoint(x: 0, y: h)); ctx.addLine(to: CGPoint(x: l, y: 0)); ctx.strokePath()
ctx.setStrokeColor(CGColor(red: 0.85, green: 0.1, blue: 0.1, alpha: 1)); ctx.setLineWidth(48)
ctx.stroke(CGRect(x: 0, y: 0, width: l, height: h))
func texte(_ t: String, _ x: Double, _ y: Double) {
    let a = NSAttributedString(string: t, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, 48, nil)])
    ctx.textPosition = CGPoint(x: x, y: y)
    CTLineDraw(CTLineCreateWithAttributedString(a), ctx)
}
texte("HAUT GAUCHE", 60, Double(h) - 120)
texte("BAS DROITE", Double(l) - 420, 70)
let image = ctx.makeImage()!
let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(d, image, nil)
CGImageDestinationFinalize(d)
