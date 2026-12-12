import Foundation
import Security
import Testing
@testable import SuperDownCore

/// Les mises à jour : rien n'est installé qui ne soit annoncé, plus récent et signé comme l'app qui tourne.
/// Les apps des tests sont fabriquées sur place (un exécutable du système, signé ad hoc avec un identifiant donné).
@Suite struct MisesAJourTests {
    let dossier = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-maj-\(UUID().uuidString)")

    @Test func propositionRelitLeManifeste() async throws {
        let ancien = Data(#"{"version":"0.3.2","url":"https://example.com/0.3.2.zip","sha256":"ab","minimumSystemVersion":"26.0","notes":"Ancienne"}"#.utf8)
        let nouveau = Data(#"{"version":"0.3.3","url":"https://example.com/0.3.3.zip","sha256":"cd","minimumSystemVersion":"26.0","notes":"Nouvelle"}"#.utf8)
        var lectures = 0
        let lire: () async throws -> Data = {
            lectures += 1
            return lectures == 1 ? ancien : nouveau
        }
        let garde = try await Updater.check(current: "0.3.0", system: "26.0", read: lire)!
        let propose = await Updater.manifestForOffer(garde) {
            try await Updater.check(current: "0.3.0", system: "26.0", read: lire)
        }
        #expect(lectures == 2)
        #expect(propose?.version == "0.3.3")
        #expect(propose?.url.lastPathComponent == "0.3.3.zip")
        #expect(propose?.notes == "Nouvelle")
    }

    @Test func propositionSansMiseAJour() async throws {
        let garde = UpdateManifest(version: "0.3.2", url: URL(string: "https://example.com/a.zip")!, sha256: "ab",
                                   minimumSystemVersion: "26.0", notes: "")
        let donnees = Data(#"{"version":"0.3.0","url":"https://example.com/a.zip","sha256":"ab","minimumSystemVersion":"26.0","notes":""}"#.utf8)
        let propose = await Updater.manifestForOffer(garde) {
            try await Updater.check(current: "0.3.0", system: "26.0") { donnees }
        }
        #expect(propose == nil)
    }

    @Test func propositionHorsLigneGardeLaVersion() async {
        let garde = UpdateManifest(version: "0.3.2", url: URL(string: "https://example.com/a.zip")!, sha256: "ab",
                                   minimumSystemVersion: "26.0", notes: "Ancienne")
        let propose = await Updater.manifestForOffer(garde) { throw URLError(.notConnectedToInternet) }
        #expect(propose == garde)
    }

    /// `<nom>.app` en version `version`, signée ad hoc sous l'identifiant `identifiant`, dans `dans`.
    func app(_ nom: String, version: String, identifiant: String, dans: URL, lienVers: String? = nil) throws -> URL {
        let app = dans.appendingPathComponent(nom + ".app")
        let macos = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: macos.appendingPathComponent(nom).path)
        let plist: [String: Any] = ["CFBundleIdentifier": identifiant, "CFBundleExecutable": nom,
                                    "CFBundleShortVersionString": version, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        if let lienVers {
            let resources = app.appendingPathComponent("Contents/Resources")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(atPath: resources.appendingPathComponent("lien").path,
                                                       withDestinationPath: lienVers)
        }
        try lance("/usr/bin/codesign", ["-f", "-s", "-", "--identifier", identifiant, app.path])
        return app
    }

    /// Un zip comme celui de `outils/distribuer.sh` : un dossier avec l'app dedans.
    func zip(de app: URL) throws -> URL {
        let zip = dossier.appendingPathComponent("paquet-\(UUID().uuidString).zip")
        try lance("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.deletingLastPathComponent().path, zip.path])
        return zip
    }

    func lance(_ programme: String, _ arguments: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: programme)
        p.arguments = arguments
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw UpdateError.failed(programme) }
    }

    func exigence(_ identifiant: String) -> SecRequirement {
        var r: SecRequirement?
        SecRequirementCreateWithString("identifier \"\(identifiant)\"" as CFString, [], &r)
        return r!
    }

    func deballe(_ zip: URL, empreinte: String? = nil, actuelle: String = "0.2.0",
                 identifiant: String = "com.example.superdown") async throws -> URL {
        try await Updater.unpack(zip, expecting: empreinte ?? Updater.checksum(of: zip), current: actuelle,
                                 requirement: exigence(identifiant),
                                 into: dossier.appendingPathComponent("contenu-\(UUID().uuidString)"))
    }

    @Test func comparaisonDesVersions() {
        #expect(Updater.isNewer("0.2.10", than: "0.2.9"))
        #expect(Updater.isNewer("0.3.0", than: "0.2.9"))
        #expect(!Updater.isNewer("0.2.0", than: "0.2.0"))
        #expect(!Updater.isNewer("0.1.9", than: "0.2.0"))
        let m = UpdateManifest(version: "0.2.1", url: URL(string: "https://example.com/a.zip")!, sha256: "",
                               minimumSystemVersion: "26.0", notes: "")
        #expect(Updater.isApplicable(m, current: "0.2.0", system: "26.4.1"))
        #expect(!Updater.isApplicable(m, current: "0.2.1", system: "26.4.1"), "pas plus récente")
        #expect(!Updater.isApplicable(m, current: "0.2.0", system: "15.7"), "macOS trop ancien")
    }

    @Test func versionValideInstallee() async throws {
        let source = dossier.appendingPathComponent("source/SuperDown")
        let nouvelle = try app("SuperDown", version: "0.2.1", identifiant: "com.example.superdown", dans: source)
        let trouvee = try await deballe(try zip(de: nouvelle))
        #expect(trouvee.lastPathComponent == "SuperDown.app")
        #expect(Bundle(url: trouvee)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == "0.2.1")
        try? FileManager.default.removeItem(at: dossier)
    }

    @Test func refusees() async throws {
        defer { try? FileManager.default.removeItem(at: dossier) }
        let bonne = try zip(de: try app("SuperDown", version: "0.2.1", identifiant: "com.example.superdown",
                                        dans: dossier.appendingPathComponent("a/SuperDown")))
        await #expect(throws: UpdateError.checksum) { try await deballe(bonne, empreinte: String(repeating: "0", count: 64)) }
        await #expect(throws: UpdateError.notNewer) { try await deballe(bonne, actuelle: "0.2.1") }

        // Signée par un autre (autre identifiant) : refusée.
        let autre = try zip(de: try app("SuperDown", version: "0.2.1", identifiant: "com.example.autre",
                                        dans: dossier.appendingPathComponent("b/SuperDown")))
        await #expect { try await deballe(autre) } throws: { if case UpdateError.signature = $0 { true } else { false } }

        // Modifiée après la signature : refusée.
        let modifiee = try app("SuperDown", version: "0.2.1", identifiant: "com.example.superdown",
                               dans: dossier.appendingPathComponent("c/SuperDown"))
        let plist = modifiee.appendingPathComponent("Contents/Info.plist")
        try (try String(contentsOf: plist, encoding: .utf8) + "\n").write(to: plist, atomically: false, encoding: .utf8)
        await #expect { try await deballe(try zip(de: modifiee)) } throws: { if case UpdateError.signature = $0 { true } else { false } }

        // Signée, mais avec un lien qui sort de l'app : seule la validation stricte la refuse.
        let lien = try app("SuperDown", version: "0.2.1", identifiant: "com.example.superdown",
                           dans: dossier.appendingPathComponent("d/SuperDown"), lienVers: "/etc/hosts")
        await #expect { try await deballe(try zip(de: lien)) } throws: { if case UpdateError.signature = $0 { true } else { false } }
    }

    @Test func lienSymboliqueIgnore() throws {
        defer { try? FileManager.default.removeItem(at: dossier) }
        let d = dossier.appendingPathComponent("liens")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: d.appendingPathComponent("SuperDown.app"),
                                                   withDestinationURL: URL(fileURLWithPath: "/System/Applications/TextEdit.app"))
        #expect(Updater.findApp(in: d) == nil)
    }

    // MARK: Adresse des mises à jour (clé SuperDownUpdateURL de l'Info.plist, posée par Local.xcconfig)

    @Test func adresseLueDansInfoPlist() {
        let bonne = "https://updates.example.com/superdown/update/latest"
        #expect(Updater.manifestURL(from: bonne) == URL(string: bonne))
        #expect(Updater.manifestURL(from: "  \(bonne) ") == URL(string: bonne), "espaces autour ignorés")
    }

    /// Une copie compilée sans adresse (le modèle Local.example.xcconfig) ne cherche rien : pas d'adresse.
    @Test(arguments: [nil, "", "   ", "$(SUPERDOWN_UPDATE_URL)", "https:", "https:/", "https://",
                      "http://updates.example.com/superdown/update/latest", "updates.example.com/latest"] as [String?])
    func adresseAbsenteOuInvalide(_ valeur: String?) {
        #expect(Updater.manifestURL(from: valeur) == nil)
        #expect(Updater.manifestURL(from: 42) == nil, "pas une chaîne")
    }

    @Test func sansAdresseRienNEstLu() async {
        var lectures = 0
        await #expect(throws: UpdateError.notConfigured) {
            _ = try await Updater.check(manifestURL: nil, current: "0.3.0", system: "26.0") { _ in
                lectures += 1
                return Data()
            }
        }
        #expect(lectures == 0)
    }

    @Test func avecAdresseLeManifesteEstLuLa() async throws {
        let adresse = URL(string: "https://updates.example.com/superdown/update/latest")!
        var lue: URL?
        let donnees = Data(#"{"version":"0.3.3","url":"https://example.com/0.3.3.zip","sha256":"cd","minimumSystemVersion":"26.0","notes":""}"#.utf8)
        let m = try await Updater.check(manifestURL: adresse, current: "0.3.0", system: "26.0") { url in
            lue = url
            return donnees
        }
        #expect(lue == adresse)
        #expect(m?.version == "0.3.3")
    }
}
