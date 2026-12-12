import Darwin
import Foundation
import Testing
@testable import SuperDownCore

/// Mesure du parcours des types sur un Space de 1 000 pages générées (temps, mémoire). Garde-fou large : le
/// parcours doit rester bien sous la seconde ; les chiffres sont écrits dans la sortie des tests.
@Suite struct TypesDePagesMesureTests {
    /// L'empreinte mémoire du processus (celle que montre le Moniteur d'activité), en octets.
    static func empreinte() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return r == KERN_SUCCESS ? info.phys_footprint : 0
    }

    @Test func millePages() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("sd-mille-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let corps = String(repeating: "Un paragraphe de texte ordinaire pour la page. ", count: 200)  // ~10 Ko
        let types = ["Projet", "Personne", "Livre", "Lieu", "Idée"]
        for i in 0..<1000 {
            let dossier = root.appendingPathComponent("Dossier \(i / 20)/Sous \(i / 5 % 4)", isDirectory: true)
            try fm.createDirectory(at: dossier, withIntermediateDirectories: true)
            let entete: String
            switch i % 4 {
            case 0: entete = "---\ntitle: Page \(i)\ntype: \(types[i % 5])\ndescription: Page numéro \(i)\n---\n"
            case 1: entete = "---\nmetadata:\n  type: \(types[i % 5])\n  auteur: X\n---\n"
            case 2: entete = "---\ntitle: Page \(i)\n---\n"
            default: entete = ""
            }
            try Data((entete + "# Page \(i)\n\n" + corps).utf8).write(to: dossier.appendingPathComponent("Page \(i).md"))
        }

        // Un premier passage pour que les fichiers soient dans le cache du disque (cas courant : le Space est ouvert).
        _ = PageTypeIndex.scan([root], filter: LibraryFilter(), type: nil)
        let avant = Self.empreinte()
        var t0 = Date()
        let tous = PageTypeIndex.scan([root], filter: LibraryFilter(), type: nil)
        let dureeTous = Date().timeIntervalSince(t0)
        t0 = Date()
        let projet = PageTypeIndex.scan([root], filter: LibraryFilter(), type: "Projet")
        let dureeProjet = Date().timeIntervalSince(t0)
        let apres = Self.empreinte()

        #expect(tous.types.count == 5)
        #expect(!projet.hidden.isEmpty)
        // Ce qui reste en mémoire : la liste des types, et les chemins cachés quand un type est choisi.
        let garde = projet.hidden.reduce(0) { $0 + $1.utf8.count + 16 } + projet.types.reduce(0) { $0 + $1.utf8.count + 16 }
        print("Mesure 1 000 pages : sans filtre \(Int(dureeTous * 1000)) ms ; filtre « Projet » \(Int(dureeProjet * 1000)) ms ; "
              + "\(projet.hidden.count) chemins cachés, environ \(garde / 1024) Ko gardés ; "
              + "empreinte du processus \(Int64(apres) - Int64(avant)) octets de plus après les deux parcours")
        #expect(dureeTous < 1 && dureeProjet < 1)
    }
}
