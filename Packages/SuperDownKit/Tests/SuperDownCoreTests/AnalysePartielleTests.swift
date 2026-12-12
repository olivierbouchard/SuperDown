import Foundation
import Testing
@testable import SuperDownCore

/// L'analyse partielle (seul le morceau touché par une frappe est réanalysé) doit donner exactement l'analyse
/// complète : l'oracle compare les deux après chaque modification, sur des documents variés et des milliers de
/// modifications (dont aléatoires, graine fixe).
@Suite struct AnalysePartielleTests {
    static let documents: [String] = [
        corpus,
        "Un paragraphe.\n\nUn autre paragraphe, **gras** et *italique*.\n\n- un\n- # titre de liste\n  - trois\n\n1. a\n2. ## b\n\nFin.",
        "---\ntitre: x\n\ntags: [a]\n---\n\n# Titre\n\nTexte.\n\n```swift\nlet a = 1\n\nlet b = 2\n```\n\nSuite.\n",
        "> Citation\n> sur deux lignes\n\n> [!NOTE]\n> Encadré\n\nTexte\n\n- [ ] tâche\n- [x] faite\n\n    code indenté\n\n    encore\n\nFin",
        "<details>\n<summary>Titre</summary>\n\nCorps du repliable.\n\n</details>\n\nAprès.\n\n<details open>\n<summary>B</summary>\n\nb\n\n</details>\n",
        "| a | b |\n| --- | :---: |\n| 1 | 2 |\n| 3 | `x\\|y` |\n\nTexte entre.\n\n| c |\n| - |\n| 4 |\n\n![image](photo.jpg)\n\nUne ![petite](p.png) image.\n",
        "Titre\n=====\n\nSous-titre\n---\n\n***\n\n<div>\nhtml\n</div>\n\n<!-- commentaire\n\nsur plusieurs lignes -->\n\nTexte \\*échappé\\*.\n\n",
        "- liste\n\n  suite de l'élément\n\n- autre élément\n\nParagraphe\n\n\n\nAprès deux lignes vides\n\n\nFin\n\n",
        "",
        "x",
        "```\nouvert sans fin\n\ntexte\n",
        // Tableaux : alignements, cellules en forme, `\|` dans du code, lignes de longueurs différentes, ligne sans
        // barre qui continue le tableau ; tableaux dans une citation et dans une liste ; sans barres de bord.
        "| a | b | c |\n| :- | :-: | -: |\n| 1 | **2** | `3\\|4` |\n| x | y |\n| 5 | 6 | 7 | 8 |\n| ![i](p.png) | [l](u) | <br> |\nsuite sans barre\n\nFin",
        "> | q | r |\n> | - | - |\n> | 1 | 2 |\n> | 3 | *4* |\n\n- élément\n\n  | l | m |\n  | - | - |\n  | 1 | 2 |\n  | 3 | 4 |\n\nFin",
        "a | b\n- | -\n1 | 2\n3 | 4\n\n| x |\n|---|\n| y |\n| z |\n",
        // Liens et images par référence : une définition (ajoutée, supprimée, modifiée par la frappe) change des
        // paragraphes ailleurs dans le texte.
        "Voir [a][b] et [b], puis ![image][i].\n\nAutre paragraphe [c][b] et [zz].\n\n[b]: http://x\n\nEntre deux.\n\n[i]: photo.png \"titre\"\n\nFin [lien][zz].\n",
        // Fins de ligne Windows.
        "Titre\r\n=====\r\n\r\nUn paragraphe **gras**.\r\n\r\n- a\r\n- b\r\n\r\n```\r\ncode\r\n\r\n```\r\n\r\n> cité\r\n\r\nFin\r\n",
        // Équations dans le texte et en bloc, prix en dollars, code et liens.
        "Soit $x^2 + y^2 = z^2$ et $a_1 + b_1$.\n\nÇa coûte $5 et $10.\n\n$$\n\\frac{a}{b}\n$$\n\nUne `$eq$` et [u](http://x/$a$/$b$).\n",
        // Liens entre pages `[[nom]]` (issue #15), avec libellé, titre, image `![[…]]` et code.
        "Voir [[note-a]] et [[b|libellé]], ![[img.png]] et `[[code]]`.\n\n- [[liste]]\n\n> [[cité#titre]] $x$\n",
        // Encadrés (`> [!NOTE]`) : titre, type inconnu, repli, suite paresseuse, tableau et citation dans l'encadré.
        "> [!WARNING] Titre **gras**\n> Corps\n> - liste\n\n> [!bidule]-\n> | a | b |\n> | - | - |\n> | 1 | 2 |\n\n> [!tip]\n> a\nsuite\n> > cité\n\nFin\n",
        // Notes de bas de page : appels numérotés dans l'ordre, définitions sur plusieurs lignes, code, orphelin.
        "Texte[^b] et[^a], `[^a]`, orphelin[^z].\n\n# Titre[^a]\n\n[^a]: Note A\n  suite\n[^b]: https://example.com\n\nFin[^b].\n",
        // Adresses écrites telles quelles (Q152) : web, www., courriel, mise en forme dans l'adresse, code, tableau.
        "Voir https://exemple.com/a_b*c*d et www.exemple.fr.\n\n- moi@exemple.fr\n\n**https://a.fr/*x*y** `https://b.fr`\n\n| u |\n| - |\n| www.c.fr |\n",
        // Surlignage `==…==` (Q152 5/11) : paragraphe, titre, liste, sur deux lignes, avec gras, code, tableau, `a == b`.
        "Un ==mot== et a == b.\n\n# Titre ==t==\n\n- ==**x**== `==c==`\n\n==a\nb==\n\n| ==u== |\n| - |\n| x==y==z |\n",
    ]

