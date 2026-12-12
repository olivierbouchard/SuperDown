import Foundation
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Après une analyse partielle, les empreintes sont recalculées seulement autour du morceau réanalysé : elles doivent
/// être exactement celles d'un calcul complet (oracle), sur des documents variés et des modifications aléatoires.
@Suite struct EmpreintesPartiellesTests {
    static var corpus: String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SuperDownCoreTests/Corpus/document-test.md")
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
    static let documents = [
        corpus,
        "Un paragraphe **gras**.\n\n- [ ] tâche\n- [x] faite\n\n| a | b |\n| - | - |\n| 1 | **2** |\n\nFin\n\n\n\n",
        "# Titre\n\nTexte\n\n```\ncode\n```\n\n> cité\n\n- a\n  - b\n\nDernier paragraphe",
        "Un\n\nDeux\n\n\n\n",
        "x",
    ]
    static let bouts = ["x", " ", "\n", "\n\n", "```", "- ", "- [ ] ", "> ", "# ", "|", "**", "`", "é", ""]

    @Test func empreintesPartiellesEgalesAuxCompletes() {
        var graine: UInt64 = 11
        func hasard(_ n: Int) -> Int {
            graine = graine &* 6364136223846793005 &+ 1442695040888963407
            return Int((graine >> 33) % UInt64(max(n, 1)))
        }
        var cas = 0, partielles = 0
        let ouvert: ([ToggleBlock]) -> [Bool] = { $0.map(\.hasOpenAttribute) }
        for doc in Self.documents {
            var texte = doc as NSString
            var a = Analyzer.analyze(texte)
            var sigs = EditorController.signatures(of: a)
            for pas in 0..<600 {
                if pas % 40 == 0 { texte = doc as NSString; a = Analyzer.analyze(texte); sigs = EditorController.signatures(of: a) }
                let p = hasard(texte.length + 1)
                let bout = Self.bouts[hasard(Self.bouts.count)]
                var r = NSRange(location: p, length: 0)
                if bout.isEmpty {
                    guard p < texte.length else { continue }
                    r = texte.rangeOfComposedCharacterSequences(for: NSRange(location: p, length: min(1 + hasard(4), texte.length - p)))
                } else if p > 0, p < texte.length {
                    r.location = texte.rangeOfComposedCharacterSequence(at: p).location
                }
                let nouveau = texte.replacingCharacters(in: r, with: bout) as NSString
                let b = Analyzer.update(a, text: nouveau, edited: NSRange(location: r.location, length: (bout as NSString).length),
                                        delta: (bout as NSString).length - r.length, resolveToggles: ouvert)
                let partiel = EditorController.signatures(of: b, previous: sigs)
                let complet = EditorController.signatures(of: b)
                #expect(partiel == complet, "\(texte.debugDescription.prefix(200)) [\(r)] ← \(bout.debugDescription)")
                cas += 1
                if b.region != nil { partielles += 1 }
                texte = nouveau; a = b; sigs = complet
            }
        }
        print("EMPREINTES : \(cas) cas, \(partielles) après une analyse partielle")
        #expect(partielles * 3 > cas)
    }

    /// La fin du texte : la dernière ligne visible effacée ou retapée, des lignes vides ajoutées ou remplies (la fin
    /// cachée du texte change, jusque sur des lignes d'avant le morceau).
    @Test func finDuTexte() {
        let ouvert: ([ToggleBlock]) -> [Bool] = { $0.map(\.hasOpenAttribute) }
        var cas = 0
        for doc in ["A\n\nB", "Titre\n\nUn paragraphe\n\nfin", "Un\n\nDeux\n\n\n\n", "- a\n- b\n\nc\n\n", "x\n\n```\ncode\n```\n\nz"] {
            let ns = doc as NSString
            let a = Analyzer.analyze(ns)
            let sigs = EditorController.signatures(of: a)
            var edits: [(NSRange, String)] = []
            for k in 1...ns.length { edits.append((NSRange(location: ns.length - k, length: k), "")) }
            for p in max(0, ns.length - 12)...ns.length {
                for bout in ["x", "\n", "\n\n", " ", "- ", "```"] { edits.append((NSRange(location: p, length: 0), bout)) }
            }
            for (r, bout) in edits {
                let nouveau = ns.replacingCharacters(in: r, with: bout) as NSString
                let b = Analyzer.update(a, text: nouveau, edited: NSRange(location: r.location, length: (bout as NSString).length),
                                        delta: (bout as NSString).length - r.length, resolveToggles: ouvert)
                #expect(EditorController.signatures(of: b, previous: sigs) == EditorController.signatures(of: b),
                        "\(doc.debugDescription) [\(r)] ← \(bout.debugDescription)")
                cas += 1
            }
        }
        print("EMPREINTES fin du texte : \(cas) cas")
    }

    /// Le calcul partiel ne recalcule que quelques lignes : une frappe dans un paragraphe du document long.
    @Test func peuDeLignesRecalculees() {
        let doc = String(repeating: Self.corpus, count: 10) as NSString
        let a = Analyzer.analyze(doc)
        let p = doc.range(of: "## Section 2\n\nCe paragraphe sert", options: .backwards).location + 40
        let nouveau = doc.replacingCharacters(in: NSRange(location: p, length: 0), with: "x") as NSString
        let b = Analyzer.update(a, text: nouveau, edited: NSRange(location: p, length: 1), delta: 1, resolveToggles: { $0.map(\.hasOpenAttribute) })
        let region = try? #require(b.region)
        #expect((region?.newEnd ?? 0) - (region?.start ?? 0) < 10)
        // Les empreintes d'avant, faussées hors du morceau : le calcul partiel doit les reprendre telles quelles.
        var faussees = EditorController.signatures(of: a)
        faussees[0] &+= 1
        faussees[faussees.count - 1] &+= 1
        let partiel = EditorController.signatures(of: b, previous: faussees)
        #expect(partiel.first == faussees.first && partiel.last == faussees.last)
    }
}
