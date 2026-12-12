import AppKit
import SuperDownCore
import SuperDownEditor
import SuperDownSpace

nonisolated func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }

/// Les réglages de l'app, dans les préférences de son domaine.
enum Preferences {
    static let themeChanged = Notification.Name("SuperDownThemeChanged")
    private static var d: UserDefaults { .standard }

    static var fontSize: CGFloat {
        get {
            let v = d.double(forKey: "fontSize")
            return v >= 10 ? v : 16
        }
        set { d.set(Double(newValue), forKey: "fontSize"); themeDidChange() }
    }

    /// Editor › Font : Default (d'office), Serif ou Mono.
    static var font: EditorFont {
        get { EditorFont(rawValue: d.string(forKey: "font") ?? "") ?? .default }
        set { d.set(newValue.rawValue, forKey: "font"); themeDidChange() }
    }

    /// Editor › Width, et View › Full Width : Normal (d'office) ou toute la largeur, pour toutes les pages.
    static var fullWidth: Bool {
        get { d.bool(forKey: "fullWidth") }
        set { d.set(newValue, forKey: "fullWidth"); themeDidChange() }
    }

    /// Editor › Check spelling while typing, activé d'office.
    static var spellCheck: Bool {
        get { d.object(forKey: "spellCheck") as? Bool ?? true }
        set { d.set(newValue, forKey: "spellCheck"); themeDidChange() }
    }

    /// Editor › Smart quotes and dashes, désactivé d'office.
    static var smartPunctuation: Bool {
        get { d.bool(forKey: "smartPunctuation") }
        set { d.set(newValue, forKey: "smartPunctuation"); themeDidChange() }
    }

    /// Editor › Remote Images : images du web téléchargées dans les Spaces seulement (d'office), toujours ou jamais
    /// (décision Q100).
    static var remoteImages: RemoteImages {
        get { RemoteImages(stored: d.string(forKey: RemoteImages.key)) }
        set { d.set(newValue.rawValue, forKey: RemoteImages.key); themeDidChange() }
    }

    /// Spaces › When SuperDown opens : rouvrir les derniers Spaces (`nil`, d'office) ou toujours celui-ci.
    static var launchSpace: UUID? {
        get { d.string(forKey: "launchSpace").flatMap(UUID.init) }
        set { d.set(newValue?.uuidString ?? "", forKey: "launchSpace") }
    }

    /// Spaces › New pages (⌘N) go : à côté de la page ouverte (d'office) ou en haut du Space.
    static var newPagePlacement: NewPagePlacement {
        get { NewPagePlacement(rawValue: d.string(forKey: "newPagePlacement") ?? "") ?? .besideOpenPage }
        set {
            d.set(newValue.rawValue, forKey: "newPagePlacement")
            SpaceWindows.shared.newPagePlacement = newValue
        }
    }

    /// Spaces › Update links when pages are renamed or moved (Q152, 2/11) : oui d'office.
    static var updatesLinks: Bool {
        get { d.object(forKey: "updateLinksOnMove") as? Bool ?? true }
        set {
            d.set(newValue, forKey: "updateLinksOnMove")
            SpaceWindows.shared.updatesLinks = newValue
        }
    }

    /// Editor › Saving : quand les pages s'enregistrent toutes seules (Q93 : volumes réseau, Q96 : code et texte
    /// brut ; manuel d'office, ⌘S).
    static var savePolicy: SavePolicy {
        get { SavePolicy(defaults: d) }
        set {
            d.set(newValue.autosaveNetworkVolumes, forKey: SavePolicy.networkVolumesKey)
            d.set(newValue.autosaveCodeAndText, forKey: SavePolicy.codeAndTextKey)
            SpaceWindows.shared.savePolicy = newValue
        }
    }

    /// General › Show Other Files : afficher les autres fichiers dans la barre latérale des Spaces par défaut.
    static var showOtherFiles: Bool {
        get { SpaceStore.shared.defaultShowOtherFiles }
        set { SpaceStore.shared.defaultShowOtherFiles = newValue }
    }

    /// General › Show Hidden Files : afficher les fichiers cachés dans la barre latérale des Spaces par défaut.
    static var showHiddenFiles: Bool {
        get { SpaceStore.shared.defaultShowHiddenFiles }
        set { SpaceStore.shared.defaultShowHiddenFiles = newValue }
    }

    /// Viewers : les familles de fichiers montrées par Quick Look dans la fenêtre d'un Space (toutes, d'office).
    static var enabledViewers: Set<ViewerFamily> { ViewerSettings().enabled }

    static func setViewer(_ family: ViewerFamily, enabled: Bool) {
        var settings = ViewerSettings()
        settings.set(family, enabled: enabled)
        SpaceWindows.shared.enabledViewers = settings.enabled
    }

    static var theme: EditorTheme {
        EditorTheme(fontSize: fontSize, font: font, fullWidth: fullWidth, spellCheck: spellCheck,
                    smartPunctuation: smartPunctuation, remoteImages: remoteImages)
    }

    /// Toutes les fenêtres ouvertes prennent le nouveau thème : documents simples et Spaces.
    private static func themeDidChange() {
        NotificationCenter.default.post(name: themeChanged, object: nil)
        SpaceWindows.shared.applyTheme(theme)
        DocumentWindows.shared.theme = theme
    }
}

/// General › Appearance : comme macOS (d'office), clair ou sombre. En clair, la page a le fond adouci de
/// une autre app (`EditorTheme.pageBackground`).
enum AppAppearance: String, CaseIterable {
    case system = "", light, dark
    static let key = "appearance"

    static var current: AppAppearance { AppAppearance(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }

    var title: String {
        switch self {
        case .system: L("Same as macOS")
        case .light: L("Light")
        case .dark: L("Dark")
        }
    }

    static func apply() {
        NSApp.appearance = switch current {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// General › App Icon, comme une autre app : l'icône du Dock pendant que SuperDown est ouvert. Automatic (d'office) rend
/// celle du bundle (Icon Composer), qui suit le style d'icônes de macOS ; le Finder la garde toujours.
enum AppIconStyle: String, CaseIterable {
    case automatic, light, dark
    static let key = "appIconStyle"

    static var current: AppIconStyle { AppIconStyle(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .automatic }

    var title: String {
        switch self {
        case .automatic: L("Automatic")
        // Clés à part : l'icône est féminine en français (« Claire »).
        case .light: NSLocalizedString("Light (icon)", value: "Light", comment: "")
        case .dark: NSLocalizedString("Dark (icon)", value: "Dark", comment: "")
        }
    }

    /// L'image n'est lue que si elle sert ; `nil` remet celle du bundle.
    static func apply() {
        NSApp.applicationIconImage = switch current {
        case .automatic: nil
        case .light: NSImage(named: "AppIconLight")
        case .dark: NSImage(named: "AppIconDark")
        }
    }
}
