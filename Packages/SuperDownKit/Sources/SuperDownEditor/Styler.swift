import AppKit
import CoreText
import SuperDownCore

/// Les polices, couleurs et mesures de l'éditeur (proches de celles de Notion).
/// La police du texte (Réglages › Editor › Font). Le code reste toujours en chasse fixe.
public enum EditorFont: String, CaseIterable, Sendable {
    case `default`, serif, mono
}

public struct EditorTheme: Equatable {
    public var fontSize: CGFloat = 16
    public var font = EditorFont.default
    /// Réglages › Editor › Width : Full Width fait prendre au texte toute la largeur de la fenêtre.
    public var fullWidth = false
    public var spellCheck = true
    /// Guillemets et tirets typographiques (“ ” et —) à la frappe.
    public var smartPunctuation = false
    /// Réglage Editor › Remote Images : quand télécharger les images du web (décision Q100).
    public var remoteImages = RemoteImages.default
    public var maxTextWidth: CGFloat { fullWidth ? .greatestFiniteMagnitude : 720 }
    let listIndent: CGFloat = 26
    let quoteIndent: CGFloat = 18
    let codePadding: CGFloat = 16

    public init(fontSize: CGFloat = 16, font: EditorFont = .default, fullWidth: Bool = false,
                spellCheck: Bool = true, smartPunctuation: Bool = false, remoteImages: RemoteImages = .default) {
        self.fontSize = fontSize
        self.font = font
        self.fullWidth = fullWidth
        self.spellCheck = spellCheck
        self.smartPunctuation = smartPunctuation
        self.remoteImages = remoteImages
    }

    public var body: NSFont { textFont(ofSize: fontSize, weight: .regular) }
    public var mono: NSFont { .monospacedSystemFont(ofSize: (fontSize * 0.875).rounded(), weight: .regular) }

    func heading(_ level: Int) -> NSFont {
        let scale: [CGFloat] = [1.875, 1.5, 1.25, 1.1, 1, 1]
        return textFont(ofSize: (fontSize * scale[min(max(level, 1), 6) - 1]).rounded(), weight: .semibold)
    }

    /// Le grand titre d'une page de Space (le nom du fichier) : il suit la police choisie.
    public var pageTitleFont: NSFont { textFont(ofSize: 32, weight: .bold) }

    /// Les polices du système : SF, New York (serif) ou SF Mono, rien à installer.
    private func textFont(ofSize size: CGFloat, weight: NSFont.Weight) -> NSFont {
        switch font {
        case .default: return .systemFont(ofSize: size, weight: weight)
        case .mono: return .monospacedSystemFont(ofSize: size, weight: weight)
        case .serif:
            let system = NSFont.systemFont(ofSize: size, weight: weight)
            return system.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? system
        }
    }

    /// Le fond en mode clair, le même partout (2026-11-14, retour du propriétaire sur la 0.8.10 : « blanc mais moins clair
    /// que le pâle, moins gris que le fichier ») : la fenêtre, la barre du haut, la carte latérale et la page. Un blanc
    /// entre le blanc pur d'avant (fenêtre, carte latérale) et le gris #EAEAE8 d'avant (page). Une seule constante à
    /// changer pour essayer une autre teinte.
    public static let lightBackground = NSColor(srgbRed: 0xF8 / 255, green: 0xF8 / 255, blue: 0xF7 / 255, alpha: 1)

    /// Le fond de la page. En clair, `lightBackground` (le blanc pur de macOS fait mal aux yeux ; c'était le gris doux
    /// #EAEAE8 d’une autre app jusqu'à la 0.8.10). En sombre, celui de macOS.
    public static let pageBackground = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .textBackgroundColor : lightBackground
    }

    /// La hauteur que TextKit 2 donne à une ligne écrite avec cette police et ce multiple d'interligne (mesuré) : celle
    /// du curseur. `ascender - descender + leading` donne un peu plus (SF 16 : 19,1 au lieu de 18).
    static func lineHeight(_ font: NSFont, multiple: CGFloat) -> CGFloat {
        NSLayoutManager().defaultLineHeight(for: font) * (multiple > 0 ? multiple : 1)
    }

    /// La police des passages cachés : assez petite pour ne prendre aucune place.
    static let hiddenFont = NSFont.systemFont(ofSize: 0.01)
}

