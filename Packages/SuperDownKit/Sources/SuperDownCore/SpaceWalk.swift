import Foundation

/// Les dossiers que **tous les parcours d'un Space** sautent (décision Q192, 2026-12-08) : dépendances et
/// compilation. Dans un dossier de code (`~/Documents/Code` : 1,49 million d'éléments), ils font 95 % des éléments et
/// 91 % des pages (README de dépendances) ; une recherche sans résultat y passait 31 s. Une seule règle pour la recherche
/// de la barre latérale, ⇧⌘F, les liens `[[…]]` et `![[…]]`, les liens entrants, le choix de page, la mise à jour des
/// liens et le filtre par type. La barre latérale, elle, montre toujours ces dossiers (`Library.children` n'y passe pas).
/// Les dossiers cachés (`.git`, `.build`…) sont déjà sautés par chaque parcours.
public enum SpaceWalk {
    /// Les noms sautés, tels quels (casse comprise : un dossier de notes « Build » n'est pas sauté).
    public static let skippedFolderNames: Set<String> = [
        "node_modules", "build", ".build", "vendor", "target", "dist", "DerivedData", "Pods",
    ]
    /// Les dossiers en `.noindex` (que Spotlight n'indexe pas non plus : compilation de Xcode et des scripts).
    public static let skippedFolderSuffix = ".noindex"

    /// Un dossier de ce nom est sauté par les parcours.
    public static func skips(folderNamed name: String) -> Bool {
        skippedFolderNames.contains(name) || name.hasSuffix(skippedFolderSuffix) && name.count > skippedFolderSuffix.count
    }

    /// Ce dossier est sauté par les parcours : son nom est sauté, et il n'a pas de page du même nom à côté. Avec
    /// `build.md`, `build/` est le dossier des sous-pages de cette page (Q205, 2026-12-08) : il est parcouru. Le disque
    /// n'est lu que pour un nom sauté.
    public static func skips(folderAt url: URL) -> Bool {
        skips(folderNamed: url.lastPathComponent) && !hasCompanionPage(url)
    }

    /// Une page du même nom que ce dossier est à côté de lui (`build.md` pour `build/`).
    static func hasCompanionPage(_ folder: URL) -> Bool {
        let base = folder.deletingLastPathComponent()
        let name = folder.lastPathComponent
        return Library.pageExtensions.contains {
            FileManager.default.fileExists(atPath: base.appendingPathComponent(name + "." + $0).path)
        }
    }

    /// Ce chemin, relatif au dossier `root` du Space (`parts`, ses composants), est dans un dossier sauté ;
    /// `lastIsFolder` : le dernier composant est lui-même un dossier (sinon c'est un fichier, jugé par ses seuls
    /// dossiers parents).
    public static func skips<S: StringProtocol>(relativePath parts: [S], lastIsFolder: Bool, root: URL) -> Bool {
        let count = lastIsFolder ? parts.count : parts.count - 1
        guard count > 0 else { return false }
        var url = root
        for part in parts.prefix(count) {
            url.appendPathComponent(String(part), isDirectory: true)
            if skips(folderAt: url) { return true }
        }
        return false
    }
}
