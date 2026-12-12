import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Dans l'éditeur, l'analyse tenue à jour à chaque frappe (partielle quand c'est sûr) reste celle du texte entier :
/// frappes, Entrée et Retour arrière réels (règles de saisie comprises), à des endroits tirés au hasard (graine fixe).
@MainActor @Suite struct AnalysePartielleEditeurTests {
    @Test func lAnalyseSuitLeTexte() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SuperDownCoreTests/Corpus/document-test.md")
        let doc = try String(contentsOf: url, encoding: .utf8)
        let e = editeur(String(repeating: doc, count: 2))
        var graine: UInt64 = 7
        func hasard(_ n: Int) -> Int {
            graine = graine &* 6364136223846793005 &+ 1442695040888963407
            return Int((graine >> 33) % UInt64(max(n, 1)))
        }
        let bouts = ["x", "é", " ", "**", "`", "- ", "> ", "# ", "```", "|"]
        for pas in 0..<150 {
            let n = (e.textView.string as NSString).length
            e.textView.setSelectedRange(NSRange(location: hasard(n + 1), length: 0))
            switch hasard(4) {
            case 0: e.textView.insertNewline(nil)
            case 1: e.textView.deleteBackward(nil)
            default: e.textView.insertText(bouts[hasard(bouts.count)], replacementRange: e.textView.selectedRange())
            }
            let c = Analyzer.analyze(e.textView.string as NSString, resolveToggles: { _ in e.toggleStates })
            let a = e.analysis
            let ok = a.styles == c.styles && a.spans == c.spans && a.elements == c.elements && a.escapes == c.escapes
                && a.toggles == c.toggles && a.images == c.images && a.tables == c.tables
                && a.hidden.segments == c.hidden.segments && a.lines.starts == c.lines.starts
            #expect(ok, "pas \(pas)")
            if !ok { break }
        }
    }
}
