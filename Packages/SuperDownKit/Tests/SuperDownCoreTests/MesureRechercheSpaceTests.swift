import Darwin
import Foundation
import Testing
@testable import SuperDownCore

/// Mesure de la recherche dans un Space de 1 000 pages générées (temps et mémoire). Lancée seulement à la demande :
/// `SUPERDOWN_MESURE=1 swift test --filter MesureRechercheSpaceTests` (seule, pour que le pic de mémoire soit le sien).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SUPERDOWN_MESURE"] == "1"))
struct MesureRechercheSpaceTests {
    /// Mémoire comptée par macOS pour le processus (« footprint »), et le plus haut atteint par la mémoire résidente.
    static func memoire() -> (footprint: Int, residentMax: Int) {
        var vm = task_vm_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &vm) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        var basic = mach_task_basic_info()
        var m = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &basic) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(m)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &m) } }
        return (Int(vm.phys_footprint), Int(basic.resident_size_max))
    }

    @Test func milleePages() throws {
        let racine = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-mesure-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: racine) }
        let mots = ["projet", "tâche", "réunion", "budget", "équipe", "client", "rapport", "idée", "semaine", "matin", "chocolat",
                    "jardin", "voyage", "musique", "lecture", "Notion", "markdown", "fichier", "dossier", "page", "texte", "le", "la",
                    "et", "de", "un", "une", "pour", "avec", "dans"]
        var g = SystemRandomNumberGenerator()
        var octets = 0
        for p in 0..<1000 {
            var lignes: [String] = ["---", "type: note", "---", "# Page \(p)"]
            for l in 0..<Int.random(in: 40...120, using: &g) {
                var ligne = (0..<Int.random(in: 4...16, using: &g)).map { _ in mots.randomElement(using: &g)! }.joined(separator: " ")
                if l % 9 == 0 { ligne = "- " + ligne }
                lignes.append(ligne)
            }
            if p % 200 == 7 { lignes.append("Une phrase rare : zéphyrin.") }
            let dossier = racine.appendingPathComponent("Dossier \(p % 20)/Sous \(p % 3)", isDirectory: true)
            try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
            let data = Data(lignes.joined(separator: "\n").utf8)
            octets += data.count
            try data.write(to: dossier.appendingPathComponent("Page \(p).md"))
        }
        print("Mesure : 1 000 pages, \(octets / 1024) Kio en tout")

        let avant = Self.memoire()
        func mesure(_ nom: String, _ requete: String) {
            let debut = Date()
            let pages = SpaceSearch.pages(in: [racine])
            let liste = Date().timeIntervalSince(debut)
            var lignes = 0
            var trouvees = 0
            let tronque = SpaceSearch.search(requete, in: pages, shouldStop: { false }) { _, h in
                lignes += h.count
                trouvees += 1
            }
            let t = Date().timeIntervalSince(debut)
            print(String(format: "Mesure %@ « %@ » : %.0f ms (liste des pages %.0f ms), %d lignes dans %d pages%@", nom, requete,
                         t * 1000, liste * 1000, lignes, trouvees, tronque ? " (limite atteinte)" : ""))
        }
        // Deux passages : le premier lit le disque, le second profite du cache du système.
        for passage in 1...2 {
            autoreleasepool {
                mesure("\(passage) absent", "introuvable")
                mesure("\(passage) rare", "zéphyrin")
                mesure("\(passage) fréquent", "chocolat")
            }
        }
        let apres = Self.memoire()
        print("Mesure mémoire : footprint \(avant.footprint / 1024) → \(apres.footprint / 1024) Kio ; pic résident \(avant.residentMax / 1024) → \(apres.residentMax / 1024) Kio")
        // Vingt recherches de plus : la mémoire ne doit pas grossir d'une recherche à l'autre (rien n'est gardé).
        for _ in 0..<20 { autoreleasepool { _ = SpaceSearch.search("introuvable", in: SpaceSearch.pages(in: [racine]), shouldStop: { false }) { _, _ in } } }
        let encore = Self.memoire()
        print("Mesure mémoire après 20 recherches de plus : footprint \(encore.footprint / 1024) Kio ; pic résident \(encore.residentMax / 1024) Kio")
    }
}
