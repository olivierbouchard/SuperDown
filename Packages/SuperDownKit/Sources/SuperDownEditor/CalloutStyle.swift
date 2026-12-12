import AppKit
import SuperDownCore

/// L'allure des encadrés (`> [!NOTE]`, `SuperDownCore/Callouts.swift`) : une boîte au fond léger de la couleur du
/// type, un filet à gauche, une icône et le titre en tête (le titre du type quand le fichier n'en donne pas).
/// Couleurs de GitHub (Primer), en clair et en sombre.
nonisolated enum CalloutStyle {
    /// La place de l'icône, avant le titre.
    static let iconWidth: CGFloat = 24
    /// La marge intérieure en haut et en bas de la boîte.
    static let padding: CGFloat = 8
    /// La marge intérieure à gauche (en plus du retrait d'une citation, où est le filet) et à droite.
    static let inset: CGFloat = 6
    static let trailing: CGFloat = 12
    static let radius: CGFloat = 5

    private static func dynamic(light: UInt32, dark: UInt32) -> NSColor {
        func rgb(_ v: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                    blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        }
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? rgb(dark) : rgb(light) }
    }

    /// Celles de GitHub, un peu foncées en clair (et éclaircies en sombre) : le titre, sur le fond teinté de la boîte,
    /// garde un contraste d'au moins 4,5 (WCAG AA), ce que les couleurs d'origine n'atteignent pas (4,1 à 4,5).
    private static let colors: [CalloutKind: NSColor] = [
        .note: dynamic(light: 0x0964CF, dark: 0x4F99F8),
        .tip: dynamic(light: 0x187734, dark: 0x3FB950),
        .important: dynamic(light: 0x7A4BD2, dark: 0xAD80F8),
        .warning: dynamic(light: 0x8C5E00, dark: 0xD29922),
        .caution: dynamic(light: 0xC7212C, dark: 0xF9665F),
    ]

    /// Le fond de la page, comme `EditorTheme.pageBackground` (isolé au fil principal, alors que le dessin ne l'est
    /// pas). Le test `fondDePageCommeLeTheme` vérifie qu'ils restent égaux.
    static let pageBackground = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? .textBackgroundColor : NSColor(srgbRed: 0xF8 / 255, green: 0xF8 / 255, blue: 0xF7 / 255, alpha: 1)
    }

    /// Le fond, opaque : la couleur du type à 8 % (13 % en sombre) sur le fond de la page. Translucide, il laissait
    /// un trait plus clair entre deux lignes (bords anticrénelés qui se recouvrent à moitié).
    private static let fills: [CalloutKind: NSColor] = Dictionary(uniqueKeysWithValues: CalloutKind.allCases.map { k in
        let base = colors[k]!
        return (k, NSColor(name: nil) { appearance in
            var c = NSColor.white, page = NSColor.white
            appearance.performAsCurrentDrawingAppearance {
                c = base.usingColorSpace(.sRGB) ?? base
                page = pageBackground.usingColorSpace(.sRGB) ?? page
            }
            let a: CGFloat = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.13 : 0.08
            return NSColor(srgbRed: c.redComponent * a + page.redComponent * (1 - a),
                           green: c.greenComponent * a + page.greenComponent * (1 - a),
                           blue: c.blueComponent * a + page.blueComponent * (1 - a), alpha: 1)
        })
    })

    /// La couleur du filet, de l'icône et du titre.
    static func color(_ k: CalloutKind) -> NSColor { colors[k]! }

    /// Le fond de la boîte (translucide).
    static func fill(_ k: CalloutKind) -> NSColor { fills[k]! }

    /// L'icône SF Symbols du nom écrit (Obsidian), ou celle du groupe (GitHub et menu à cinq entrées).
    static func symbol(_ k: CalloutKind, marker m: Callout.Marker? = nil) -> String {
        // Le nom écrit distingue les types d'Obsidian qui partagent une couleur ; le menu garde les cinq de GitHub.
        switch m?.name.lowercased() {
        case "abstract", "summary", "tldr": return "doc.text"
        case "todo": return "checklist"
        case "success", "check", "done": return "checkmark.circle"
        case "question", "help", "faq": return "questionmark.circle"
        case "example": return "list.bullet"
        case "quote", "cite": return "quote.opening"
        case "failure", "fail", "missing": return "xmark.circle"
        case "danger", "error": return "bolt"
        case "bug": return "ladybug"
        default: break
        }
        return switch k {
        case .note: "info.circle"
        case .tip: "lightbulb"
        case .important: "exclamationmark.bubble"
        case .warning: "exclamationmark.triangle"
        case .caution: "exclamationmark.octagon"
        }
    }

    static func titleFont(_ body: NSFont) -> NSFont { NSFontManager.shared.convert(body, toHaveTrait: .boldFontMask) }

    /// Le titre dessiné quand le fichier n'en écrit pas : celui du type (traduit) pour les cinq types de GitHub, le nom
    /// écrit pour les autres (`[!danger]` → « Danger »), comme Obsidian.
    static func typeTitle(_ k: CalloutKind, marker m: Callout.Marker?) -> String {
        m?.typeTitle ?? NSLocalizedString(k.title, bundle: .module, comment: "")
    }

    /// La place prise à droite et à gauche par la boîte (marge intérieure gauche et droite) : une image ou un tableau
    /// dans l'encadré tient dans la boîte.
    static func horizontalInset(_ s: LineStyle) -> CGFloat { s.callout == nil ? 0 : inset + trailing }

    /// Le chevron d'un encadré repliable (à droite du titre) : vers le bas déplié, vers la droite replié.
    static func chevron(folded: Bool, font: NSFont, color: NSColor) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: (font.pointSize * 0.7).rounded(), weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        return NSImage(systemSymbolName: folded ? "chevron.right" : "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
    }

    /// L'écart entre la fin du titre et le chevron.
    static let chevronGap: CGFloat = 7

    /// Les mesures d'une ligne d'encadré (`Styler.styleLine`) : retraits, marges du haut et du bas, titre en gras et
    /// en couleur.
    static func adjust(_ s: LineStyle, _ k: CalloutKind, ps: NSMutableParagraphStyle, textStart: inout CGFloat,
                       font: inout NSFont, color: inout NSColor) {
        textStart += inset
        ps.tailIndent = -trailing
        if s.calloutFirst {
            textStart += iconWidth
            ps.paragraphSpacingBefore += padding
            font = titleFont(font)
            color = self.color(k)
        }
        if s.calloutLast { ps.paragraphSpacing += padding }
    }
}

