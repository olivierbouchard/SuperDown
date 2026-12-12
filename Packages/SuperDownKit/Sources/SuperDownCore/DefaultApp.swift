import Foundation
import UniformTypeIdentifiers

public enum DefaultApp {
    /// Le type UTType des fichiers Markdown (.md).
    public static var markdownContentType: UTType {
        UTType("net.daringfireball.markdown") ?? UTType(filenameExtension: "md") ?? .plainText
    }

    /// Les types UTType reconnus pour les fichiers Markdown.
    public static var markdownContentTypes: [UTType] {
        var types: [UTType] = []
        if let t1 = UTType("net.daringfireball.markdown") { types.append(t1) }
        if let t2 = UTType(filenameExtension: "md"), !types.contains(t2) { types.append(t2) }
        if types.isEmpty { types.append(.plainText) }
        return types
    }

    /// Détermine si l'application par défaut pour ouvrir les fichiers markdown est SuperDown,
    /// d'après l'URL ou l'identifiant de bundle de l'application déclarée.
    public static func isDefault(
        defaultAppURL: URL?,
        bundleURL: URL,
        bundleIdentifier: String?,
        bundleIdentifierReader: (URL) -> String? = { Bundle(url: $0)?.bundleIdentifier }
    ) -> Bool {
        guard let defaultAppURL else { return false }
        if defaultAppURL.standardizedFileURL.resolvingSymlinksInPath() == bundleURL.standardizedFileURL.resolvingSymlinksInPath() {
            return true
        }
        if let bundleIdentifier,
           let defaultID = bundleIdentifierReader(defaultAppURL) {
            return defaultID == bundleIdentifier
        }
        return false
    }
}
