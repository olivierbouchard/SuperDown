import Foundation
import Testing
@testable import SuperDownCore

@Suite struct AnalyseTests {
    @Test func titreEtItaliqueAccentue() {
        #expect(visible("# Titre *é*") == "Titre é")
        #expect(analyse("# Titre *é*").styles[0].kind == .heading(1))
    }

    @Test func titreSurLaLigneDeLaPuce() {
        let s = "- # Titre\n* ## Sous-titre **gras** ##\n1. ### Numéroté\n> + #### Dans une citation\n"
        #expect(visible(s) == "Titre\nSous-titre gras\nNuméroté\nDans une citation")
        let a = analyse(s)
        #expect(a.styles[0].kind == .heading(1) && a.styles[0].marker == .bullet(level: 0) && a.styles[0].indent == 1)
        #expect(a.styles[0].prefix == ("- # " as NSString).length)
        #expect(a.styles[1].kind == .heading(2) && a.styles[1].marker == .bullet(level: 0))
        #expect(a.styles[1].prefix == ("* ## " as NSString).length)
        #expect(a.spans.contains { $0.style == .strong })
        #expect(a.styles[2].kind == .heading(3) && a.styles[2].marker == .number(1))
        #expect(a.styles[2].prefix == ("1. ### " as NSString).length)
        #expect(a.styles[3].kind == .heading(4) && a.styles[3].marker == .bullet(level: 0) && a.styles[3].quote == 1)
        #expect(a.styles[3].prefix == ("> + #### " as NSString).length)
        #expect(a.string as String == s)
    }

    @Test func misesEnFormeDansLeTexte() {
        let s = "Un **gras** et \\*pas\\* et `code` et [lien](http://x.y) ~~barré~~ <u>sou</u>"
        #expect(visible(s) == "Un gras et *pas* et code et lien barré sou")
        let styles = analyse(s).spans.map(\.style)
        #expect(styles.contains(.strong) && styles.contains(.code) && styles.contains(.strike) && styles.contains(.underline))
        #expect(styles.contains(.link("http://x.y")))
    }

    @Test func marqueursSeulsRestentVisibles() {
        for s in ["-", "*", "+", "1.", "1)", "  -", "  1."] {
            let a = analyse(s)
            #expect(a.styles[0].marker == nil, "\(s)")
            #expect(visible(s) == s, "\(s)")
            #expect(a.string as String == s)
        }
    }

    @Test func espaceActiveLesListes() {
        for s in ["- ", "* ", "+ ", "1. ", "1) ", "- texte collé"] {
            let a = analyse(s)
            #expect(a.styles[0].marker != nil, "\(s)")
            #expect(a.string as String == s)
        }
        let imbrique = analyse("- parent\n  - ")
        #expect(imbrique.styles[1].marker == .bullet(level: 1))
        #expect(imbrique.string as String == "- parent\n  - ")
    }

    @Test func espaceActiveLesTaches() {
        for s in ["- [ ] ", "- [x] "] {
            #expect(analyse(s).styles[0].marker == .task(checked: s.contains("x")), "\(s)")
            #expect(analyse(s).string as String == s)
        }
        for s in ["- [ ]", "- [x]"] {
            #expect(analyse(s).styles[0].marker == .bullet(level: 0), "\(s)")
            #expect(visible(s) == String(s.dropFirst(2)), "\(s)")
        }
    }

    @Test func pasDeListeAuMilieuOuSansEspace() {
        for s in ["texte - suite", "-abc", "-1", "---"] {
            #expect(analyse(s).styles[0].marker == nil, "\(s)")
            #expect(analyse(s).string as String == s)
        }
        #expect(analyse("a\n\n---\n\nb").styles[2].kind == .rule)
    }

    @Test func effacerEspaceRetireLaListe() {
        #expect(analyse("- ").styles[0].marker == .bullet(level: 0))
        #expect(analyse("-").styles[0].marker == nil)
        #expect(visible("-") == "-")
    }