nonisolated extension BlockLayoutFragment {
    /// La boîte d'une ligne d'encadré : chaque ligne peint sa bande ; le titre et la dernière ligne arrondissent les
    /// coins. Le haut de la boîte laisse au-dessus l'espace entre deux blocs (la marge intérieure est en dessous).
    func drawCalloutBox(_ k: CalloutKind, decoration d: BlockDecoration, origin: CGPoint, height: CGFloat, width: CGFloat) {
        let firstMinY = textLineFragments.first?.typographicBounds.minY ?? 0
        let top = d.style.calloutFirst ? origin.y + max(0, firstMinY - CalloutStyle.padding) : origin.y
        // Sur la dernière ligne, la boîte s'arrête à `padding` sous sa dernière ligne de texte (même en fin de fichier
        // sans `\n`, où TextKit 2 n'ajoute pas `paragraphSpacing`) ; ailleurs, 1 pt de plus recouvert par la suivante.
        let end = d.style.calloutLast ? (lastTextLineFragment?.typographicBounds.maxY.advanced(by: CalloutStyle.padding) ?? height) : height + 1
        let bottom = origin.y + end
        let band = CGRect(x: origin.x + d.quoteStart, y: top, width: max(0, width - d.quoteStart), height: bottom - top)
        let r = CalloutStyle.radius
        let boxTop = d.style.calloutFirst ? band.minY : band.minY - r
        let boxBottom = d.style.calloutLast ? band.maxY : band.maxY + r
        let box = NSBezierPath(roundedRect: CGRect(x: band.minX, y: boxTop, width: band.width, height: boxBottom - boxTop),
                               xRadius: r, yRadius: r)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: band).addClip()
        box.addClip()
        CalloutStyle.fill(k).setFill()
        band.fill()
        CalloutStyle.color(k).setFill()
        CGRect(x: band.minX, y: band.minY, width: 3, height: band.height).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Le marqueur écrit sur la ligne du titre (lu dans le texte du paragraphe, sans sa fin de ligne).
    var calloutMarker: Callout.Marker? {
        guard let text = (textElement as? NSTextParagraph)?.attributedString.string else { return nil }
        return Callout.marker(inLine: String(text.prefix { $0 != "\n" && $0 != "\r" && $0 != "\r\n" }))
    }

    /// Le cadre du chevron d'un encadré repliable, dans le repère du fragment : juste après la fin du titre (le titre
    /// écrit, ou celui du type quand il n'y en a pas), centré sur ses capitales. `nil` sans chevron.
    func calloutChevronRect(_ d: BlockDecoration) -> CGRect? {
        guard d.style.calloutFirst, let folded = d.style.calloutFolded, let k = d.style.callout,
              let first = textLineFragments.first, let last = lastTextLineFragment else { return nil }
        let font = CalloutStyle.titleFont(d.markerFont)
        guard let image = CalloutStyle.chevron(folded: folded, font: font, color: CalloutStyle.color(k)) else { return nil }
        let endX: CGFloat
        let baseline: CGFloat
        if d.emptyContent {
            let padding = textLayoutManager?.textContainer?.lineFragmentPadding ?? 0
            let title = CalloutStyle.typeTitle(k, marker: calloutMarker)
            let width = NSAttributedString(string: title, attributes: [.font: font]).size().width
            endX = padding + d.textStart - layoutFragmentFrame.minX + width
            baseline = first.typographicBounds.maxY + font.descender
        } else {
            let text = last.attributedString.string as NSString
            var end = last.characterRange.upperBound
            while end > last.characterRange.location, [0x0A, 0x0D].contains(text.character(at: end - 1)) { end -= 1 }
            endX = last.typographicBounds.minX + last.locationForCharacter(at: end).x
            baseline = last.typographicBounds.minY + last.glyphOrigin.y
        }
        let size = image.size
        let midY = baseline - font.capHeight / 2
        return CGRect(x: (endX + CalloutStyle.chevronGap).rounded(), y: (midY - size.height / 2).rounded(),
                      width: size.width, height: size.height)
    }

    /// L'icône du titre, le titre du type quand le fichier n'en écrit pas, et le chevron d'un encadré repliable.
    func drawCalloutTitle(_ k: CalloutKind, decoration d: BlockDecoration, origin: CGPoint, point: CGPoint) {
        guard d.style.calloutFirst, let line = textLineFragments.first else { return }
        let font = CalloutStyle.titleFont(d.markerFont)
        // Le texte est dessiné après la marge du conteneur (`lineFragmentPadding`) : l'icône et le titre du type aussi.
        let x = origin.x + (textLayoutManager?.textContainer?.lineFragmentPadding ?? 0) + d.textStart
        let bounds = line.typographicBounds
        let baseline = d.emptyContent ? point.y + bounds.maxY + font.descender : point.y + bounds.minY + line.glyphOrigin.y
        let color = CalloutStyle.color(k)
        if let folded = d.style.calloutFolded, let rect = calloutChevronRect(d),
           let chevron = CalloutStyle.chevron(folded: folded, font: font, color: color) {
            chevron.drawSymbol(in: rect.offsetBy(dx: point.x, dy: point.y))
        }
        let config = NSImage.SymbolConfiguration(pointSize: font.pointSize, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        if let icon = NSImage(systemSymbolName: CalloutStyle.symbol(k, marker: calloutMarker), accessibilityDescription: nil)?.withSymbolConfiguration(config) {
            let size = icon.size
            let midY = baseline - font.capHeight / 2
            let rect = CGRect(x: x - CalloutStyle.iconWidth, y: (midY - size.height / 2).rounded(),
                              width: size.width, height: size.height)
            icon.drawSymbol(in: rect)
        }
        if d.emptyContent {
            let title = CalloutStyle.typeTitle(k, marker: calloutMarker)
            NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: color])
                .draw(at: CGPoint(x: x, y: baseline - font.ascender))
        }
    }
}