/// Palette de coloration syntaxique inspirée d'Xcode, en couleurs dynamiques clair/sombre.
public struct SyntaxColors {
    public static let keyword = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0xFC / 255, green: 0x5F / 255, blue: 0xA3 / 255, alpha: 1)
            : NSColor(srgbRed: 0xAD / 255, green: 0x3D / 255, blue: 0xA4 / 255, alpha: 1)
    }

    public static let string = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0xFC / 255, green: 0x6A / 255, blue: 0x5D / 255, alpha: 1)
            : NSColor(srgbRed: 0xD1 / 255, green: 0x2F / 255, blue: 0x1B / 255, alpha: 1)
    }

    public static let comment = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0x6C / 255, green: 0x79 / 255, blue: 0x86 / 255, alpha: 1)
            : NSColor(srgbRed: 0x70 / 255, green: 0x7F / 255, blue: 0x8D / 255, alpha: 1)
    }

    public static let number = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0xD0 / 255, green: 0xBF / 255, blue: 0x69 / 255, alpha: 1)
            : NSColor(srgbRed: 0x27 / 255, green: 0x2A / 255, blue: 0xD8 / 255, alpha: 1)
    }

    public static let key = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0x5D / 255, green: 0xD8 / 255, blue: 0xFF / 255, alpha: 1)
            : NSColor(srgbRed: 0x3E / 255, green: 0x80 / 255, blue: 0x87 / 255, alpha: 1)
    }

    public static func color(for category: SyntaxCategory) -> NSColor {
        switch category {
        case .keyword: return keyword
        case .string: return string
        case .comment: return comment
        case .number: return number
        case .key: return key
        }
    }
}

extension NSAttributedString.Key {
    /// Ce qu'il faut dessiner autour d'une ligne (`BlockDecoration`).
    static let superDownBlock = NSAttributedString.Key("SuperDownBlock")
    /// L'adresse d'un lien (⌘-clic pour l'ouvrir).
    public static let superDownLink = NSAttributedString.Key("SuperDownLink")
    /// Le nom cherché d'un lien `[[nom]]` vers une autre page du Space (issue #15).
    public static let superDownWikiLink = NSAttributedString.Key("SuperDownWikiLink")
    /// Le chemin écrit d'une image dans une phrase (⌘-clic l'ouvre dans Aperçu).
    public static let superDownImage = NSAttributedString.Key("SuperDownImage")
    /// Le `>` d'un `<br>` dans une cellule de tableau : le fragment y dessine un petit ↵.
    nonisolated static let superDownLineBreak = NSAttributedString.Key("SuperDownLineBreak")
}

/// Ce que le fragment de mise en page dessine pour une ligne : puce, case, barre de citation, fond de code, trait.
nonisolated final class BlockDecoration: NSObject, @unchecked Sendable {
    let style: LineStyle
    /// Abscisse du début du texte, dans le conteneur.
    let textStart: CGFloat
    /// Abscisse du bord gauche du bloc (fond de code), dans le conteneur.
    let blockStart: CGFloat
    let quoteStart: CGFloat
    let markerFont: NSFont
    /// Ligne sans texte visible : la puce se cale sur la ligne de base d'un texte normal.
    var emptyContent = false
    /// L'image d'une ligne image (bloc).
    var image: ImageDisplay?
    /// L'équation d'une ligne équation (bloc).
    var equation: EquationDisplay?
    /// La grille d'une ligne de tableau (posée par `layoutTables`).
    var table: TableRowGeometry?

    init(style: LineStyle, textStart: CGFloat, blockStart: CGFloat, quoteStart: CGFloat, markerFont: NSFont) {
        self.style = style
        self.textStart = textStart
        self.blockStart = blockStart
        self.quoteStart = quoteStart
        self.markerFont = markerFont
    }
}

