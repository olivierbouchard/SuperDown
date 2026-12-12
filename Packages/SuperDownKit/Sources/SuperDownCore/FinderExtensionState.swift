import Foundation

/// L'état de l'extension Finder tel que le Finder le voit, lu dans la sortie de
/// `pluginkit -m -v -i <identifiant de l'app>.FinderSync`.
///
/// Plusieurs copies de SuperDown (une vieille dans Downloads…) inscrivent chacune la même extension. `pluginkit`
/// n'en élit qu'une, la version la plus haute (au hasard entre versions égales) : c'est son menu que montre le
/// Finder, et `pluginkit -e use` change le choix de toutes. `FIFinderSyncController.isExtensionEnabled`, lui, ne
/// parle que de la copie de l'app qui le demande : il disait « éteint » alors que le Finder montrait le menu d'une
/// autre copie (Q34). L'interrupteur suit donc la copie élue.
public struct FinderExtensionState: Sendable, Equatable {
    /// La copie élue est activée (« + ») : le Finder montre « Open in SuperDown ».
    public var enabled: Bool
    /// L'app d'une autre copie quand c'est son extension que le Finder utilise (« ~ » pour la maison) ; `nil` si c'est
    /// la nôtre ou s'il n'y en a aucune.
    public var otherCopy: String?

    public init(enabled: Bool, otherCopy: String? = nil) {
        self.enabled = enabled
        self.otherCopy = otherCopy
    }

    /// `electedListing` : la sortie de `pluginkit -m -v -i <id>` (sans `-A -D` : seulement la copie élue). Chaque
    /// ligne commence par le choix (« + », « - », espace…) et finit, après la dernière tabulation, par le chemin de
    /// l'`.appex`. `ownAppex` : le chemin de l'extension de cette app.
    public static func parse(electedListing: String, ownAppex: String, home: String) -> FinderExtensionState {
        guard let line = electedListing.split(separator: "\n").first(where: { $0.hasSuffix(".appex") && $0.contains("\t") }),
              let path = line.split(separator: "\t").last.map(String.init) else {
            return FinderExtensionState(enabled: false)
        }
        let enabled = line.first == "+"
        guard standardized(path) != standardized(ownAppex) else { return FinderExtensionState(enabled: enabled) }
        return FinderExtensionState(enabled: enabled, otherCopy: abbreviated(appPath(of: path), home: home))
    }

    private static func standardized(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    /// `/…/X.app/Contents/PlugIns/Y.appex` → `/…/X.app`.
    private static func appPath(of appex: String) -> String {
        guard let range = appex.range(of: "/Contents/PlugIns/", options: .backwards) else { return appex }
        return String(appex[..<range.lowerBound])
    }

    private static func abbreviated(_ path: String, home: String) -> String {
        let home = home.hasSuffix("/") ? String(home.dropLast()) : home
        guard !home.isEmpty, path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }
}
