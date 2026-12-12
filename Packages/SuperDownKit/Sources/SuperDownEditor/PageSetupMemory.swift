import AppKit
import SuperDownCore

/// La mise en page (File › Page Setup…) retenue d'un lancement à l'autre (Q142) : papier, orientation, marges et
/// échelle, dans les préférences de l'app. Une seule pour toute l'app (`NSPrintInfo.shared`), jamais écrite dans le
/// `.md`. Ni l'imprimante, ni les copies, ni le fichier d'un export : seulement la page.
public enum PageSetupMemory {
    /// La clé des préférences : un dictionnaire de nombres (et le nom du papier).
    public static let key = "PageSetup"

    /// Ce qui est retenu d'une mise en page.
    static func plist(_ info: NSPrintInfo) -> [String: Any] {
        var d: [String: Any] = [
            "paperWidth": Double(info.paperSize.width), "paperHeight": Double(info.paperSize.height),
            "orientation": Double(info.orientation.rawValue),
            "topMargin": Double(info.topMargin), "bottomMargin": Double(info.bottomMargin),
            "leftMargin": Double(info.leftMargin), "rightMargin": Double(info.rightMargin),
            "scale": Double(info.scalingFactor),
        ]
        if let name = info.paperName?.rawValue { d["paperName"] = name }
        return d
    }

    /// Retient la mise en page.
    public static func save(_ info: NSPrintInfo = .shared, to defaults: UserDefaults = AppDefaults.current) {
        defaults.set(plist(info), forKey: key)
    }

    /// Remet la mise en page retenue dans `info` (au lancement : `NSPrintInfo.shared`). Rien de retenu, ou une valeur
    /// abîmée (absente, pas un nombre, hors bornes, marges sans place pour le texte) : `info` garde ses valeurs par
    /// défaut, et la réponse est `false`.
    @discardableResult
    public static func restore(into info: NSPrintInfo = .shared, from defaults: UserDefaults = AppDefaults.current) -> Bool {
        guard let d = defaults.object(forKey: key) as? [String: Any] else { return false }
        func number(_ k: String, _ range: ClosedRange<Double>) -> CGFloat? {
            guard let n = d[k] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            let v = n.doubleValue
            return v.isFinite && range.contains(v) ? CGFloat(v) : nil
        }
        // Le papier : d'un pouce à près de 3 m de côté (les bornes de Page Setup sont bien en deçà).
        guard let width = number("paperWidth", 72...8_000), let height = number("paperHeight", 72...8_000),
              let o = number("orientation", 0...1), o == o.rounded(),
              let orientation = NSPrintInfo.PaperOrientation(rawValue: Int(o)),
              let top = number("topMargin", 0...8_000), let bottom = number("bottomMargin", 0...8_000),
              let left = number("leftMargin", 0...8_000), let right = number("rightMargin", 0...8_000),
              let scale = number("scale", 0.01...10),
              left + right < width - 36, top + bottom < height - 36 else { return false }
        // Dans cet ordre : l'orientation tourne le papier, le nom du papier garde l'orientation, la taille corrige un
        // papier sur mesure (son nom n'est pas connu d'un autre lancement).
        info.orientation = orientation
        if let name = d["paperName"] as? String, !name.isEmpty { info.paperName = NSPrinter.PaperName(name) }
        let size = NSSize(width: width, height: height)
        if abs(info.paperSize.width - size.width) > 0.5 || abs(info.paperSize.height - size.height) > 0.5 {
            info.paperSize = size
        }
        info.topMargin = top
        info.bottomMargin = bottom
        info.leftMargin = left
        info.rightMargin = right
        info.scalingFactor = scale
        return true
    }

    /// File › Page Setup… : le panneau de macOS sur la mise en page de toute l'app ; retenue si on la valide.
    public static func runSheet(on window: NSWindow) {
        NSPageLayout().beginSheet(using: NSPrintInfo.shared, on: window) { result in
            if result == .changed { save() }
        }
    }
}