    @Test func marqueurImbriqueNeSoulignePasLeParent() {
        for marker in ["-", "*", "+", "1.", "1)"] {
            for space in ["", " "] {
                let s = "- **parent**\n  \(marker)\(space)"
                let a = analyse(s)
                #expect(a.styles[0].kind == .text, "\(s)")
                #expect(a.styles[0].marker == .bullet(level: 0))
                #expect(a.spans.contains { $0.style == .strong })
                #expect(a.styles[1].kind == .text && !a.styles[1].isHidden, "\(s)")
                let expected: Marker? = space.isEmpty ? nil
                    : marker.first == "1" ? .number(1) : .bullet(level: 1)
                #expect(a.styles[1].marker == expected, "\(s)")
                #expect(visible(s) == (space.isEmpty ? "parent\n\(marker)" : "parent\n"), "\(s)")
                #expect(a.string as String == s)
            }
        }
    }

    @Test func marqueurSeulNeCreePasDeTitreMaisSoulignementReelOui() {
        for marker in ["-", "- ", "  -", "  - ", "*", "+"] {
            let s = "**texte**\n\(marker)"
            let a = analyse(s)
            #expect(a.styles[0].kind == .text, "\(s)")
            #expect(!a.styles[1].isHidden, "\(s)")
            #expect(a.string as String == s)
        }
        for (underline, level) in [("---", 2), ("===", 1)] {
            let s = "**Titre**\n\(underline)\n\nsuite"
            let a = analyse(s)
            #expect(a.styles[0].kind == .heading(level))
            #expect(a.styles[1].isHidden)
            #expect(visible(s) == "Titre\nsuite")
            #expect(a.string as String == s)
        }
        let code = analyse("```\n-\n- \n```")
        #expect(code.styles[1].kind == .code && code.styles[1].marker == nil)
        #expect(code.styles[2].kind == .code && code.styles[2].marker == nil)
    }

    @Test func listesEtTaches() {
        let s = "- [ ] tâche\n  - sous *it*\n1. un\n2. deux"
        #expect(visible(s) == "tâche\nsous it\nun\ndeux")
        let a = analyse(s)
        #expect(a.styles[0].marker == .task(checked: false))
        #expect(a.styles[0].taskBox == NSRange(location: 2, length: 3))
        #expect(a.styles[1].marker == .bullet(level: 1))
        #expect(a.styles[1].indent == 2)
        #expect(a.styles[3].marker == .number(2))
    }

    @Test func citationEtSeparateur() {
        #expect(visible("> cite **b**") == "cite b")
        let a = analyse("a\n\n---\n\nb")
        #expect(a.styles[2].kind == .rule)
        #expect(visible("a\n\n---\n\nb") == "a\n\nb") // la ligne du séparateur reste (vide), dessinée
    }

    @Test func lignesVidesEntreLesBlocs() {
        #expect(visible("abc\n\ndef") == "abc\ndef")
        #expect(visible("abc\n\n\n\ndef") == "abc\n\ndef") // un bloc vide entre les deux
        #expect(analyse("abc\n\n\n\ndef").styles[2].kind == .empty)
        #expect(visible("abc\n") == "abc") // la fin de ligne finale ne fait pas de ligne en plus
        #expect(visible("abc\r\n\r\ndef") == "abc\r\ndef")
    }

    @Test func blocDeCode() {
        let s = "avant\n\n```swift\nlet a = 1\n```\n"
        #expect(visible(s) == "avant\nlet a = 1")
        let a = analyse(s)
        #expect(a.styles[3].kind == .code && a.styles[3].codeFirst && a.styles[3].codeLast)
        #expect(a.styles[2].isHidden && a.styles[4].isHidden)
    }

    /// L'en-tête YAML n'est plus affiché en mode Notion (décision Q47) ; le texte reste dans le fichier.
    @Test func enTeteYAMLCache() {
        let s = "---\ntitre: x\n---\n\n# Titre"
        let a = analyse(s)
        #expect(a.styles[0].isHidden && a.styles[2].isHidden)
        #expect(a.styles[4].kind == .heading(1))
        #expect(visible(s) == "Titre")
    }

