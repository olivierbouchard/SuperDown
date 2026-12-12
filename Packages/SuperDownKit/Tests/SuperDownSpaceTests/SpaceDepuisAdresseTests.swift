import Foundation
import SuperDownCore
@testable import SuperDownSpace
import Testing

/// SEC-3 (Q107) : une adresse `superdown://open?path=…` qui créerait un Space demande d'abord confirmation.
@MainActor @Suite struct SpaceDepuisAdresseTests {
    struct Banc {
        let suite = UUID().uuidString
        let store: SpaceStore
        let dossier: URL

        init() throws {
            store = SpaceStore(defaults: AppDefaults.temporary(name: suite))
            dossier = FileManager.default.temporaryDirectory.appendingPathComponent("sd-lien-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dossier.appendingPathComponent("sous"), withIntermediateDirectories: true)
        }

        func nettoyer() {
            AppDefaults.erase(suite)
            try? FileManager.default.removeItem(at: dossier)
        }
    }

    @Test func dossierNeufRefuseRienNEstCree() throws {
        let b = try Banc()
        defer { b.nettoyer() }
        var demandes: [URL] = []
        let s = DocumentOpening.spaceForLink(b.dossier, store: b.store) { demandes.append($0); return false }
        #expect(s == nil)
        #expect(b.store.spaces.isEmpty, "aucun Space créé")
        #expect(demandes == [b.dossier])
    }

    @Test func dossierNeufAccepteLeSpaceEstCree() throws {
        let b = try Banc()
        defer { b.nettoyer() }
        let s = DocumentOpening.spaceForLink(b.dossier, store: b.store) { _ in true }
        #expect(s != nil)
        #expect(b.store.spaces.count == 1)
        #expect(s?.root.url.standardizedFileURL == b.dossier.standardizedFileURL)
    }

    @Test func dossierDUnSpaceExistantSansDemander() throws {
        let b = try Banc()
        defer { b.nettoyer() }
        let existant = b.store.space(forRoot: b.dossier)
        let s = DocumentOpening.spaceForLink(b.dossier.appendingPathComponent("sous"), store: b.store) { _ in
            Issue.record("rien à demander : le Space existe déjà")
            return false
        }
        #expect(s?.id == existant.id)
        #expect(b.store.spaces.count == 1)
    }

    @Test func texteDeLaQuestion() {
        let q = NewSpaceFromLinkAlert(URL(fileURLWithPath: "/Users/exemple/Notes", isDirectory: true))
        #expect(q.message == "Create a Space for this folder?")
        #expect(q.information.hasPrefix("/Users/exemple/Notes\n\n"))
    }

    // Q117 : une adresse `superdown://` (et l'extension du Finder qui passe par elle) ne crée jamais de Space pour
    // la racine, le dossier personnel entier ou un dossier système ; même /etc et /var, liens vers /private/….
    static let proteges = ["/", NSHomeDirectory(), NSHomeDirectory() + "/", NSHomeDirectory() + "/Library",
                           NSHomeDirectory() + "/Library/Mail", NSHomeDirectory() + "/Library/CloudStorage",
                           NSHomeDirectory() + "/Library/Mobile Documents", "/Users", "/System", "/System/Library",
                           "/Library", "/Library/Application Support", "/Applications", "/Applications/Safari.app",
                           "/usr", "/usr/local", "/bin", "/sbin", "/private", "/private/etc", "/etc", "/var",
                           "/var/db", "/private/var", "/Volumes", "/Volumes/Macintosh HD", "/tmp/../etc", "/cores", "/dev",
                           "/opt"]

    @Test func dossiersProtegesRefusesAvantCreation() throws {
        let b = try Banc()
        defer { b.nettoyer() }
        for chemin in Self.proteges {
            var refuses: [URL] = []
            let url = URL(fileURLWithPath: chemin, isDirectory: true)
            let space = DocumentOpening.spaceForLink(url, store: b.store, reject: { refuses.append($0) }) { _ in
                Issue.record("\(chemin) : un dossier protégé ne pose pas la question de création")
                return true
            }
            #expect(space == nil, "\(chemin) refusé")
            #expect(refuses.count == 1, "\(chemin) : une alerte de refus")
        }
        #expect(b.store.spaces.isEmpty, "rien créé")
    }

    @Test func dossiersOrdinairesPasProteges() throws {
        let b = try Banc()
        defer { b.nettoyer() }
        for chemin in [NSHomeDirectory() + "/Documents", NSHomeDirectory() + "/Notes",
                       NSHomeDirectory() + "/Library/CloudStorage/Nextcloud-exemple/Notes",
                       NSHomeDirectory() + "/Library/Mobile Documents/com~apple~CloudDocs/Notes", "/Volumes/Disque externe",
                       "/Volumes/Disque externe/Notes", "/Users/Shared/Notes", b.dossier.path] {
            #expect(!DocumentOpening.isProtectedSpaceRoot(URL(fileURLWithPath: chemin, isDirectory: true)), "\(chemin) permis")
        }
        // Le dossier temporaire de l'utilisateur (sous /private/var/folders) reste permis : les bancs s'en servent.
        var refuses = 0
        let s = DocumentOpening.spaceForLink(b.dossier, store: b.store, reject: { _ in refuses += 1 }) { _ in true }
        #expect(s != nil && refuses == 0)
    }

    @Test func texteDuRefus() {
        let r = ProtectedFolderAlert(URL(fileURLWithPath: "/System", isDirectory: true))
        #expect(r.message == "SuperDown can’t open this folder as a Space")
        #expect(r.information.hasPrefix("/System\n\n"))
        #expect(r.information.hasSuffix("Choose a folder inside it instead."))
    }
}