    static var corpus: String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Corpus/document-test.md")
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    /// Bouts de texte insérés par les modifications : ils ouvrent ou ferment des blocs, fusionnent ou séparent.
    static let bouts = ["x", " ", "\n", "\n\n", "```", "~~~", "- ", "1. ", "> ", "# ", "|", " | ", "---", "===",
                        "<details>", "</details>", "<summary>t</summary>", "<!--", "-->", "**", "`", "[", "](u)", "    ",
                        "\\", "![a](b.png)", "- [ ] ", "<div>", "\n---\n", "é", "😀", "[r]: http://x", "\t",
                        "\n\n[zz]: http://y\n\n", "[b]", "\r\n", "\r", "\r\n\r\n",
                        "\\|", "| ", " |", "| x | y |", ":-:",
                        "$", "$$", "$x_1$", "\n$$\n", "\\$",
                        "[[", "]]", "[[x]]", "[!NOTE]", "[!tip] T", "> [!NOTE]\n> ", "-",
                        "[^a]", "[^1]", "\n[^1]: n", "[^", "^", "]:",
                        "https://", "www.", "@", "a@b.fr", ".fr", "*", ")", "==", "=", "\\="]

    /// Applique une modification et compare l'analyse partielle (ou son repli) à l'analyse complète.
    /// La modification n'a réanalysé qu'une ligne de tableau (le chemin le plus court).
    static func ligneDeTableau(_ a: Analysis) -> Bool {
        guard let g = a.region else { return false }
        return g.newEnd - g.start == 1 && a.styles[g.start].kind == .table
    }

    static func verifier(_ avant: Analysis, _ texte: String, remplace r: NSRange, par bout: String) -> (Analysis, Bool) {
        let nouveau = (texte as NSString).replacingCharacters(in: r, with: bout) as NSString
        let edited = NSRange(location: r.location, length: (bout as NSString).length)
        let delta = (bout as NSString).length - r.length
        let ouvert: ([ToggleBlock]) -> [Bool] = { $0.map(\.hasOpenAttribute) }
        let partielle = Analyzer.partial(avant, text: nouveau, edited: edited, delta: delta, resolveToggles: ouvert)
        let complete = Analyzer.analyze(nouveau, resolveToggles: ouvert)
        if let p = partielle { identiques(p, complete, contexte: "\(texte.debugDescription) [\(r)] ← \(bout.debugDescription)") }
        // La zone rapportée par `NSTextStorage` peut être plus large que les caractères changés (attributs posés en
        // même temps) : élargie de 0 à 3 caractères de chaque côté, le résultat doit rester le même.
        let avantLarge = min(edited.location, (r.location + bout.count) % 4)
        let apresLarge = min(nouveau.length - edited.upperBound, (r.location + 1) % 4)
        if avantLarge + apresLarge > 0 {
            let large = NSRange(location: edited.location - avantLarge, length: edited.length + avantLarge + apresLarge)
            if let p = Analyzer.partial(avant, text: nouveau, edited: large, delta: delta, resolveToggles: ouvert) {
                identiques(p, complete, contexte: "élargie \(large) : \(texte.debugDescription) [\(r)] ← \(bout.debugDescription)")
            }
        }
        return (partielle ?? complete, partielle != nil)
    }

