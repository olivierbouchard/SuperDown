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
        // Un nombre manquant compte pour 0 : sinon une app « 1.0 » se verrait proposer « 1.0.0 », c'est-à-dire elle-même.
        #expect(!Updater.isNewer("1.0.0", than: "1.0"))
        #expect(!Updater.isNewer("1.0", than: "1.0.0"))
        #expect(!Updater.isNewer("1", than: "1.0.0"))
        #expect(Updater.isNewer("1.0.1", than: "1.0"))
        #expect(Updater.isNewer("1.1", than: "1.0.9"))
        let m = UpdateManifest(version: "0.2.1", url: URL(string: "https://example.com/a.zip")!, sha256: "",
                               minimumSystemVersion: "26.0", notes: "")
        #expect(Updater.isApplicable(m, current: "0.2.0", system: "26.4.1"))
        #expect(!Updater.isApplicable(m, current: "0.2.1", system: "26.4.1"), "pas plus récente")
        #expect(!Updater.isApplicable(m, current: "0.2.0", system: "15.7"), "macOS trop ancien")
    }

    // MARK: Copie sur le disque déjà remplacée

    /// Une fausse app dont l'Info.plist annonce `version` (rien de signé : seul le fichier est lu).
    private func copie(_ version: String) throws -> (app: URL, plist: URL) {
        let app = dossier.appendingPathComponent("SuperDown.app")
        let plist = app.appendingPathComponent("Contents/Info.plist")
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": version], format: .xml, options: 0)
            .write(to: plist)
        return (app, plist)
    }

    @Test func copieSurLeDisqueComparee() throws {
        defer { try? FileManager.default.removeItem(at: dossier) }
        let (app, plist) = try copie("0.3.6")
        #expect(Updater.diskCopyIsCurrent(app, version: "0.3.6"))
        // `Bundle` garderait la version lue la première fois : le fichier, lui, a changé.
        _ = Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleShortVersionString")
        _ = try copie("0.3.7")
        #expect(!Updater.diskCopyIsCurrent(app, version: "0.3.6"))
        try Data("illisible".utf8).write(to: plist)
        #expect(!Updater.diskCopyIsCurrent(app, version: "0.3.6"))
        try FileManager.default.removeItem(at: plist)
        #expect(!Updater.diskCopyIsCurrent(app, version: "0.3.6"))
    }

    /// Paquet déjà remplacé par une autre version : rien n'est téléchargé, même pas un dossier temporaire créé.
    @Test func copieRemplaceeRienNEstTelecharge() async throws {
        defer { try? FileManager.default.removeItem(at: dossier) }
        let tmp = dossier.appendingPathComponent("tmp")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let m = UpdateManifest(version: "0.3.8", url: URL(string: "https://127.0.0.1:9/a.zip")!, sha256: "ab",
                               minimumSystemVersion: "26.0", notes: "")
        var telechargements = 0
        let telecharge: (URL, URL) async throws -> Void = { _, _ in telechargements += 1; throw UpdateError.failed("essai") }
        await #expect(throws: UpdateError.oldCopy) {
            try await Updater.prepare(m, current: "0.3.6", app: try copie("0.3.7").app, requirement: exigence("x"),
                                      temporary: tmp, download: telecharge)
        }
        #expect(telechargements == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: tmp.path).isEmpty)
        // Même version sur le disque : le téléchargement a lieu (ici il échoue, et le dossier temporaire est effacé).
        await #expect(throws: UpdateError.failed("essai")) {
            try await Updater.prepare(m, current: "0.3.6", app: try copie("0.3.6").app, requirement: exigence("x"),
                                      temporary: tmp, download: telecharge)
        }
        #expect(telechargements == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: tmp.path).isEmpty)
    }

    // MARK: Relance : le script qui attend la mort de l'ancien processus

    /// Un faux `open` : écrit le chemin reçu à côté de lui ; échoue les `echecs` premières fois.
    private func fauxOpen(echecs: Int = 0) throws -> URL {
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        let ouvre = dossier.appendingPathComponent("faux open")
        try Data("""
        #!/bin/sh
        d=$(dirname "$0"); n=$(cat "$d/essais" 2>/dev/null || echo 0); echo $((n + 1)) > "$d/essais"
        [ "$n" -ge \(echecs) ] || exit 1
        printf '%s' "$1" > "$d/chemin"
        """.utf8).write(to: ouvre)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ouvre.path)
        return ouvre
    }

    private func script(_ arguments: [String]) throws -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = arguments
        try p.run()
        return p
    }

    @Test func relanceAttendLaMortDuPid() throws {
        defer { try? FileManager.default.removeItem(at: dossier) }
        let ouvre = try fauxOpen(), chemin = dossier.appendingPathComponent("chemin")
        let ancien = Process()
        ancien.executableURL = URL(fileURLWithPath: "/bin/sleep")
        ancien.arguments = ["30"]
        try ancien.run()
        defer { if ancien.isRunning { ancien.terminate() } }
        // Un chemin piégé : collé dans la commande, il serait exécuté.
        let app = dossier.path + "/Super $(touch \(dossier.path)/pirate) ' \" Down.app"
        let relance = try script(Updater.relaunchArguments(app: app, pid: ancien.processIdentifier, open: ouvre.path))
        Thread.sleep(forTimeInterval: 1.5)
        #expect(!FileManager.default.fileExists(atPath: chemin.path), "rien ne s'ouvre tant que l'ancienne app vit")
        #expect(relance.isRunning)
        ancien.terminate()
        ancien.waitUntilExit()
        relance.waitUntilExit()
        #expect(relance.terminationStatus == 0)
        #expect(try String(contentsOf: chemin, encoding: .utf8) == app)
        #expect(!FileManager.default.fileExists(atPath: dossier.path + "/pirate"))
    }

    /// Juste après la fin de l'ancienne app, macOS peut encore refuser de l'ouvrir : on réessaie, sans insister sans fin.
    @Test func relanceReessaieSiLOuvertureEchoue() throws {
        defer { try? FileManager.default.removeItem(at: dossier) }
        let ouvre = try fauxOpen(echecs: 2)
        let relance = try script(Updater.relaunchArguments(app: "/A.app", pid: 99_999_999, open: ouvre.path))
        relance.waitUntilExit()
        #expect(relance.terminationStatus == 0)
        #expect(try String(contentsOf: dossier.appendingPathComponent("chemin"), encoding: .utf8) == "/A.app")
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
