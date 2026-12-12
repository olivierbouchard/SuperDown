import Foundation
import Testing
@testable import SuperDownCore
@testable import SuperDownSpace

@Suite("FinderSyncSpaceTests")
struct FinderSyncSpaceTests {

    @Test func destinationDossierRacineDUnSpaceExistant() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suite = UUID().uuidString
        defer { AppDefaults.erase(suite) }
        let store = SpaceStore(defaults: AppDefaults.temporary(name: suite))
        let space = store.space(forRoot: tempDir)

        let dest = DocumentOpening.destinationForDirectory(tempDir, store: store)
        #expect(dest == .existingSpace(space))
    }

    @Test func destinationSousDossierDUnSpaceExistant() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let subDir = tempDir.appendingPathComponent("SousDossier")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suite = UUID().uuidString
        defer { AppDefaults.erase(suite) }
        let store = SpaceStore(defaults: AppDefaults.temporary(name: suite))
        let space = store.space(forRoot: tempDir)

        let dest = DocumentOpening.destinationForDirectory(subDir, store: store)
        #expect(dest == .existingSpace(space))
    }

    @Test func destinationDossierHorsDeToutSpaceCreeUnNouveauSpace() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suite = UUID().uuidString
        defer { AppDefaults.erase(suite) }
        let store = SpaceStore(defaults: AppDefaults.temporary(name: suite))

        let dest = DocumentOpening.destinationForDirectory(tempDir, store: store)
        #expect(dest == .createSpace(tempDir))
    }
}