    static func identiques(_ p: Analysis, _ c: Analysis, contexte: String) {
        let ordre: (HiddenRange, HiddenRange) -> Bool = {
            ($0.range.location, $0.range.length, $0.attach == .left ? 0 : 1) < ($1.range.location, $1.range.length, $1.attach == .left ? 0 : 1)
        }
        let ok = p.styles == c.styles && p.spans == c.spans && p.elements == c.elements && p.escapes == c.escapes
            && p.toggles == c.toggles && p.images == c.images && p.tables == c.tables && p.equations == c.equations
            && p.hidden.segments == c.hidden.segments && p.hidden.lastVisibleEnd == c.hidden.lastVisibleEnd
            && p.rawHidden.sorted(by: ordre) == c.rawHidden.sorted(by: ordre) && p.yamlEnd == c.yamlEnd
            && p.lines.starts == c.lines.starts
        let champs = [("styles", p.styles == c.styles), ("spans", p.spans == c.spans), ("elements", p.elements == c.elements),
                      ("escapes", p.escapes == c.escapes), ("toggles", p.toggles == c.toggles), ("images", p.images == c.images),
                      ("tables", p.tables == c.tables), ("equations", p.equations == c.equations),
                      ("hidden", p.hidden.segments == c.hidden.segments),
                      ("lastVisibleEnd", p.hidden.lastVisibleEnd == c.hidden.lastVisibleEnd),
                      ("rawHidden", p.rawHidden.sorted(by: ordre) == c.rawHidden.sorted(by: ordre)), ("yamlEnd", p.yamlEnd == c.yamlEnd)]
            .filter { !$0.1 }.map(\.0)
        #expect(ok, "analyse partielle différente (\(champs.joined(separator: ", "))) : \(contexte.prefix(300))")
        if !ok, let l = (0..<min(p.styles.count, c.styles.count)).first(where: { p.styles[$0] != c.styles[$0] }) {
            Issue.record("première ligne différente : \(l) \(c.lines.content(l).debugDescription)\npartielle \(p.styles[l])\ncomplète \(c.styles[l])")
        }
    }

    /// Une frappe à chaque position de chaque document, avec chaque bout ; plus des suppressions.
    @Test func chaquePositionChaqueBout() {
        var cas = 0, partielles = 0, tableau = 0
        for doc in Self.documents {
            let a = Analyzer.analyze(doc as NSString)
            let n = (doc as NSString).length
            let pas = max(1, n / 60)
            for p in stride(from: 0, through: n, by: pas) {
                for bout in Self.bouts {
                    let (b, partielle) = Self.verifier(a, doc, remplace: NSRange(location: p, length: 0), par: bout)
                    cas += 1; if partielle { partielles += 1 }; if Self.ligneDeTableau(b) { tableau += 1 }
                }
                for longueur in [1, 2, 5] where p + longueur <= n {
                    let r = (doc as NSString).rangeOfComposedCharacterSequences(for: NSRange(location: p, length: longueur))
                    let (_, partielle) = Self.verifier(a, doc, remplace: r, par: "")
                    cas += 1; if partielle { partielles += 1 }
                }
            }
        }
        print("ORACLE positions : \(cas) cas, \(partielles) partielles, dont \(tableau) en une ligne de tableau")
        // L'analyse partielle doit servir pour de vrai (sinon l'oracle ne prouve rien).
        #expect(partielles * 3 > cas)
    }

    /// Des suites de modifications aléatoires (graine fixe) : chaque analyse partielle sert de point de départ à la
    /// suivante, comme dans l'éditeur.
    @Test func suitesAleatoires() {
        // Sans les bouts qui imposent l'analyse complète jusqu'à la fin de la suite (définitions de liens, `\r`).
        // `\r\n` est un seul caractère pour `String` : chercher l'unité UTF-16.
        let sur: (String) -> Bool = { !$0.contains("]:") && !$0.utf16.contains(13) }
        let (cas, partielles) = Self.suites(Self.documents.filter(sur), bouts: Self.bouts.filter(sur))
        print("ORACLE aléatoire : \(cas) cas, \(partielles) partielles")
        // Les documents d'une ligne, à repliables ou à code sans fin se replient presque toujours (voulu).
        #expect(partielles * 4 > cas)
    }

    /// Les mêmes suites avec tous les bouts : définitions de liens et `\r` ajoutés, cassés ou supprimés par la frappe.
    @Test func suitesAleatoiresAvecReplis() {
        let (cas, partielles) = Self.suites(Self.documents, bouts: Self.bouts)
        print("ORACLE aléatoire avec replis : \(cas) cas, \(partielles) partielles")
    }

