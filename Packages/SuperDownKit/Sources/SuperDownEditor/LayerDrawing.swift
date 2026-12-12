import AppKit

/// Le dessin des calques par AppKit : processeur ou carte graphique.
///
/// Sous macOS 26, AppKit enregistre le dessin de chaque calque (contexte « display list ») et le rejoue soit sur le
/// processeur, soit sur la carte graphique (réglage interne `NSViewCanUseGPUAcceleration`, non documenté : s'il
/// disparaît, rien ne plante). Mesuré sur le second Mac (60 Hz, Q46) : même fluidité dans les deux cas, mais le rejeu
/// par la carte graphique ajoute ~50 Mo de mémoire graphique pendant les séances (défilé, glisser) : pics doublés
/// (document long 131 au lieu de 64 Mo), +6 à 13 Mo ensuite. Sur un écran à 120 Hz (MacBook Pro), le dessin par le
/// processeur fait saccader la barre d'insertion et retarde le pointeur (Q45) : l'app choisit donc la carte graphique
/// dès qu'un écran dépasse 60 Hz. Un réglage posé par `defaults write <identifiant de l'app>
/// NSViewCanUseGPUAcceleration -bool …` l'emporte toujours (il n'est qu'enregistré ici).
public enum LayerDrawing {
    /// Carte graphique seulement au-delà de 60 Hz (0 : écran inconnu, processeur comme avant).
    public static func usesGPU(fastestDisplayHz hz: Int) -> Bool { hz > 60 }

    /// Le plus rapide des écrans branchés, en images par seconde.
    public static func fastestDisplayHz() -> Int { NSScreen.screens.map(\.maximumFramesPerSecond).max() ?? 0 }

    /// À appeler au tout début du lancement : AppKit lit le réglage une seule fois, au premier dessin d'un calque.
    public static func registerDefaults(_ defaults: UserDefaults = .standard, fastestDisplayHz hz: Int = fastestDisplayHz()) {
        // Un vrai booléen : AppKit ignore une chaîne (« NO » passé en argument au lancement, par exemple).
        defaults.register(defaults: ["NSViewCanUseGPUAcceleration": usesGPU(fastestDisplayHz: hz)])
    }
}
