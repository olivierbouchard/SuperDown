#if os(macOS)
import CryptoKit
import Foundation
import Security

/// Ce que le manifeste des mises à jour annonce (`latest.json` de la dernière release GitHub, écrit par `outils/publier.sh`).
public struct UpdateManifest: Codable, Equatable, Sendable {
    public let version: String
    public let url: URL
    public let sha256: String
    public let minimumSystemVersion: String
    public let notes: String

    public init(version: String, url: URL, sha256: String, minimumSystemVersion: String, notes: String) {
        self.version = version
        self.url = url
        self.sha256 = sha256
        self.minimumSystemVersion = minimumSystemVersion
        self.notes = notes
    }
}

/// Pourquoi une mise à jour n'a pas été installée (les textes sont dans l'app, traduits).
public enum UpdateError: Error, Equatable {
    case checksum, signature(String), notNewer, notFound, unsigned, failed(String)
    /// Cette copie a été compilée sans adresse de mises à jour (clé `SuperDownUpdateURL` vide).
    case notConfigured
}

/// Les mises à jour automatiques, sur le modèle de deux autres apps (guide des apps du propriétaire, chapitre 6).
/// Les fichiers sont publics (releases du dépôt GitHub, Q225) ; la sécurité est ici : une version n'est installée que si son
/// empreinte SHA-256 est celle annoncée, si elle est plus récente, et surtout si elle est **signée par le même
/// certificat que l'app qui tourne** (« SuperDown Dev », dont la clé n'existe que dans le Trousseau du propriétaire).
public enum Updater {
    /// La clé de l'Info.plist qui donne l'adresse du manifeste. Elle vient de `SUPERDOWN_UPDATE_URL`
    /// (`Local.xcconfig`, non versionné) ; vide dans le modèle : l'app ne cherche alors aucune mise à jour.
    public static let infoKey = "SuperDownUpdateURL"

    /// L'adresse du manifeste de cette copie de l'app, ou `nil` si elle a été compilée sans adresse.
    public static var manifestURL: URL? { manifestURL(from: Bundle.main.object(forInfoDictionaryKey: infoKey)) }

    /// Une copie sans adresse ne cherche pas de mise à jour (ni au lancement, ni par le menu).
    public static var isConfigured: Bool { manifestURL != nil }

