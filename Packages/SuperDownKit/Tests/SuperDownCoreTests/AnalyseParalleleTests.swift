import Foundation
import Testing
@testable import SuperDownCore

/// L'analyse en morceaux en parallèle (`ParallelAnalysis`, ENR-10) donne exactement l'analyse d'un seul tenant.
@Suite struct AnalyseParalleleTests {
    /// Des blocs de toutes sortes, dont ceux qui passent par-dessus une ligne vide (code, HTML, listes, citations).
    static let blocs: [String] = [
        "# Titre un",
        "## Titre deux avec **gras** et `code`",
        "Un paragraphe avec du **gras**, de l'*italique*, du ~~barré~~, un [lien](https://example.com) et du `code`.",
        "Paragraphe\nsur deux lignes avec _emphase_ et \\*étoile échappée\\*.",
        "Titre souligné\n===",
        "- un\n- deux\n  - trois\n    - quatre",
        "- [ ] à faire\n- [x] fait **gras**",
        "1. premier\n2. second\n\n3. troisième après une ligne vide",
        "- élément\n\n  suite indentée de l'élément",
        "> Une citation\n> sur deux lignes",
        "> citation\n\n> autre citation",
        "| a | b |\n|---|:-:|\n| 1 | **2** |\n| x<br>y | `|` |",
        "a | b\n--|--\nc | d",
        "```swift\nlet x = 1\n\nAu bord gauche dans le code\n```",
        "```\nsans langage\n```",
        "~~~\ntilde\n\nToujours du code\n~~~",
        "    code indenté\n\n    encore",
        "***",
        "---",
        "<div>\nbloc HTML\n</div>",
        "<!-- commentaire sur une ligne -->",
        "![image](images/photo.png)",
        "Texte avec ![petite](a.png) image et un [[Lien wiki]] et ![[Image wiki.png]].",
        "Une équation $E = mc^2$ dans la phrase.",
        "Émojis 😀 et accents àéîõü avant **gras 🎉**.",
        "Ligne avec  \ndeux espaces de fin.",
        "<img src=\"a.png\" width=\"200\">",
        "[[Page]] seul",
        "Texte\n\n\n\nAprès plusieurs lignes vides",
        "Phrase qui se termine par une étoile *",
        "**gras qui ne se ferme pas\n\nsuite",
    ]

    /// Un générateur reproductible (pas d'aléa du système : chaque essai se rejoue).
    struct Graine: RandomNumberGenerator {
        var state: UInt64
        /// SplitMix64 : les 64 bits sont bons (`Int.random(in:using:)` se sert des bits du haut).
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    static func document(graine: UInt64, blocs n: Int) -> String {
        var g = Graine(state: graine)
        var out = ""
        if graine % 3 == 0 { out += "---\ntitre: Essai\nicon: 🎯\n---\n\n" }
        for _ in 0..<n {
            out += blocs[Int.random(in: 0..<blocs.count, using: &g)]
            out += ["\n\n", "\n", "\n\n\n", "\n\n"][Int.random(in: 0..<4, using: &g)]
        }
        if graine % 2 == 0 { out += "Fin sans retour à la ligne" }
        return out
    }

    /// Compare champ par champ ; rend `true` si tout est égal.
    @discardableResult
    static func compare(_ p: Analysis, _ s: Analysis, _ contexte: String) -> Bool {
        func trie(_ h: [HiddenRange]) -> [HiddenRange] {
            h.sorted { ($0.range.location, $0.range.length, $0.attach == .left ? 0 : 1) < ($1.range.location, $1.range.length, $1.attach == .left ? 0 : 1) }
        }
        let checks: [(String, Bool)] = [
            ("lignes", p.lines.starts == s.lines.starts && p.lines.nextStarts == s.lines.nextStarts),
            ("styles", p.styles == s.styles),
            ("spans", p.spans == s.spans),
            ("elements", p.elements == s.elements),
            ("escapes", p.escapes == s.escapes),
            ("toggles", p.toggles == s.toggles),
            ("images", p.images == s.images),
            ("equations", p.equations == s.equations),
            ("tables", p.tables == s.tables),
            ("caché", p.hidden.segments == s.hidden.segments),
            ("fin visible", p.hidden.lastVisibleEnd == s.hidden.lastVisibleEnd),
            ("caché brut", trie(p.rawHidden) == trie(s.rawHidden)),
            ("en-tête", p.yamlEnd == s.yamlEnd),
        ]
        var ok = true
        for (nom, egal) in checks where !egal {
            Issue.record("\(contexte) : \(nom) diffère")
            ok = false
        }
        if !ok, let l = zip(p.styles, s.styles).enumerated().first(where: { $0.element.0 != $0.element.1 })?.offset {
            Issue.record("première ligne différente : \(l) « \(s.lines.content(l)) » \(p.styles[l]) / \(s.styles[l])")
        }
        return ok
    }

    static func sequentielle(_ t: String) -> Analysis {
        Analyzer.analyze(t as NSString, resolveToggles: { $0.map(\.hasOpenAttribute) }, parallelAbove: .max, pieceLength: 0)
    }

