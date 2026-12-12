import Foundation

/// Les fenêtres de Space n'ont plus qu'un style, les cartes (décision du propriétaire du 2026-11-10, remplace Q58). Au
/// lancement, les réglages devenus inutiles sont effacés : le choix Sidebar Style, les réglages cachés de la maquette et
/// la largeur retenue par l'ancienne barre Standard (`NSSplitView`). Sans rien à effacer, rien ne change.
public enum LegacySidebarKeys {
    static let keys = [
        "sidebarStyle",
        "SuperDownEssaiBarreFlottante",
        "SuperDownEssaiRepli",
        "NSSplitView Subview Frames SuperDownSpaceSplit",
    ]

    public static func erase(from defaults: UserDefaults) {
        for key in keys where defaults.object(forKey: key) != nil { defaults.removeObject(forKey: key) }
    }
}
