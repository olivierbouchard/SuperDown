import Foundation
import UniformTypeIdentifiers

/// Élément présenté à l'extension FinderSync (fichier ou dossier).
public struct FinderSyncItem: Equatable, Sendable {
    public var url: URL
    public var isDirectory: Bool

    public init(url: URL, isDirectory: Bool) {
        self.url = url
        self.isDirectory = isDirectory
    }
}

/// Logique pure de l'extension Finder « Open in SuperDown » :
/// - Sélection éligible : dossiers, .md (et extensions markdown reconnues), .txt et fichiers de code ;
/// - Construction et analyse de l'URL `superdown://open?path=<chemin>` ;
/// - Réglage par défaut éteint.
public enum FinderSyncLogic {
    /// L'extension Finder est éteinte par défaut (décision du propriétaire).
    public static let defaultEnabled: Bool = false

    /// Vérifie si un élément est éligible pour le menu contextuel.
    public static func isEligible(_ item: FinderSyncItem) -> Bool {
        guard item.url.isFileURL else { return false }
        if item.isDirectory { return true }
        if DocumentKind(url: item.url) != nil {
            return true
        }
        let ext = item.url.pathExtension.lowercased()
        if ext == "mdown" || ext == "mkd" {
            return true
        }
        if let type = UTType(filenameExtension: ext),
           let mdType = UTType("net.daringfireball.markdown"),
           type.conforms(to: mdType) {
            return true
        }
        return false
    }

    /// La sélection n'affiche le menu que si elle est non vide et ne contient QUE des éléments éligibles.
    public static func isEligibleSelection(_ items: [FinderSyncItem]) -> Bool {
        guard !items.isEmpty else { return false }
        return items.allSatisfy { isEligible($0) }
    }

    /// Construit l'URL personnalisée `superdown://open?path=...` pour un ou plusieurs chemins.
    public static func makeOpenURL(paths: [String]) -> URL? {
        guard !paths.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "superdown"
        components.host = "open"
        components.queryItems = paths.map { URLQueryItem(name: "path", value: $0) }
        return components.url
    }

    /// Décode une URL `superdown://open?path=...` et extrait les chemins demandés.
    /// Renvoie nil si le schéma ou l'hôte sont incorrects, ou si aucun chemin valide n'est fourni.
    public static func parseOpenURL(_ url: URL) -> [String]? {
        guard url.scheme == "superdown", url.host == "open" else { return nil }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
              let queryItems = components.queryItems else {
            return nil
        }
        let paths = queryItems
            .filter { $0.name == "path" }
            .compactMap { $0.value }
            .filter { !$0.isEmpty }
        guard !paths.isEmpty else { return nil }
        return paths
    }
}
