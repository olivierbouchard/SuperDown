import AppKit
import Darwin
import Testing
@testable import SuperDownCore
@testable import SuperDownEditor

/// Banc ENR-10 (décision Q111) : ouvrir 2 Mo de markdown riche en moins d'une seconde, frappe fluide partout.
/// Opt-in (temps mesurés, à lancer en Release) :
/// `SUPERDOWN_PERF=1 swift test --package-path Packages/SuperDownKit -c release --filter OuvertureRapideTests`
@MainActor @Suite(.serialized) struct OuvertureRapideTests {
    // Motif S9 de l'audit, sans image ni accès réseau.
    static let bloc = "## Titre de section\n\nUn paragraphe avec du **gras**, de l'*italique*, un [lien](https://example.com) et du `code`.\n\n- un\n- deux\n  - trois\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n```swift\nlet x = 1\n```\n\n"

    /// Mémoire résidente et empreinte (`phys_footprint`, celle du Moniteur d'activité), en Mio.
    static func ram() -> (resident: Double, footprint: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }
        return (Double(info.resident_size) / 1_048_576, Double(info.phys_footprint) / 1_048_576)
    }

    static func texte() -> String { String(repeating: bloc, count: 2_000_000 / bloc.utf8.count) }

    /// Frappe d'une lettre au début, au milieu et à la fin (le curseur y saute d'abord : la mise en forme de l'endroit
    /// compte dans le temps).
    static func frappes(_ e: EditorController, length: Int) -> TimeInterval {
        var frappeMax: TimeInterval = 0
        for position in [10, length / 2, length - 10] {
            let t = Date()
            e.textView.setSelectedRange(NSRange(location: position, length: 0))
            e.textView.insertText("x", replacementRange: e.textView.selectedRange())
            frappeMax = max(frappeMax, Date().timeIntervalSince(t))
        }
        return frappeMax
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SUPERDOWN_PERF"] == "1"))
    func deuxMoRiches() {
        _ = NSApplication.shared
        let texte = Self.texte()
        let avant = Self.ram()
        var e: EditorController!
        let debut = Date()
        autoreleasepool { e = EditorController(text: texte) }
        let ouverture = Date().timeIntervalSince(debut)
        let ouvert = Self.ram()
        #expect(e.text.utf8.elementsEqual(texte.utf8))
        #expect(e.analysis.tables.count > 9_000)
        #expect(e.isStylingPending)
        // Marge pour les machines occupées ; objectif Release < 1 s.
        #expect(ouverture < 2)
        let frappeMax = autoreleasepool { Self.frappes(e, length: (texte as NSString).length) }
        #expect(frappeMax < 0.1)
        let finDebut = Date()
        autoreleasepool { e.finishStyling() }
        let fin = Date().timeIntervalSince(finDebut)
        let toutEnForme = Self.ram()
        #expect(!e.isStylingPending)
        print(String(format: "ENR10 bytes=%d ouverture=%.3fs frappeMax=%.3fs resteEnForme=%.3fs | RAM résidente avant=%.1f ouvert=%.1f toutEnForme=%.1f Mio | empreinte avant=%.1f ouvert=%.1f toutEnForme=%.1f Mio",
                     texte.utf8.count, ouverture, frappeMax, fin, avant.resident, ouvert.resident, toutEnForme.resident,
                     avant.footprint, ouvert.footprint, toutEnForme.footprint))
    }

    /// Comme l'app : éditeur vide, thème et adresse posés, puis le texte du fichier (`replaceAll`).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SUPERDOWN_PERF"] == "1"))
    func deuxMoRichesCommeLApp() {
        _ = NSApplication.shared
        let texte = Self.texte()
        let e = EditorController(text: "")
        e.theme = EditorTheme(fontSize: 17)
        let debut = Date()
        autoreleasepool { e.replaceAll(with: texte) }
        let ouverture = Date().timeIntervalSince(debut)
        #expect(e.text.utf8.elementsEqual(texte.utf8))
        #expect(ouverture < 2)
        let frappeMax = autoreleasepool { Self.frappes(e, length: (texte as NSString).length) }
        #expect(frappeMax < 0.1)
        print(String(format: "ENR10-app ouverture=%.3fs frappeMax=%.3fs", ouverture, frappeMax))
    }
}
