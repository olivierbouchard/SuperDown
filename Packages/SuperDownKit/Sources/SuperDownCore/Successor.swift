#if os(macOS)
import Foundation
import Security

/// Le passage de l'app à un nouvel identifiant (Q225). L'identifiant fait partie de l'exigence de signature : une app
/// n'accepte en mise à jour que le même identifiant signé par le même certificat (`Updater`). Une **version pont**,
/// compilée avec l'identifiant suivant (`SUPERDOWN_SUCCESSOR_BUNDLE_ID` de Local.xcconfig, clé
/// `SuperDownSuccessorBundleID` de l'Info.plist), accepte aussi cet identifiant, toujours avec le même certificat, et
/// recopie ses préférences (Spaces, réglages) dans le domaine du nouvel identifiant, avec ce que macOS rattache à
/// l'identifiant et que l'app suivante refait une fois (app par défaut des .md, ouverture à la connexion).
/// L'app suivante ne connaît pas l'ancien identifiant : rien de lui ne reste dans le code ni dans l'app.
public enum Successor {
    /// La clé de l'Info.plist qui donne l'identifiant suivant (vide hors version pont).
    public static let infoKey = "SuperDownSuccessorBundleID"
    /// Repris par l'app suivante, une fois : l'ancienne app était l'app par défaut des fichiers Markdown.
    public static let wasDefaultMarkdownAppKey = "SuperDownCarriedOverDefaultMarkdownApp"
    /// Repris par l'app suivante, une fois : l'ancienne app s'ouvrait à la connexion.
    public static let wasLoginItemKey = "SuperDownCarriedOverLoginItem"

    /// L'identifiant suivant de cette copie de l'app, ou `nil` (pas une version pont).
    public static var bundleID: String? {
        bundleID(from: Bundle.main.object(forInfoDictionaryKey: infoKey), current: Bundle.main.bundleIdentifier)
    }

    /// Un identifiant valide (lettres, chiffres, `-`, séparés par des points) et différent de l'actuel, sinon `nil`
    /// (clé absente, vide, variable non remplacée). Rien qui puisse modifier le texte d'une exigence.
    static func bundleID(from value: Any?, current: String?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              text != current,
              text.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ part in
                  !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }) else { return nil }
        return text
    }

    /// Le texte d'une exigence de signature où `identifier "<actuel>"` devient « l'actuel ou le suivant » ; le reste
    /// (le certificat) ne change pas. `nil` si l'exigence ne nomme pas exactement l'identifiant actuel.
    static func widen(_ requirement: String, current: String, successor: String) -> String? {
        let named = "identifier \"\(current)\""
        guard let range = requirement.range(of: named) else { return nil }
        return requirement.replacingCharacters(in: range, with: "(\(named) or identifier \"\(successor)\")")
    }

    /// L'exigence à imposer aux mises à jour : celle de l'app, élargie à l'identifiant suivant s'il y en a un.
    /// Sans identifiant suivant, ou si l'élargissement échoue, l'exigence de l'app telle quelle.
    static func requirement(widening own: SecRequirement, current: String?, successor: String?) -> SecRequirement {
        guard let current, let successor else { return own }
        var text: CFString?
        guard SecRequirementCopyString(own, [], &text) == errSecSuccess, let text,
              let widened = widen(text as String, current: current, successor: successor) else { return own }
        var result: SecRequirement?
        guard SecRequirementCreateWithString(widened as CFString, [], &result) == errSecSuccess, let result else { return own }
        return result
    }

    /// Remplace le domaine de préférences `to` par une copie de `from`, plus `adding`. Faux, sans rien toucher, si
    /// `from` est vide.
    @discardableResult
    public static func copyPreferences(from: String, to: String, adding extra: [String: Any]) -> Bool {
        guard var domain = UserDefaults.standard.persistentDomain(forName: from), !domain.isEmpty else { return false }
        domain.merge(extra) { _, new in new }
        UserDefaults.standard.setPersistentDomain(domain, forName: to)
        return CFPreferencesAppSynchronize(to as CFString)
    }

    /// Ce que l'app suivante refait une fois.
    public struct CarriedOver: Equatable, Sendable {
        public let wasDefaultMarkdownApp: Bool
        public let wasLoginItem: Bool
    }

    /// Lit puis retire ce que l'ancienne app a laissé ; `nil` s'il n'y a rien.
    public static func takeCarriedOver(from defaults: UserDefaults) -> CarriedOver? {
        guard defaults.object(forKey: wasDefaultMarkdownAppKey) != nil || defaults.object(forKey: wasLoginItemKey) != nil
        else { return nil }
        let result = CarriedOver(wasDefaultMarkdownApp: defaults.bool(forKey: wasDefaultMarkdownAppKey),
                                 wasLoginItem: defaults.bool(forKey: wasLoginItemKey))
        defaults.removeObject(forKey: wasDefaultMarkdownAppKey)
        defaults.removeObject(forKey: wasLoginItemKey)
        return result
    }
}
#endif
