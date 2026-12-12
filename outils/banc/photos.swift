// Génère les « photos » du document de test images (décision 0.3.0, point 12) : des JPEG de 4000 × 3000 pixels
// (12 Mpx), dégradés et formes au hasard, toujours les mêmes (graine fixe). Rien de personnel, rien de téléchargé.
//   photos <dossier> <nombre>
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let a = CommandLine.arguments
let dossier = URL(fileURLWithPath: a[1], isDirectory: true)
let nombre = Int(a[2]) ?? 20
try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
var graine: UInt64 = 0x5EED
func hasard() -> Double {
    graine = graine &* 6364136223846793005 &+ 1442695040888963407
    return Double(graine >> 11) / Double(1 << 53)
}
let (l, h) = (4000, 3000)
let espace = CGColorSpace(name: CGColorSpace.sRGB)!
for i in 1...nombre {
    let url = dossier.appendingPathComponent(String(format: "photo-%02d.jpg", i))
    if FileManager.default.fileExists(atPath: url.path) { continue }
    let ctx = CGContext(data: nil, width: l, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: espace,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let couleurs = [CGColor(red: hasard(), green: hasard(), blue: hasard(), alpha: 1),
                    CGColor(red: hasard(), green: hasard(), blue: hasard(), alpha: 1)] as CFArray
    let degrade = CGGradient(colorsSpace: espace, colors: couleurs, locations: [0, 1])!
    ctx.drawLinearGradient(degrade, start: .zero, end: CGPoint(x: l, y: h), options: [])
    for _ in 0..<40 {
        ctx.setFillColor(red: hasard(), green: hasard(), blue: hasard(), alpha: 0.35)
        let r = 100 + hasard() * 700
        ctx.fillEllipse(in: CGRect(x: hasard() * Double(l) - r / 2, y: hasard() * Double(h) - r / 2, width: r, height: r))
    }
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { fatalError("écriture impossible : \(url.path)") }
}
// Le document : les 20 photos et 5 tableaux, du texte entre les deux.
var md = "# Document de test : images\n\nVingt photos de 12 Mpx générées et cinq tableaux, pour mesurer la mémoire.\n\n"
for i in 1...nombre {
    md += "## Photo \(i)\n\nUn paragraphe avant la photo \(i), pour que la page ressemble à de vraies notes.\n\n"
    md += String(format: "![](images/photo-%02d.jpg)\n\n", i)
    if i % 4 == 0 {
        md += "| Colonne A | Colonne B | Colonne C |\n| --- | :---: | ---: |\n"
        for r in 1...8 { md += "| ligne \(r) | valeur \(r * i) | \(r * 7 + i) |\n" }
        md += "\n"
    }
}
try md.write(to: dossier.deletingLastPathComponent().appendingPathComponent("images.md"), atomically: true, encoding: .utf8)
