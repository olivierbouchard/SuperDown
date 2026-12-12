import Foundation
import UniformTypeIdentifiers

/// Les familles de fichiers que la barre latérale sait montrer (Settings › Viewers) : par Quick Look, ou par la
/// visionneuse de diagrammes Mermaid de SuperDown (Q216).
public enum ViewerFamily: String, CaseIterable, Sendable {
    case images, pdf, office, media, text, diagrams

    /// Extensions des diagrammes Mermaid (Q216) : macOS ne leur connaît pas de type.
    static let diagramExtensions: Set<String> = ["mmd", "mermaid"]

    /// Extensions des documents Office (Microsoft et iWork) : leurs types système ne se rangent pas par conformité
    /// (un `.rtf` est aussi du texte), on les reconnaît d'abord par ici.
    static let officeExtensions: Set<String> = ["doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "rtf"]

    /// La famille d'un type, ou `nil` s'il n'en a pas.
    public static func family(of type: UTType) -> ViewerFamily? {
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .images }
        if type.conforms(to: .audiovisualContent) { return .media }
        if type.conforms(to: .text) || type.conforms(to: .sourceCode) { return .text }
        return nil
    }

    /// La famille d'un fichier, d'après son extension (le contenu n'est pas lu).
    public static func family(of url: URL) -> ViewerFamily? {
        let ext = url.pathExtension.lowercased()
        if officeExtensions.contains(ext) { return .office }
        if diagramExtensions.contains(ext) { return .diagrams }
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return nil }
        return family(of: type)
    }

    /// Règle pure : un fichier dont la famille a sa visionneuse cochée s'affiche en couleur ordinaire ;
    /// les autres (famille décochée ou sans visionneuse) restent pâles.
    public static func isPale(url: URL, enabled: Set<ViewerFamily>) -> Bool {
        guard let fam = family(of: url), enabled.contains(fam) else { return true }
        return false
    }
}

/// Ce que la fenêtre montre pour un autre fichier : l'aperçu Quick Look, le diagramme Mermaid dessiné (Q216), ou une
/// page simple (icône, nom, taille).
public enum ViewerChoice: Equatable, Sendable {
    case quickLook, diagram, simplePage

    public static func choice(for url: URL, enabled: Set<ViewerFamily>) -> ViewerChoice {
        guard let family = ViewerFamily.family(of: url), enabled.contains(family) else { return .simplePage }
        return family == .diagrams ? .diagram : .quickLook
    }
}

/// Les cases de Settings › Viewers : toutes cochées d'office. On retient les familles décochées.
public struct ViewerSettings: Sendable {
    nonisolated(unsafe) private let defaults: UserDefaults
    static let key = "disabledViewers"

    public init(defaults: UserDefaults = AppDefaults.current) { self.defaults = defaults }

    private var disabled: Set<String> {
        Set(defaults.stringArray(forKey: Self.key) ?? [])
    }

    public var enabled: Set<ViewerFamily> {
        let off = disabled
        return Set(ViewerFamily.allCases.filter { !off.contains($0.rawValue) })
    }

    public func isEnabled(_ family: ViewerFamily) -> Bool { !disabled.contains(family.rawValue) }

    public mutating func set(_ family: ViewerFamily, enabled on: Bool) {
        var off = disabled
        if on { off.remove(family.rawValue) } else { off.insert(family.rawValue) }
        defaults.set(off.sorted(), forKey: Self.key)
    }
}
