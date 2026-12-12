import Foundation
import Security
import Testing
@testable import SuperDownCore

/// Le passage à un nouvel identifiant d'app (Q225) : la version pont accepte en mise à jour une app signée par le même
/// certificat sous l'identifiant suivant, et recopie ses préférences dans le domaine de cet identifiant ; sans pont,
/// rien ne change.
@Suite struct SuccesseurTests {
    static let actuel = "com.example.superdown"
    static let suivant = "io.example.superdown"

    // MARK: L'identifiant suivant (clé SuperDownSuccessorBundleID de l'Info.plist)

    @Test func identifiantSuivantLu() {
        #expect(Successor.bundleID(from: Self.suivant, current: Self.actuel) == Self.suivant)
        #expect(Successor.bundleID(from: "  \(Self.suivant)\n", current: Self.actuel) == Self.suivant)
    }

    @Test(arguments: [nil, "", "   ", "$(SUPERDOWN_SUCCESSOR_BUNDLE_ID)", actuel, "io.example\" or anchor apple",
                      "io example", ".io", "io..example"] as [String?])
    func identifiantSuivantAbsentOuInvalide(_ valeur: String?) {
        #expect(Successor.bundleID(from: valeur, current: Self.actuel) == nil)
    }

    // MARK: L'exigence de signature élargie

    @Test func exigenceElargie() {
        let dr = #"identifier "com.example.superdown" and certificate leaf = H"eeb98d46""#
        #expect(Successor.widen(dr, current: Self.actuel, successor: Self.suivant)
                == #"(identifier "com.example.superdown" or identifier "io.example.superdown") and certificate leaf = H"eeb98d46""#)
        // Le certificat reste exigé tel quel : seul l'identifiant change.
        #expect(Successor.widen(#"identifier "com.example.autre" and anchor apple"#, current: Self.actuel,
                                successor: Self.suivant) == nil, "identifiant absent : pas d'élargissement")
        #expect(Successor.widen(#"identifier "com.example.superdown.x""#, current: Self.actuel, successor: Self.suivant) == nil,
                "un identifiant qui commence pareil n'est pas le même")
    }

    /// Une vraie vérification de signature : l'app sous le nouvel identifiant passe avec le pont, pas sans lui ; une app
    /// sous un troisième identifiant ne passe jamais.
    @Test func miseAJourVersLeNouvelIdentifiant() async throws {
        let maj = MisesAJourTests()
        defer { try? FileManager.default.removeItem(at: maj.dossier) }
        let base = maj.exigence(Self.actuel)
        let pont = try #require(Successor.requirement(widening: base, current: Self.actuel, successor: Self.suivant))
        let sansPont = Successor.requirement(widening: base, current: Self.actuel, successor: nil)

        let nouvelle = try maj.zip(de: try maj.app("SuperDown", version: "0.2.1", identifiant: Self.suivant,
                                                  dans: maj.dossier.appendingPathComponent("a/SuperDown")))
        let ouvre: (URL, SecRequirement) async throws -> URL = { zip, exigence in
            try await Updater.unpack(zip, expecting: Updater.checksum(of: zip), current: "0.2.0", requirement: exigence,
                                     into: maj.dossier.appendingPathComponent("contenu-\(UUID().uuidString)"))
        }
        _ = try await ouvre(nouvelle, pont)
        await #expect { try await ouvre(nouvelle, sansPont) } throws: { if case UpdateError.signature = $0 { true } else { false } }
        await #expect { try await ouvre(nouvelle, base) } throws: { if case UpdateError.signature = $0 { true } else { false } }

        let autre = try maj.zip(de: try maj.app("SuperDown", version: "0.2.1", identifiant: "com.example.autre",
                                               dans: maj.dossier.appendingPathComponent("b/SuperDown")))
        await #expect { try await ouvre(autre, pont) } throws: { if case UpdateError.signature = $0 { true } else { false } }
        // L'ancien identifiant passe toujours avec le pont.
        let memeId = try maj.zip(de: try maj.app("SuperDown", version: "0.2.1", identifiant: Self.actuel,
                                                dans: maj.dossier.appendingPathComponent("c/SuperDown")))
        _ = try await ouvre(memeId, pont)
    }

    // MARK: Les préférences recopiées

    /// Deux domaines de préférences jetables (des chemins du dossier temporaire, jamais ~/Library/Preferences).
    func domaines() -> (String, String, () -> Void) {
        let a = AppDefaults.file("succ-a-\(UUID().uuidString)").deletingPathExtension().path
        let b = AppDefaults.file("succ-b-\(UUID().uuidString)").deletingPathExtension().path
        try? FileManager.default.createDirectory(atPath: (a as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        return (a, b, {
            for d in [a, b] {
                UserDefaults.standard.removePersistentDomain(forName: d)
                CFPreferencesAppSynchronize(d as CFString)
                try? FileManager.default.removeItem(atPath: d + ".plist")
            }
        })
    }

    @Test func preferencesRecopiees() {
        let (a, b, nettoie) = domaines()
        defer { nettoie() }
        let spaces = Data("[{\"path\":\"/x\"}]".utf8)
        UserDefaults.standard.setPersistentDomain(["SuperDownSpaces": spaces, "appearance": "dark"], forName: a)
        UserDefaults.standard.setPersistentDomain(["vieux": true], forName: b)
        #expect(Successor.copyPreferences(from: a, to: b, adding: [Successor.wasDefaultMarkdownAppKey: true]))
        let copie = UserDefaults.standard.persistentDomain(forName: b) ?? [:]
        #expect(copie["SuperDownSpaces"] as? Data == spaces)
        #expect(copie["appearance"] as? String == "dark")
        #expect(copie[Successor.wasDefaultMarkdownAppKey] as? Bool == true)
        #expect(copie["vieux"] == nil, "le domaine suivant est remplacé, pas mélangé")
        #expect(UserDefaults.standard.persistentDomain(forName: a)?["appearance"] as? String == "dark", "l'original reste")
    }

    @Test func rienARecopier() {
        let (a, b, nettoie) = domaines()
        defer { nettoie() }
        UserDefaults.standard.setPersistentDomain(["vieux": true], forName: b)
        #expect(!Successor.copyPreferences(from: a, to: b, adding: [:]))
        #expect(UserDefaults.standard.persistentDomain(forName: b)?["vieux"] as? Bool == true, "rien d'effacé")
    }

    /// Ce que l'app suivante reprend une fois : les drapeaux lus puis retirés.
    @Test func reprisesLuesUneFois() {
        let (a, _, nettoie) = domaines()
        defer { nettoie() }
        let d = UserDefaults(suiteName: a)!
        d.set(true, forKey: Successor.wasDefaultMarkdownAppKey)
        d.set(false, forKey: Successor.wasLoginItemKey)
        #expect(Successor.takeCarriedOver(from: d) == Successor.CarriedOver(wasDefaultMarkdownApp: true, wasLoginItem: false))
        #expect(Successor.takeCarriedOver(from: d) == nil, "une seule fois")
        #expect(Successor.takeCarriedOver(from: UserDefaults(suiteName: a + "-vide")!) == nil)
    }
}
