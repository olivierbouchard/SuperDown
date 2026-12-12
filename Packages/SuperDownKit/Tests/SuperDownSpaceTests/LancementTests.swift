import Foundation
import Testing
@testable import SuperDownSpace

@Suite struct LancementTests {
    // MARK: Tests d'intégration avec SpaceStore

    @Test @MainActor func spaceStoreDernierSpaceUtilise() throws {
        let a = try SpaceTemp(["A.md": "a"])
        let b = try SpaceTemp(["B.md": "b"])
        let store = SpaceStore.shared
        defer {
            store.recentSpaceIDs = []
            store.openSpaceIDs = []
        }
        store.recordUsage(of: a.space.id)
        store.recordUsage(of: b.space.id)
        #expect(store.lastUsedSpace()?.id == b.space.id)

        store.recordUsage(of: a.space.id)
        #expect(store.lastUsedSpace()?.id == a.space.id)

        // Dossier de A supprimé : repli sur B
        try FileManager.default.removeItem(at: a.url)
        #expect(store.lastUsedSpace()?.id == b.space.id)

        // Suppression de B du store : plus dans les récents
        store.remove(b.space)
        #expect(!store.orderedRecentSpaceIDs.contains(b.space.id))
    }
}
