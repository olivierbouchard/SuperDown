import Foundation
import Testing

/// La taille du bonhomme dans le carré de l'icône (demande du propriétaire, 2026-12-09) : le seul calque du fichier
/// Icon Composer est agrandi à 0,92 (Q206) et reste centré.
@Suite struct IconeTests {
    private struct Icone: Decodable {
        struct Groupe: Decodable { let layers: [Calque] }
        struct Calque: Decodable { let name: String; let position: Position }
        struct Position: Decodable {
            let scale: Double
            let translation: [Double]
            enum CodingKeys: String, CodingKey { case scale, translation = "translation-in-points" }
        }
        let groups: [Groupe]
    }

    @Test func tailleDuGlyphe() throws {
        // Racine du dépôt : SuperDownCoreTests / Tests / SuperDownKit / Packages / racine.
        var racine = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { racine.deleteLastPathComponent() }
        let json = racine.appendingPathComponent("SuperDown/Resources/AppIcon.icon/icon.json")
        let calques = try JSONDecoder().decode(Icone.self, from: Data(contentsOf: json)).groups.flatMap(\.layers)
        #expect(calques.map(\.name) == ["glyphe"])
        #expect(calques.first?.position.scale == 0.92)
        #expect(calques.first?.position.translation == [0, 0])
    }
}
