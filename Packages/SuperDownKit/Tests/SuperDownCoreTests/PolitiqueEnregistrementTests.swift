import Foundation
import Testing
@testable import SuperDownCore

/// Q93 (ENR-5) et Q96 (ENR-11) : quand une page s'enregistre toute seule.
@Suite struct PolitiqueEnregistrementTests {
    @Test func dOffice() {
        let p = SavePolicy()
        #expect(p.autosaves(kind: .markdown, onNetworkVolume: false))
        #expect(p.autosaves(kind: nil, onNetworkVolume: false))
        #expect(!p.autosaves(kind: .plainText, onNetworkVolume: false))
        #expect(!p.autosaves(kind: .code(.json), onNetworkVolume: false))
        #expect(!p.autosaves(kind: .markdown, onNetworkVolume: true))
    }

    @Test func reglages() {
        let reseau = SavePolicy(autosaveNetworkVolumes: true)
        #expect(reseau.autosaves(kind: .markdown, onNetworkVolume: true))
        #expect(!reseau.autosaves(kind: .code(.yaml), onNetworkVolume: true))
        let code = SavePolicy(autosaveCodeAndText: true)
        #expect(code.autosaves(kind: .code(.shell), onNetworkVolume: false))
        #expect(!code.autosaves(kind: .code(.shell), onNetworkVolume: true))
        #expect(SavePolicy(autosaveNetworkVolumes: true, autosaveCodeAndText: true).autosaves(kind: .plainText, onNetworkVolume: true))
    }

    @Test func lueDansLesPreferences() {
        let d = AppDefaults.temporary()
        #expect(SavePolicy(defaults: d) == SavePolicy())
        d.set(true, forKey: SavePolicy.networkVolumesKey)
        d.set(true, forKey: SavePolicy.codeAndTextKey)
        #expect(SavePolicy(defaults: d) == SavePolicy(autosaveNetworkVolumes: true, autosaveCodeAndText: true))
    }

    @Test func volumesReseau() {
        for nom in ["smbfs", "nfs", "afpfs", "webdav", "SMBFS"] { #expect(SavePolicy.isNetworkFileSystem(nom)) }
        for nom in ["apfs", "hfs", "msdos", "exfat", "devfs"] { #expect(!SavePolicy.isNetworkFileSystem(nom)) }
        // Le dossier temporaire est sur le disque du Mac.
        #expect(!SavePolicy.isOnNetworkVolume(FileManager.default.temporaryDirectory))
    }
}
