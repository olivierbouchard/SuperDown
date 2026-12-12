// Génère le PDF de test des visionneuses : plusieurs pages de texte et de dégradés, toujours les mêmes. Rien de
// personnel, rien de téléchargé.
//   pdf <fichier.pdf> <pages>
import CoreGraphics
import CoreText
import Foundation

let a = CommandLine.arguments
let url = URL(fileURLWithPath: a[1])
let pages = Int(a[2]) ?? 30
var boite = CGRect(x: 0, y: 0, width: 612, height: 792)
guard let ctx = CGContext(url as CFURL, mediaBox: &boite, nil) else { exit(1) }
let espace = CGColorSpace(name: CGColorSpace.sRGB)!
for n in 1...pages {
    ctx.beginPDFPage(nil)
    let degrade = CGGradient(colorsSpace: espace, colors: [CGColor(red: Double(n % 5) / 5, green: 0.5, blue: 0.9, alpha: 1),
                                                          CGColor(red: 1, green: 1, blue: 1, alpha: 1)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(degrade, start: CGPoint(x: 0, y: 792), end: CGPoint(x: 612, y: 0), options: [])
    for ligne in 0..<40 {
        let texte = "Page \(n), ligne \(ligne + 1) du document de test des visionneuses de SuperDown."
        let attr = NSAttributedString(string: texte, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 12, nil)])
        ctx.textPosition = CGPoint(x: 48, y: 740 - Double(ligne) * 17)
        CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
    }
    ctx.endPDFPage()
}
ctx.closePDF()
