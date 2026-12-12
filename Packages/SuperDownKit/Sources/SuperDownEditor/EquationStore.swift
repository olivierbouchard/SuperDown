import AppKit
import CoreText
import SwiftMath

extension NSAttributedString.Key {
    /// Une équation `$…$` dans une phrase (`EquationSpanInfo`).
    nonisolated static let superDownEquation = NSAttributedString.Key("SuperDownEquation")
}

/// Mesures d'une équation `$…$` dans une phrase, attachées à son passage dans `NSTextStorage`.
nonisolated struct EquationSpanInfo: Hashable, Sendable {
    let latex: String
    let fontSize: CGFloat
    let isValid: Bool
    let width: CGFloat
    let ascent: CGFloat
    let descent: CGFloat
}

/// Ce qu'une ligne d'équation en bloc (`$$…$$`) doit mesurer et dessiner.
nonisolated struct EquationDisplay: Hashable, Sendable {
    static let margin: CGFloat = 8
    static let emptyHeight: CGFloat = 36

    let latex: String
    let fontSize: CGFloat
    let isValid: Bool
    let isEmpty: Bool
    let width: CGFloat
    let ascent: CGFloat
    let descent: CGFloat
    let height: CGFloat

    var lineHeight: CGFloat { height + 2 * Self.margin }
}

/// Préparation et cache des équations LaTeX (`SwiftMath`).
///
/// - Chargement paresseux : aucune police mathématique n'est chargée tant qu'aucune équation n'est mesurée ou
///   dessinée (coût nul au repos et sur les documents sans équations).
/// - Une seule police (`latinmodern-math.otf`) est chargée à la demande.
/// - Les listes d'affichage (`MTMathListDisplay`, quelques centaines d'octets de glyphes CoreText) sont gardées dans
///   un `NSCache` vidé en cas de pression mémoire.
final class EquationStore {
    static let shared = EquationStore()

    private final class CachedDisplay: NSObject {
        let display: MTMathListDisplay
        init(_ display: MTMathListDisplay) { self.display = display }
    }

    private let cache = NSCache<NSString, CachedDisplay>()
    private let fontManager = MTFontManager()
    private var label: MTMathUILabel?
    private var baseFont: MTFont?
    private var pressure: (any DispatchSourceMemoryPressure)?

    /// Pour les tests : indique si la police mathématique a été chargée.
    private(set) var hasLoadedFont = false

