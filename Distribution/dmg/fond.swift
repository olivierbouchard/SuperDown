// Génère le fond de la fenêtre du DMG de SuperDown (560×640 pt, 1x + 2x → fond.tiff via tiffutil), sur le modèle
// de celui d’une autre app (même mise en page, mêmes trois étapes). Relancé par outils/dmg.sh si fond.tiff manque.
// Usage : swift fond.swift (depuis Distribution/dmg/)
import AppKit

let W: CGFloat = 560
let DESIGN_H: CGFloat = 465            // hauteur de la zone dessinée (aligne avec les icônes Finder, Finder-y 0..465)
let EXTRA: CGFloat = 175              // bande vide 0.97 SOUS le design (Finder-y 465..640) : y loge le dossier .background
let H: CGFloat = DESIGN_H + EXTRA     // hauteur totale du fond (rendu translaté de EXTRA vers le haut)

func draw() {
    NSColor(calibratedWhite: 0.97, alpha: 1).setFill()
    NSRect(x: 0, y: -EXTRA, width: W, height: H).fill()   // remplit tout le canevas (coords translatées)

    func text(_ s: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight, gray: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: NSColor(calibratedWhite: gray, alpha: 1),
        ]
        let a = NSAttributedString(string: s, attributes: attrs)
        a.draw(at: NSPoint(x: (W - a.size().width) / 2, y: y))
    }
    // y en coordonnées AppKit (origine en bas)
    text("1. Drag SuperDown to Applications", y: DESIGN_H - 70, size: 13, weight: .semibold, gray: 0.30)

    // Étapes 2 et 3 sous les icônes, commande dans une pastille monospace
    text("2. Copy this command:", y: 213, size: 13, weight: .semibold, gray: 0.30)
    let cmd = NSAttributedString(
        string: "xattr -dr com.apple.quarantine /Applications/SuperDown.app",
        attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor(calibratedWhite: 0.15, alpha: 1),
        ])
    let cs = cmd.size()
    let chip = NSRect(x: (W - cs.width) / 2 - 12, y: 188 - 7, width: cs.width + 24, height: cs.height + 14)
    let chipPath = NSBezierPath(roundedRect: chip, xRadius: 8, yRadius: 8)
    NSColor.white.setFill()
    chipPath.fill()
    NSColor(calibratedWhite: 0.82, alpha: 1).setStroke()
    chipPath.lineWidth = 1
    chipPath.stroke()
    cmd.draw(at: NSPoint(x: (W - cs.width) / 2, y: 188))
    // Renvoi vers command.txt (icône Finder posée à droite, centre {450, 342} en coordonnées haut)
    let hint = NSAttributedString(
        string: "Open this file to easily copy the command  ⟶",
        attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor(calibratedWhite: 0.45, alpha: 1),
        ])
    hint.draw(at: NSPoint(x: 390 - hint.size().width, y: DESIGN_H - 342 - 7))
    text("3. Paste into Terminal (⌘ Space → “Terminal”), press Return — no output = success", y: 21, size: 13, weight: .semibold, gray: 0.30)

    // Flèche entre les deux icônes (centres Finder à x=140 et x=420, y=140 depuis le haut)
    let yArrow = DESIGN_H - 140
    let arrow = NSBezierPath()
    arrow.lineWidth = 5
    arrow.lineCapStyle = .round
    arrow.move(to: NSPoint(x: 210, y: yArrow))
    arrow.line(to: NSPoint(x: 340, y: yArrow))
    NSColor(calibratedWhite: 0.72, alpha: 1).setStroke()
    arrow.stroke()
    let head = NSBezierPath()
    head.move(to: NSPoint(x: 336, y: yArrow + 12))
    head.line(to: NSPoint(x: 356, y: yArrow))
    head.line(to: NSPoint(x: 336, y: yArrow - 12))
    head.lineWidth = 5
    head.lineCapStyle = .round
    head.lineJoinStyle = .round
    head.stroke()
}

for scale in [1, 2] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                               pixelsWide: Int(W) * scale, pixelsHigh: Int(H) * scale,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.translateX(by: 0, yBy: EXTRA); t.concat()   // design en haut, bande vide en bas
    draw()
    NSGraphicsContext.restoreGraphicsState()
    let name = scale == 1 ? "fond.png" : "fond@2x.png"
    try! rep.representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: name))
}
print("OK: fond.png + fond@2x.png")