    static func suites(_ documents: [String], bouts: [String]) -> (Int, Int) {
        var lignesTableau = 0
        defer { print("ORACLE aléatoire : \(lignesTableau) en une ligne de tableau") }
        var rng = Graine(42)
        var cas = 0, partielles = 0
        for doc in documents {
            var texte = doc
            var a = Analyzer.analyze(texte as NSString)
            for pas in 0..<1000 {
                // Repartir du document tous les 25 pas : une définition de lien ou un `<!--` sans fin impose ensuite
                // l'analyse complète à toutes les modifications.
                if pas % 25 == 0 {
                    texte = doc
                    a = Analyzer.analyze(texte as NSString)
                }
                let ns = texte as NSString
                let p = Int(rng.next() % UInt64(ns.length + 1))
                var r = NSRange(location: p, length: 0)
                let bout: String
                if rng.next() % 3 == 0, ns.length > 0 {
                    let fin = min(ns.length, p + Int(rng.next() % 6))
                    r = ns.rangeOfComposedCharacterSequences(for: NSRange(location: min(p, ns.length - 1), length: max(1, fin - p)))
                    bout = rng.next() % 2 == 0 ? "" : bouts[Int(rng.next() % UInt64(bouts.count))]
                } else {
                    // Ne pas couper un caractère composé (émoji) en deux.
                    if p > 0, p < ns.length { r.location = ns.rangeOfComposedCharacterSequence(at: p).location }
                    bout = bouts[Int(rng.next() % UInt64(bouts.count))]
                }
                let (b, partielle) = Self.verifier(a, texte, remplace: r, par: bout)
                cas += 1; if partielle { partielles += 1 }; if Self.ligneDeTableau(b) { lignesTableau += 1 }
                texte = ns.replacingCharacters(in: r, with: bout)
                a = b
            }
        }
        return (cas, partielles)
    }

    /// Fins de ligne `\r\n` coupées en deux (insertion entre `\r` et `\n`, suppression de l'un des deux) et fins de
    /// ligne `\r` seules : ce que les suites aléatoires, qui ne coupent pas un caractère composé, ne font pas.
    @Test func finsDeLigneWindowsCoupees() {
        let docs = Self.documents.filter { $0.utf16.contains(13) }
            + ["Un\rdeux\r\rtrois **gras**\r\r- a\r- b\r\rFin\r", "Un\r\n\r\nMélange\n\r\nde fins\r\rde ligne\n\nFin"]
        var cas = 0
        for doc in docs {
            let ns = doc as NSString
            let a = Analyzer.analyze(ns)
            for p in 0...ns.length {
                let avantCR = p > 0 && ns.character(at: p - 1) == 13
                let surCR = p < ns.length && ns.character(at: p) == 13
                let surLF = p < ns.length && ns.character(at: p) == 10
                guard avantCR || surCR || surLF else { continue }
                for bout in ["x", "\n", "\r", "\r\n", "\n\n", "- ", "```", ""] {
                    let r = NSRange(location: p, length: bout.isEmpty ? (p < ns.length ? 1 : 0) : 0)
                    _ = Self.verifier(a, doc, remplace: r, par: bout)
                    cas += 1
                }
            }
        }
        print("ORACLE fins de ligne : \(cas) cas")
        #expect(cas > 100)
    }

    /// Frappe dans une cellule d'un tableau de 200 lignes : seule la ligne touchée est réanalysée.
    @Test func frappeDansUneCellule() {
        var t = "# Tableaux\n\n| Produit | Prix | Commentaire |\n| --- | ---: | --- |\n"
        for r in 1...200 { t += "| Article \(r) | \(r),00 € | Une note **courte** \(r) |\n" }
        t += "\nFin\n"
        let doc = t as NSString
        let a = Analyzer.analyze(doc)
        let p = doc.range(of: "| Article 100 |").location + 10
        let (b, partielle) = Self.verifier(a, t, remplace: NSRange(location: p, length: 0), par: "x")
        #expect(partielle)
        #expect(b.region.map { $0.newEnd - $0.start } == 1)
    }

    /// Frappe d'un caractère dans un paragraphe du document de test répété 10 fois (le banc) : analyse partielle.
    @Test func frappeDansLeDocumentLong() {
        let doc = String(repeating: Self.corpus, count: 10) as NSString
        let a = Analyzer.analyze(doc)
        // Le premier paragraphe d'une section (hors repliable), dans la dernière copie du document.
        let p = doc.range(of: "## Section 2\n\nCe paragraphe sert", options: .backwards).location + 40
        let (_, partielle) = Self.verifier(a, doc as String, remplace: NSRange(location: p, length: 0), par: "x")
        #expect(partielle)
    }
}

/// Générateur pseudo-aléatoire à graine fixe (SplitMix64).
struct Graine {
    var etat: UInt64
    init(_ graine: UInt64) { etat = graine }
    mutating func next() -> UInt64 {
        etat &+= 0x9E3779B97F4A7C15
        var z = etat
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