/// Pose les attributs d'affichage sur le texte, à partir de l'analyse. Ne change jamais les caractères.
enum Styler {
    /// `images` : l'image à dessiner sur une ligne image (sa taille fixe la hauteur de la ligne).
    /// `wikiLinkMissing` : vrai pour un lien `[[nom]]` dont la page est introuvable (grisé, sans soulignement).
    /// `pageLinkMissing` : de même pour un lien `[texte](autre.md)` vers une page du Space introuvable.
    /// `slices` : les indices des passages (`a.spans`) et des passages cachés (`a.hidden.segments`) qui peuvent toucher
    /// ces lignes (`StyleIndex`), pour ne pas parcourir tout le texte à chaque morceau ; `nil` : tous.
    static func style(lines range: Range<Int>, in a: Analysis, storage: NSTextStorage, theme: EditorTheme,
                      images: ((Int) -> ImageDisplay?)? = nil, wikiLinkMissing: ((String) -> Bool)? = nil,
                      pageLinkMissing: ((String) -> Bool)? = nil,
                      slices: (spans: Range<Int>, hidden: Range<Int>)? = nil) {
        guard !range.isEmpty else { return }

        // Si une ligne d'un bloc de code est remise en forme, élargir au bloc entier (les blocs sont courts).
        var lo = range.lowerBound
        var hi = range.upperBound
        for l in range {
            if a.styles[l].kind == .code {
                var start = l
                while start > 0 && a.styles[start - 1].kind == .code {
                    start -= 1
                }
                var end = l + 1
                while end < a.lines.count && a.styles[end].kind == .code {
                    end += 1
                }
                lo = min(lo, start)
                hi = max(hi, end)
            }
        }
        let effectiveRange = lo..<hi

        let lines = a.lines
        let start = lines.starts[effectiveRange.lowerBound]
        let end = lines.nextStarts[effectiveRange.upperBound - 1]
        guard end > start else { return }
        for l in effectiveRange {
            styleLine(l, in: a, storage: storage, theme: theme, image: a.styles[l].kind == .image ? images?(l) : nil)
            if case .task(true) = a.styles[l].marker {
                let content = NSRange(location: lines.starts[l] + a.styles[l].prefix,
                                      length: lines.contentEnds[l] - lines.starts[l] - a.styles[l].prefix)
                if content.length > 0 {
                    storage.addAttributes([.foregroundColor: NSColor.secondaryLabelColor,
                                           .strikethroughStyle: NSUnderlineStyle.single.rawValue], range: content)
                }
            }
        }

        // Coloration syntaxique des blocs de code markdown
        var blockScan = lo
        while blockScan < hi {
            if a.styles[blockScan].kind == .code, let lang = a.styles[blockScan].codeLanguage {
                let blockStart = blockScan
                while blockScan < hi && a.styles[blockScan].kind == .code {
                    blockScan += 1
                }
                let blockEnd = blockScan
                var state: LineState = .normal
                for cl in blockStart..<blockEnd {
                    let prefix = a.styles[cl].prefix
                    let lineStart = lines.starts[cl] + prefix
                    let lineEnd = lines.contentEnds[cl]
                    guard lineEnd > lineStart else { continue }
                    let contentRange = NSRange(location: lineStart, length: lineEnd - lineStart)
                    let lineSub = (storage.string as NSString).substring(with: contentRange) as NSString
                    let (tokens, endState) = SyntaxHighlighter.highlight(line: lineSub, language: lang, state: state)
                    for token in tokens {
                        let tokenRange = NSRange(location: lineStart + token.range.location, length: token.range.length)
                        storage.addAttribute(.foregroundColor, value: SyntaxColors.color(for: token.category), range: tokenRange)
                    }
                    state = endState
                }
            } else {
                blockScan += 1
            }
        }

        let window = NSRange(location: start, length: end - start)
        for span in a.spans[slices?.spans ?? a.spans.indices] where NSIntersectionRange(span.range, window).length > 0 {
            apply(span, in: NSIntersectionRange(span.range, window), storage: storage, theme: theme,
                  wikiLinkMissing: wikiLinkMissing, pageLinkMissing: pageLinkMissing)
        }
        for seg in a.hidden.segments[slices?.hidden ?? a.hidden.segments.indices] where NSIntersectionRange(seg.range, window).length > 0 {
            storage.addAttributes(hiddenAttributes, range: NSIntersectionRange(seg.range, window))
        }
    }