    /// La valeur de la clé `SuperDownUpdateURL` : une adresse `https://` complète, sinon `nil` (clé absente, vide,
    /// variable non remplacée, ou adresse coupée par le piège du `//` des fichiers `.xcconfig`).
    static func manifestURL(from value: Any?) -> URL? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let url = URL(string: text), url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }
    static let tempPrefix = "superdown-update-"

    public static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// « 0.10.0 » est plus récente que « 0.9.1 » (comparaison des nombres, pas des caractères).
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        candidate.compare(current, options: .numeric) == .orderedDescending
    }

    /// Le manifeste annonce une version à installer : plus récente, et pour ce macOS (`system` : « 26.4.1 »).
    public static func isApplicable(_ manifest: UpdateManifest, current: String, system: String) -> Bool {
        isNewer(manifest.version, than: current) && !isNewer(manifest.minimumSystemVersion, than: system)
    }

    // MARK: Vérifier

    /// Le manifeste du serveur, s'il annonce une version plus récente et compatible avec ce macOS.
    /// Sans adresse configurée : `UpdateError.notConfigured`, sans rien lire.
    public static func check(current: String = currentVersion) async throws -> UpdateManifest? {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let system = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        return try await check(manifestURL: manifestURL, current: current, system: system) { url in
            try await run("/usr/bin/curl", ["-sS", "--fail", "-L", "--max-time", "20", "--proto", "=https",
                                            "--proto-redir", "=https", url.absoluteString])
        }
    }

    static func check(manifestURL: URL?, current: String, system: String,
                      fetch: (URL) async throws -> Data) async throws -> UpdateManifest? {
        guard let manifestURL else { throw UpdateError.notConfigured }
        return try await check(current: current, system: system) { try await fetch(manifestURL) }
    }

    static func check(current: String, system: String, read: () async throws -> Data) async throws -> UpdateManifest? {
        let manifest = try JSONDecoder().decode(UpdateManifest.self, from: try await read())
        return isApplicable(manifest, current: current, system: system) ? manifest : nil
    }

    /// Une lecture réussie fait autorité, même sans mise à jour ; une erreur conserve la version connue.
    public static func manifestForOffer(_ saved: UpdateManifest,
                                        check: () async throws -> UpdateManifest? = { try await Updater.check() }) async -> UpdateManifest? {
        do { return try await check() } catch { return saved }
    }

    // MARK: Télécharger et contrôler

    /// Télécharge le zip (avec curl : pas de marque de quarantaine, donc pas d'alerte de Gatekeeper), contrôle
    /// l'empreinte, décompresse, contrôle la version et la signature, et renvoie la nouvelle app.
    public static func prepare(_ manifest: UpdateManifest, current: String = currentVersion) async throws -> URL {
        let requirement = try designatedRequirementOfThisApp()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(tempPrefix + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let zip = folder.appendingPathComponent("SuperDown.zip")
            _ = try await run("/usr/bin/curl", ["-sS", "--fail", "-L", "--max-time", "300", "--proto", "=https",
                                                "--proto-redir", "=https", "-o", zip.path, manifest.url.absoluteString])
            return try await unpack(zip, expecting: manifest.sha256, current: current, requirement: requirement,
                                    into: folder.appendingPathComponent("contents"))
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// Le zip téléchargé : empreinte, décompression, version plus récente, signature. Rend la nouvelle app.
    static func unpack(_ zip: URL, expecting sha256: String, current: String, requirement: SecRequirement,
                       into contents: URL) async throws -> URL {
        guard try checksum(of: zip) == sha256.lowercased() else { throw UpdateError.checksum }
        _ = try await run("/usr/bin/ditto", ["-x", "-k", zip.path, contents.path])
        guard let app = findApp(in: contents) else { throw UpdateError.notFound }
        let version = Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        guard isNewer(version, than: current) else { throw UpdateError.notNewer }
        try verifySignature(app, requirement: requirement)
        return app
    }

    static func checksum(of file: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
    }

    /// La première app, à n'importe quelle profondeur ; un lien symbolique est ignoré (le zip ne doit pas pouvoir
    /// désigner une app ailleurs sur le disque).
    static func findApp(in folder: URL) -> URL? {
        let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey])
        while let url = walk?.nextObject() as? URL {
            let link = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? true
            if url.pathExtension == "app", !link { return url }
        }
        return nil
    }

    /// Efface les dossiers temporaires des mises à jour passées (appelé au lancement, donc aussi par la
    /// nouvelle version juste installée).
    public static func cleanUp() {
        let tmp = FileManager.default.temporaryDirectory
        for url in (try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)) ?? []
        where url.lastPathComponent.hasPrefix(tempPrefix) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// La signature est valide (tout le paquet, strictement, comme `codesign --verify --strict`) et satisfait
    /// l'exigence (même certificat). `kSecCSRestrictSymlinks` refuse un lien qui sort de l'app : sans lui, la
    /// validation « stricte » l'accepte (absent du code des deux autres apps, constaté le 2026-10-18).
    static func verifySignature(_ app: URL, requirement: SecRequirement) throws {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else {
            throw UpdateError.signature("unreadable")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode
                                | kSecCSRestrictSymlinks)
        let status = SecStaticCodeCheckValidity(code, flags, requirement)
        guard status == errSecSuccess else {
            throw UpdateError.signature((SecCopyErrorMessageString(status, nil) as String?) ?? "\(status)")
        }
    }

    /// L'exigence désignée de l'app qui tourne : son identifiant et son certificat (« SuperDown Dev »). Dans une
    /// version pont (Q225), l'identifiant suivant est accepté aussi, toujours avec le même certificat (`Successor`).
    static func designatedRequirementOfThisApp() throws -> SecRequirement {
        Successor.requirement(widening: try ownDesignatedRequirement(), current: Bundle.main.bundleIdentifier,
                              successor: Successor.bundleID)
    }

    private static func ownDesignatedRequirement() throws -> SecRequirement {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var requirement: SecRequirement?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopyDesignatedRequirement(staticCode, [], &requirement) == errSecSuccess, let requirement else {
            throw UpdateError.unsigned
        }
        return requirement
    }

    /// Lance un programme et rend sa sortie ; échec si son code de sortie n'est pas 0.
    static func run(_ program: String, _ arguments: [String]) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: program)
            process.arguments = arguments
            let output = Pipe(), errors = Pipe()
            process.standardOutput = output
            process.standardError = errors
            process.terminationHandler = { p in
                let data = output.fileHandleForReading.readDataToEndOfFile()
                if p.terminationStatus == 0 {
                    continuation.resume(returning: data)
                } else {
                    let message = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    continuation.resume(throwing: UpdateError.failed(message.isEmpty ? "\(program) \(p.terminationStatus)" : message))
                }
            }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
    }
}
#endif