    @Test func titreSouligne() {
        #expect(visible("Titre\n===\n\nsuite") == "Titre\nsuite")
    }

    @Test func documentDeTestSansSymbolesVisibles() throws {
        let url = try #require(Bundle.module.url(forResource: "document-test", withExtension: "md", subdirectory: "Corpus"))
        let text = try String(contentsOf: url, encoding: .utf8)
        let a = analyse(text)
        let ns = a.string
        for l in 0..<a.lines.count where a.styles[l].kind != .raw && a.styles[l].kind != .code {
            var out = [unichar]()
            for i in a.lines.starts[l]..<a.lines.contentEnds[l] where !a.hidden.isHidden(i) { out.append(ns.character(at: i)) }
            let line = String(utf16CodeUnits: out, count: out.count)
            #expect(!line.contains("**") && !line.contains("](") && !line.hasPrefix("#") && !line.hasPrefix("- ")
                    && !line.hasPrefix("> ") && !line.contains("`"), "ligne \(l + 1) : « \(line) »")
        }
    }

    @Test func blocRepliableFermeEtOuvert() {
        let s = "<details>\n<summary>Titre **gras**</summary>\n\nContenu\n\n</details>"
        #expect(visible(s) == "Titre gras")
        let ferme = analyse(s)
        #expect(ferme.toggles.count == 1)
        #expect(ferme.toggles[0].startLine == 0 && ferme.toggles[0].summaryLine == 1 && ferme.toggles[0].endLine == 5)
        #expect(ferme.styles[1].marker == .toggle(open: false))
        #expect(ferme.spans.map(\.style).contains(.strong))
        #expect(ferme.styles[3].isHidden)

        #expect(visible(s, open: true) == "Titre gras\nContenu")
        let ouvert = analyse(s, open: true)
        #expect(ouvert.styles[1].marker == .toggle(open: true))
        #expect(!ouvert.styles[3].isHidden && ouvert.styles[3].toggle == 1)

        let attrOpen = "<details open>\n<summary>Ouvert</summary>\n\nDedans\n\n</details>"
        #expect(visible(attrOpen) == "Ouvert\nDedans")
        #expect(analyse(attrOpen).styles[1].marker == .toggle(open: true))
    }

    @Test func blocRepliableCompactImbriqueEtDansDuCode() {
        let compact = "<details><summary>Un</summary>\nDeux\n</details>"
        #expect(visible(compact) == "Un")
        #expect(visible(compact, open: true) == "Un\nDeux")

        let imbrique = "<details open>\n<summary>Parent</summary>\n\n<details open>\n<summary>Enfant</summary>\n\nTexte\n\n</details>\n\n</details>"
        let a = analyse(imbrique)
        #expect(a.toggles.count == 2)
        #expect(a.styles[1].toggle == 1 && a.styles[4].toggle == 2 && a.styles[6].toggle == 2)
        #expect(visible(imbrique, open: false) == "Parent")

        let code = "```\n<details>\n<summary>x</summary>\n</details>\n```"
        #expect(analyse(code).toggles.isEmpty)
        #expect(analyse("> citation").toggles.isEmpty && analyse("> citation").styles[0].quote == 1)
    }
}

/// Un titre souligné (`---` ou `===` sous le texte) dont la première ligne commence par `#` (sans espace après, donc
/// pas un titre `# Titre`) : c'est un titre souligné, sur toutes ses lignes ; la fermeture `##` d'un titre `#` n'y est
/// pas cherchée (elle lisait au-delà de la ligne : exception de `NSString`, trouvée par l'oracle des empreintes).
@Suite struct TitreSouligneTests {
    @Test func premiereLigneEnDiese() {
        let a = analyse("#é titre ```x\nTexte\n---")
        #expect(a.styles[0].kind == .heading(2))
        #expect(a.styles[1].kind == .heading(2))
        #expect(a.styles[2].isHidden)
    }
}