    static let hiddenAttributes: [NSAttributedString.Key: Any] = [
        .font: EditorTheme.hiddenFont,
        .foregroundColor: NSColor.clear,
        .backgroundColor: NSColor.clear,
        .underlineStyle: 0,
        .strikethroughStyle: 0,
        .spellingState: 0,
    ]

    static func isBlockStart(_ l: Int, in a: Analysis) -> Bool {
        guard l > 0 else { return true }
        let s = a.styles[l]
        let p = a.styles[l - 1]
        if p.isHidden || p.kind == .empty || s.marker != nil { return true }
        if case .heading = s.kind { return true }
        return p.kind != s.kind || p.quote != s.quote
    }

    static func styleLine(_ l: Int, in a: Analysis, storage: NSTextStorage, theme: EditorTheme, image: ImageDisplay? = nil) {
        let lines = a.lines
        let r = NSRange(location: lines.starts[l], length: lines.nextStarts[l] - lines.starts[l])
        guard r.length > 0 else { return }
        let s = a.styles[l]
        let ps = NSMutableParagraphStyle()
        var font = theme.body
        if s.kind == .hidden {
            ps.minimumLineHeight = 0.01
            ps.maximumLineHeight = 0.01
            storage.setAttributes([
                .font: EditorTheme.hiddenFont,
                .foregroundColor: NSColor.clear,
                .backgroundColor: NSColor.clear,
                .underlineStyle: 0,
                .strikethroughStyle: 0,
                .spellingState: 0,
                .paragraphStyle: ps
            ], range: r)
            return
        }
        ps.lineHeightMultiple = 1.2
        let quoteStart = CGFloat(s.indent + s.toggle) * theme.listIndent
        let blockStart = quoteStart + CGFloat(s.quote) * theme.quoteIndent
        var textStart = blockStart
        let blockStartLine = isBlockStart(l, in: a)
        switch s.kind {
        case .heading(let level):
            font = theme.heading(level)
            ps.paragraphSpacingBefore = blockStartLine ? [22, 16, 12, 8, 8, 8][min(level, 6) - 1] : 0
            ps.lineHeightMultiple = 1.1
        case .code:
            font = theme.mono
            textStart += theme.codePadding
            ps.paragraphSpacingBefore = s.codeFirst ? 10 : 0
            ps.paragraphSpacing = s.codeLast ? 10 : 0
            ps.lineHeightMultiple = 1.15
        case .raw:
            font = theme.mono
            ps.paragraphSpacingBefore = blockStartLine ? 4 : 0
        case .table:
            // Retraits, espacements et grille : `layoutTables`, une fois les cellules mesurées.
            ps.lineBreakMode = .byClipping
            if s.tableHeader { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
        case .rule:
            ps.minimumLineHeight = theme.fontSize * 1.6
            ps.maximumLineHeight = theme.fontSize * 1.6
            ps.paragraphSpacingBefore = 4
        case .image:
            // La ligne prend la hauteur de l'image (connue avant son décodage) : rien ne saute quand elle arrive.
            let height = image?.lineHeight ?? ImageDisplay.missingHeight + 2 * ImageDisplay.margin
            ps.lineHeightMultiple = 0
            ps.minimumLineHeight = height
            ps.maximumLineHeight = height
            ps.paragraphSpacingBefore = blockStartLine ? 6 : 0
        case .equation:
            let eq = a.equation(onLine: l).map { EquationStore.shared.blockDisplay(latex: $0.latex, theme: theme) }
            let height = eq?.lineHeight ?? (EquationDisplay.emptyHeight + 2 * EquationDisplay.margin)
            ps.lineHeightMultiple = 0
            ps.minimumLineHeight = height
            ps.maximumLineHeight = height
            ps.paragraphSpacingBefore = blockStartLine ? 6 : 0
        default:
            ps.paragraphSpacingBefore = blockStartLine ? (s.marker != nil ? 3 : 6) : 0
        }
        let isFirstVisibleLine = l == 0 || (0..<l).allSatisfy { a.styles[$0].isHidden || a.styles[$0].kind == .hidden }
        if isFirstVisibleLine {
            ps.paragraphSpacingBefore = 0
        }
        var color = NSColor.labelColor
        if let k = s.callout { CalloutStyle.adjust(s, k, ps: ps, textStart: &textStart, font: &font, color: &color) }
        if s.footnote != nil { FootnoteStyle.adjust(ps: ps, textStart: &textStart, font: &font, color: &color) }
        ps.firstLineHeadIndent = textStart
        ps.headIndent = textStart
        // Une ligne sans texte visible (élément vide, titre vide) n'a que des symboles cachés, minuscules : sans
        // hauteur minimale elle s'écraserait, et sa puce avec. Celle d'une ligne écrite, ni plus ni moins : le curseur
        // garde la même hauteur avant et après la frappe (issue #22).
        let empty = lines.contentEnds[l] - s.suffix == lines.starts[l] + s.prefix
        if empty, s.kind != .rule, s.kind != .image, s.kind != .equation {
            ps.minimumLineHeight = max(ps.minimumLineHeight, EditorTheme.lineHeight(font, multiple: ps.lineHeightMultiple))
        }
        let decoration = BlockDecoration(style: s, textStart: textStart, blockStart: blockStart,
                                         quoteStart: quoteStart, markerFont: theme.body)
        decoration.emptyContent = empty
        decoration.image = image
        if s.kind == .equation {
            decoration.equation = a.equation(onLine: l).map { EquationStore.shared.blockDisplay(latex: $0.latex, theme: theme) }
        }
        storage.setAttributes([.font: font, .foregroundColor: color, .paragraphStyle: ps,
                               .superDownBlock: decoration], range: r)
    }

    /// Couleur d'un lien `[[nom]]` sans page.
    static let missingWikiLinkColor = NSColor.tertiaryLabelColor

    /// Le fond d'un surlignage `==texte==` (Q152 5/11) : un jaune doux, opaque pour qu'il ne dépende pas du fond de la
    /// page. En clair, un jaune pâle (proche du surligneur d'Obsidian posé sur du blanc) ; en sombre, un jaune olive
    /// foncé, sous un texte clair. Le texte garde sa couleur : contraste d'au moins 4,5:1 dans les deux cas (WCAG AA, testé).
    public static let highlightColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0x5C / 255, green: 0x4C / 255, blue: 0x0E / 255, alpha: 1)
            : NSColor(srgbRed: 0xFF / 255, green: 0xEB / 255, blue: 0x99 / 255, alpha: 1)
    }

    static func apply(_ span: InlineSpan, in r: NSRange, storage: NSTextStorage, theme: EditorTheme,
                      wikiLinkMissing: ((String) -> Bool)? = nil, pageLinkMissing: ((String) -> Bool)? = nil) {
        switch span.style {
        case .strong: convertFont(in: r, storage: storage) { NSFontManager.shared.convert($0, toHaveTrait: .boldFontMask) }
        case .emphasis: convertFont(in: r, storage: storage) { NSFontManager.shared.convert($0, toHaveTrait: .italicFontMask) }
        case .strike: storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: r)
        case .underline: storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: r)
        case .highlight:
            // Pas sous les fins de ligne (un surlignage sur deux lignes d'un paragraphe) : rien à surligner là.
            let ns = storage.string as NSString
            var from = r.location
            for i in r.location...r.upperBound where i == r.upperBound || ns.character(at: i) == 0x0A || ns.character(at: i) == 0x0D {
                if i > from { storage.addAttribute(.backgroundColor, value: highlightColor, range: NSRange(location: from, length: i - from)) }
                from = i + 1
            }
        case .code:
            convertFont(in: r, storage: storage) { .monospacedSystemFont(ofSize: ($0.pointSize * 0.85).rounded(), weight: .regular) }
            storage.addAttributes([.foregroundColor: NSColor.systemRed, .backgroundColor: NSColor.quaternaryLabelColor], range: r)
        case .link(let url) where pageLinkMissing?(url) == true:
            storage.addAttributes([.foregroundColor: missingWikiLinkColor, .superDownLink: url], range: r)
        case .link(let url):
            storage.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue,
                                   .underlineColor: NSColor.tertiaryLabelColor,
                                   .superDownLink: url], range: r)
        case .wikiLink(let name):
            if wikiLinkMissing?(name) ?? true {
                storage.addAttributes([.foregroundColor: missingWikiLinkColor, .superDownWikiLink: name], range: r)
            } else {
                storage.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue,
                                       .underlineColor: NSColor.tertiaryLabelColor,
                                       .superDownWikiLink: name], range: r)
            }
        case .image(let source):
            // Une image dans une phrase : une petite étiquette (son texte alternatif), comme une pastille.
            storage.addAttributes([.foregroundColor: NSColor.secondaryLabelColor,
                                   .backgroundColor: NSColor.quaternarySystemFill,
                                   .superDownImage: source], range: r)
        case .lineBreak:
            storage.addAttributes([.foregroundColor: NSColor.clear, .superDownLineBreak: true], range: r)
        case .footnote(let number, let note):
            FootnoteStyle.reference(number, note: note, in: r, storage: storage)
        case .math(let latex):
            guard r.length > 0 else { break }
            let baseFont = (storage.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont) ?? theme.body
            let info = EquationStore.shared.inlineInfo(latex: latex, fontSize: baseFont.pointSize)
            if info.isValid {
                let ns = storage.string as NSString
                let seq = ns.rangeOfComposedCharacterSequence(at: r.location)
                let first = NSIntersectionRange(r, seq.length > 0 ? seq : NSRange(location: r.location, length: 1))
                let firstStr = ns.substring(with: first)
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: firstStr, attributes: [.font: baseFont]))
                let w0 = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                storage.addAttributes([
                    .foregroundColor: NSColor.clear,
                    .backgroundColor: NSColor.clear,
                    .underlineStyle: 0,
                    .strikethroughStyle: 0,
                    .kern: info.width - w0,
                ], range: first)
                if r.upperBound > first.upperBound {
                    storage.addAttributes(hiddenAttributes,
                                          range: NSRange(location: first.upperBound, length: r.upperBound - first.upperBound))
                }
                storage.addAttribute(.superDownEquation, value: info, range: r)
            } else {
                storage.addAttributes([
                    .font: theme.mono,
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .underlineStyle: 0,
                    .strikethroughStyle: 0,
                    .superDownEquation: info,
                ], range: r)
            }
        }
    }

    static func convertFont(in r: NSRange, storage: NSTextStorage, _ f: (NSFont) -> NSFont) {
        storage.enumerateAttribute(.font, in: r) { value, sub, _ in
            if let font = value as? NSFont { storage.addAttribute(.font, value: f(font), range: sub) }
        }
    }

    /// Mode markdown brut : le texte tel quel, sans mise en forme ni masquage.
    static func plain(storage: NSTextStorage, theme: EditorTheme) {
        let ps = NSMutableParagraphStyle()
        ps.lineHeightMultiple = 1.2
        storage.setAttributes([.font: theme.mono, .foregroundColor: NSColor.labelColor, .paragraphStyle: ps],
                              range: NSRange(location: 0, length: storage.length))
    }
}
