import Foundation

/// Règle pure : décide si un brouillon jamais enregistré (restauré depuis Autosave Information)
/// doit être rouvert au lancement.
public enum DraftRestore {
    /// Au lancement, un brouillon jamais enregistré n'est rouvert que s'il contient du texte.
    /// Vide, ou seulement des espaces, tabulations, retours à la ligne ou BOM Unicode : ne pas rouvrir.
    public static func shouldReopen(text: String) -> Bool {
        var s = text
        if s.starts(with: "\u{FEFF}") {
            s.removeFirst()
        }
        return !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