    init() {
        cache.countLimit = 512
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.purge() } }
        source.resume()
        pressure = source
    }

    func purge() {
        cache.removeAllObjects()
    }

    func resetForTesting() {
        cache.removeAllObjects()
        label = nil
        baseFont = nil
        hasLoadedFont = false
    }

    /// Mesures d'une équation `$…$` dans le texte, ou `nil` si le LaTeX est invalide.
    func inlineInfo(latex: String, fontSize: CGFloat) -> EquationSpanInfo {
        let trimmed = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let d = display(latex: trimmed, mode: .text, fontSize: fontSize, color: resolvedColor(.labelColor)) else {
            return EquationSpanInfo(latex: latex, fontSize: fontSize, isValid: false, width: 0, ascent: 0, descent: 0)
        }
        return EquationSpanInfo(latex: latex, fontSize: fontSize, isValid: true,
                                width: ceil(max(4, d.width)), ascent: ceil(d.ascent), descent: ceil(d.descent))
    }

    /// Mesures d'une équation `$$…$$` en bloc (vide, valide ou invalide).
    func blockDisplay(latex: String, theme: EditorTheme) -> EquationDisplay {
        let trimmed = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        let fontSize = (theme.fontSize * 1.15).rounded()
        if trimmed.isEmpty {
            return EquationDisplay(latex: latex, fontSize: fontSize, isValid: true, isEmpty: true,
                                   width: 0, ascent: 0, descent: 0, height: EquationDisplay.emptyHeight)
        }
        if let d = display(latex: trimmed, mode: .display, fontSize: fontSize, color: resolvedColor(.labelColor)) {
            let natural = ceil(d.ascent + d.descent)
            let h = max(28, natural)
            return EquationDisplay(latex: latex, fontSize: fontSize, isValid: true, isEmpty: false,
                                   width: ceil(max(4, d.width)), ascent: d.ascent, descent: d.descent, height: h)
        }
        let attr = NSAttributedString(string: trimmed, attributes: [.font: theme.mono])
        let box = attr.boundingRect(with: NSSize(width: 640, height: 2000), options: [.usesLineFragmentOrigin])
        let h = max(24, ceil(box.height))
        return EquationDisplay(latex: latex, fontSize: fontSize, isValid: false, isEmpty: false,
                               width: ceil(box.width), ascent: h, descent: 0, height: h)
    }

    /// Dessine une équation valide à `origin` (abscisse gauche, ordonnée de la ligne de base) dans le contexte courant
    /// retourné (`isFlipped == true`). Rend `false` si le LaTeX est invalide.
    @discardableResult
    func drawInCurrentContext(latex: String, mode: MTMathUILabelMode, fontSize: CGFloat, color: NSColor = .labelColor,
                              at origin: CGPoint) -> Bool {
        guard let context = NSGraphicsContext.current?.cgContext else { return false }
        return draw(latex: latex, mode: mode, fontSize: fontSize, color: color, at: origin, in: context)
    }

    /// Dessine une équation valide à `origin` (abscisse gauche, ordonnée de la ligne de base) dans un contexte retourné
    /// (`isFlipped == true`). Rend `false` si le LaTeX est invalide.
    @discardableResult
    func draw(latex: String, mode: MTMathUILabelMode, fontSize: CGFloat, color: NSColor = .labelColor,
              at origin: CGPoint, in context: CGContext) -> Bool {
        let trimmed = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        let rColor = resolvedColor(color)
        guard !trimmed.isEmpty,
              let d = display(latex: trimmed, mode: mode, fontSize: fontSize, color: rColor) else {
            return false
        }
        context.saveGState()
        context.translateBy(x: origin.x, y: origin.y)
        context.scaleBy(x: 1, y: -1)
        let textY = -max(d.ascent + d.descent, fontSize / 2) / 2 + d.descent
        context.translateBy(x: 0, y: -textY)
        context.textMatrix = .identity
        d.draw(context)
        context.restoreGState()
        return true
    }

    // MARK: Rendu SwiftMath

    private func resolvedColor(_ color: NSColor) -> NSColor {
        var resolved = color
        NSAppearance.currentDrawing().performAsCurrentDrawingAppearance {
            if let srgb = color.usingColorSpace(.sRGB) {
                resolved = NSColor(srgbRed: srgb.redComponent, green: srgb.greenComponent,
                                   blue: srgb.blueComponent, alpha: srgb.alphaComponent)
            }
        }
        return resolved
    }

    private func colorKey(_ c: NSColor) -> String {
        guard let srgb = c.usingColorSpace(.sRGB) else { return "0" }
        let r = Int((srgb.redComponent * 255).rounded())
        let g = Int((srgb.greenComponent * 255).rounded())
        let b = Int((srgb.blueComponent * 255).rounded())
        let a = Int((srgb.alphaComponent * 255).rounded())
        return "\(r),\(g),\(b),\(a)"
    }

    func display(latex: String, mode: MTMathUILabelMode, fontSize: CGFloat, color: NSColor) -> MTMathListDisplay? {
        let key = "\(mode == .display ? "D" : "T")|\(fontSize)|\(colorKey(color))|\(latex)" as NSString
        if let cached = cache.object(forKey: key) { return cached.display }

        var error: NSError?
        guard let mathList = MTMathListBuilder.build(fromString: latex, error: &error),
              error == nil,
              Self.isValid(mathList) else {
            return nil
        }

        if baseFont == nil {
            baseFont = fontManager.latinModernFont(withSize: 20)
            hasLoadedFont = baseFont != nil
        }
        guard let font = baseFont?.copy(withSize: fontSize) else { return nil }
        let renderer = label ?? {
            let l = MTMathUILabel(frame: .zero)
            label = l
            return l
        }()
        renderer.appearance = NSAppearance.currentDrawing()
        renderer.bounds = .zero
        renderer.font = font
        renderer.fontSize = fontSize
        renderer.labelMode = mode
        renderer.textColor = color
        renderer.mathList = mathList
        renderer.layout()
        guard let display = renderer.displayList else { return nil }
        renderer.mathList = nil
        renderer.layout()
        cache.setObject(CachedDisplay(display), forKey: key)
        return display
    }

    /// Vérifie récursivement qu'une `MTMathList` ne contient aucun nœud incomplet qui ferait planter `MTTypesetter`.
    private static func isValid(_ list: MTMathList?, allowEmpty: Bool = false) -> Bool {
        guard let list else { return false }
        if list.atoms.isEmpty { return allowEmpty }
        for atom in list.atoms {
            if let sub = atom.subScript, !isValid(sub) { return false }
            if let sup = atom.superScript, !isValid(sup) { return false }
            switch atom.type {
            case .fraction:
                guard let f = atom as? MTFraction, isValid(f.numerator), isValid(f.denominator) else { return false }
            case .radical:
                guard let r = atom as? MTRadical, isValid(r.radicand),
                      r.degree == nil || isValid(r.degree) else { return false }
            case .inner:
                guard let i = atom as? MTInner, isValid(i.innerList, allowEmpty: true) else { return false }
            case .overline:
                guard let o = atom as? MTOverLine, isValid(o.innerList) else { return false }
            case .underline:
                guard let u = atom as? MTUnderLine, isValid(u.innerList) else { return false }
            case .accent:
                guard let a = atom as? MTAccent, isValid(a.innerList) else { return false }
            case .color:
                guard let c = atom as? MTMathColor, isValid(c.innerList) else { return false }
            case .textcolor:
                guard let tc = atom as? MTMathTextColor, isValid(tc.innerList) else { return false }
            case .colorBox:
                guard let cb = atom as? MTMathColorbox, isValid(cb.innerList) else { return false }
            case .table:
                guard let t = atom as? MTMathTable, t.numRows > 0, t.numColumns > 0 else { return false }
                for row in t.cells {
                    for cell in row where !isValid(cell, allowEmpty: true) { return false }
                }
            case .variable, .number:
                for ch in atom.nucleus where !isSafeMathStyledChar(ch) { return false }
            default:
                break
            }
        }
        return true
    }

    private static func isSafeMathStyledChar(_ ch: Character) -> Bool {
        guard ch.unicodeScalars.count == 1, let u = ch.unicodeScalars.first?.value else { return false }
        if (0x41...0x5A).contains(u) || (0x61...0x7A).contains(u) || (0x30...0x39).contains(u) || u == 0x2E { return true }
        if (0x0391...0x03A9).contains(u) && u != 0x03A2 { return true }
        if (0x03B1...0x03C9).contains(u) { return true }
        return [0x03F5, 0x03D1, 0x03F0, 0x03D5, 0x03F1, 0x03D6].contains(u)
    }
}