    @Test func documentsVariesMemeAnalyse() {
        var enParallele = 0
        var essais = 0
        for graine in UInt64(1)...40 {
            let t = Self.document(graine: graine, blocs: 60)
            let ns = t as NSString
            let s = Self.sequentielle(t)
            for longueur in [30, 150, 600] {
                essais += 1
                if let pieces = Analyzer.parallelPieces(ns, lines: TextLines(ns), pieceLength: longueur) {
                    enParallele += 1
                    Self.compare(Analyzer.finish(pieces), s, "graine \(graine), morceaux de \(longueur)")
                }
                // Par l'entrée publique (morceaux ou repli) : toujours la même analyse.
                let a = Analyzer.analyze(ns, resolveToggles: { $0.map(\.hasOpenAttribute) }, parallelAbove: 0, pieceLength: longueur)
                Self.compare(a, s, "entrée, graine \(graine), morceaux de \(longueur)")
            }
        }
        // La plupart des documents se découpent (sinon le test ne vérifierait que le repli).
        #expect(enParallele * 2 > essais, "\(enParallele) / \(essais)")
    }

    @Test func grosDocumentDuBancEnMorceaux() throws {
        let bloc = "## Titre de section\n\nUn paragraphe avec du **gras**, de l'*italique*, un [lien](https://example.com) et du `code`.\n\n- un\n- deux\n  - trois\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n```swift\nlet x = 1\n```\n\n"
        let t = String(repeating: bloc, count: 300)
        let ns = t as NSString
        let pieces = try #require(Analyzer.parallelPieces(ns, lines: TextLines(ns), pieceLength: 2_000))
        #expect(Analyzer.candidateCuts(TextLines(ns), pieceLength: 2_000).count > 10)
        Self.compare(Analyzer.finish(pieces), Self.sequentielle(t), "banc")
    }

    @Test func documentDeTestSansDefinitionsNiRepliablesNiBlocsDEquation() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Corpus/document-test.md")
        var t = try String(contentsOf: url, encoding: .utf8)
        // Ce qui oblige à l'analyse d'un seul tenant, retiré : le reste doit se découper.
        t = t.components(separatedBy: "\n").filter { !$0.contains("]:") && !$0.contains("$$") && !$0.contains("details>") && !$0.contains("summary>") }.joined(separator: "\n")
        let ns = t as NSString
        let pieces = try #require(Analyzer.parallelPieces(ns, lines: TextLines(ns), pieceLength: 500))
        Self.compare(Analyzer.finish(pieces), Self.sequentielle(t), "document de test")
    }

    /// Une coupure apparente dans un bloc de code (ligne vide puis texte au bord gauche) : refusée, ou sans effet.
    @Test func coupureDansUnBlocDeCodeRefusee() {
        let t = (0..<40).map { "Paragraphe \($0).\n\n```\ncode\n\nBord gauche dans le code \($0)\n```\n" }.joined(separator: "\n")
        let ns = t as NSString
        let s = Self.sequentielle(t)
        if let pieces = Analyzer.parallelPieces(ns, lines: TextLines(ns), pieceLength: 20) {
            Self.compare(Analyzer.finish(pieces), s, "code")
        }
        let a = Analyzer.analyze(ns, resolveToggles: { $0.map(\.hasOpenAttribute) }, parallelAbove: 0, pieceLength: 20)
        Self.compare(a, s, "code, entrée")
        #expect(s.styles.contains { $0.kind == .code })
    }

    /// Un bloc de code ouvert sans fin : tout ce qui suit est du code ; aucune coupure ne doit le casser.
    @Test func blocDeCodeSansFin() {
        let t = String(repeating: "Texte.\n\n", count: 30) + "```\n" + String(repeating: "Bord gauche\n\n", count: 30)
        let ns = t as NSString
        let a = Analyzer.analyze(ns, resolveToggles: { $0.map(\.hasOpenAttribute) }, parallelAbove: 0, pieceLength: 25)
        Self.compare(a, Self.sequentielle(t), "code sans fin")
    }

    /// Ce qui vaut pour tout le texte : définitions de liens, repliables, équations en bloc, `\r`, HTML sur plusieurs
    /// lignes. Pas de morceaux.
    @Test(arguments: ["[ref]: https://example.com", "<details>\n<summary>Titre</summary>\n\ncorps\n</details>",
                      "$$\nx^2\n$$", "Fin de ligne\r\nWindows", "<!--\ncommentaire\n\nsur plusieurs lignes\n-->"])
    func renonceAuxMorceaux(_ global: String) {
        let t = String(repeating: "Un paragraphe.\n\nUn autre.\n\n", count: 40) + global + "\n\n" + String(repeating: "Encore.\n\n", count: 40)
        let ns = t as NSString
        #expect(Analyzer.parallelPieces(ns, lines: TextLines(ns), pieceLength: 30) == nil)
        let a = Analyzer.analyze(ns, resolveToggles: { $0.map(\.hasOpenAttribute) }, parallelAbove: 0, pieceLength: 30)
        Self.compare(a, Self.sequentielle(t), "repli")
    }

    /// Après une analyse en morceaux, la frappe repart de l'analyse partielle comme avant.
    @Test func frappeApresAnalyseEnMorceaux() {
        let t = Self.document(graine: 7, blocs: 80)
        let ns = t as NSString
        let a = Analyzer.analyze(ns, resolveToggles: { $0.map(\.hasOpenAttribute) }, parallelAbove: 0, pieceLength: 100)
        let position = ns.length / 2
        let nouveau = NSMutableString(string: ns)
        nouveau.insert("mot ", at: position)
        let u = Analyzer.update(a, text: nouveau, edited: NSRange(location: position, length: 4), delta: 4,
                                resolveToggles: { $0.map(\.hasOpenAttribute) })
        Self.compare(u, Self.sequentielle(nouveau as String), "frappe")
    }
}
