import Foundation
import Testing
@testable import SuperDownCore

/// Les encadrés (callouts) de GitHub et d'Obsidian : `> [!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`,
/// `[!CAUTION]` en tête d'une citation (audit MD-7, Q109).
@Suite struct EncadresTests {
    // MARK: Analyse

    @Test func lesCinqTypesCasseIndifferente() {
        let cas: [(String, CalloutKind)] = [("NOTE", .note), ("tip", .tip), ("Important", .important),
                                            ("WARNING", .warning), ("caution", .caution)]
        for (nom, type) in cas {
            let a = analyse("> [!\(nom)]\n> Corps")
            #expect(a.styles[0].callout == type, "\(nom)")
            #expect(a.styles[1].callout == type, "\(nom)")
            #expect(a.styles[0].calloutFirst && !a.styles[1].calloutFirst)
            #expect(a.styles[1].calloutLast && !a.styles[0].calloutLast)
        }
    }

    @Test func leMarqueurEstCacheLeTexteResteTelQuel() {
        let s = "> [!NOTE]\n> Corps de l'encadré"
        #expect(visible(s) == "\nCorps de l'encadré")
        let a = analyse(s)
        #expect(a.styles[0].prefix == ("> [!NOTE]" as NSString).length)
        #expect(a.string as String == s, "l'analyse ne change jamais le texte")
    }

    @Test func titreApresLeType() {
        let s = "> [!warning] Mon **titre**\n> Corps"
        #expect(visible(s) == "Mon titre\nCorps")
        let a = analyse(s)
        #expect(a.styles[0].callout == .warning)
        #expect(a.styles[0].prefix == ("> [!warning] " as NSString).length)
        #expect(a.spans.contains { $0.style == .strong }, "le titre garde sa mise en forme")
        #expect(Callout.title(line: 0, in: a) == "Mon **titre**")
        #expect(Callout.title(line: 0, in: analyse("> [!TIP]\n> x")) == nil)
    }

    @Test func typeInconnuDevientNote() {
        let a = analyse("> [!bidule] Titre\n> Corps")
        #expect(a.styles[0].callout == .note)
        #expect(a.styles[0].prefix == ("> [!bidule] " as NSString).length)
    }

    @Test func repliObsidianAccepte() {
        for s in ["> [!note]- Replié\n> Corps", "> [!note]+ Déplié\n> Corps", "> [!note]-\n> Corps"] {
            let a = analyse(s)
            #expect(a.styles[0].callout == .note, "\(s.debugDescription)")
            #expect(!visible(s).contains("-") && !visible(s).contains("+"), "\(s.debugDescription)")
        }
    }

    @Test func encadreSeulSurUneLigne() {
        let a = analyse("> [!NOTE]")
        #expect(a.styles[0].callout == .note && a.styles[0].calloutFirst && a.styles[0].calloutLast)
    }

    @Test func finDuBloc() {
        let a = analyse("> [!TIP]\n> a\n> b\n\nAprès\n\n> Citation")
        #expect(a.styles[0...2].allSatisfy { $0.callout == .tip })
        #expect(a.styles[2].calloutLast)
        #expect(a.styles[4].callout == nil, "le paragraphe d'après")
        #expect(a.styles[6].callout == nil, "la citation d'après")
    }

    @Test func suiteParesseuseDansLEncadre() {
        // Une ligne sans `>` qui continue le paragraphe (CommonMark) fait partie de la citation, donc de l'encadré.
        let a = analyse("> [!NOTE]\n> a\nsuite\n\nAprès")
        #expect(a.styles[2].callout == .note && a.styles[2].calloutLast)
        #expect(a.styles[4].callout == nil)
    }

    @Test func citationNormaleNonTouchee() {
        for s in ["> Citation\n> suite", "> [lien](u) cité", "> [!NOTE]texte collé", "> \\[!NOTE]", "> [!] vide",
                  "[!NOTE] hors citation", "> - [!NOTE] dans une liste"] {
            let a = analyse(s)
            #expect(a.styles.allSatisfy { $0.callout == nil }, "\(s.debugDescription)")
        }
        #expect(visible("> Citation\n> suite") == "Citation\nsuite")
    }

    @Test func pasDansUneListeNiUneCitationImbriquee() {
        // GitHub : un encadré ne s'imbrique pas dans un autre élément.
        #expect(analyse("- élément\n\n  > [!NOTE]\n  > x").styles.allSatisfy { $0.callout == nil })
        #expect(analyse("> > [!NOTE]\n> > x").styles.allSatisfy { $0.callout == nil })
        // Mais une citation dans un encadré reste dans l'encadré.
        let a = analyse("> [!NOTE]\n> a\n> > cité")
        #expect(a.styles[2].callout == .note && a.styles[2].quote == 2)
    }

    @Test func lePremierEnfantDoitEtreUnParagraphe() {
        #expect(analyse("> # [!NOTE]\n> x").styles.allSatisfy { $0.callout == nil })
        #expect(analyse("> ```\n> [!NOTE]\n> ```").styles.allSatisfy { $0.callout == nil })
    }

    @Test func finsDeLigneWindows() {
        let s = "> [!NOTE] T\r\n> Corps\r\n\r\nFin"
        let a = analyse(s)
        #expect(a.styles[0].callout == .note && a.styles[1].calloutLast && a.styles[3].callout == nil)
        #expect(visible(s).hasPrefix("T\r\nCorps"))
    }

    /// Frappe dans une cellule d'un tableau d'un encadré : seule la ligne est réanalysée (chemin le plus court), et
    /// elle reste dans l'encadré, comme après une analyse complète.
    @Test func frappeDansUnTableauDEncadre() {
        let t = "> [!NOTE]\n> | a | b |\n> | - | - |\n> | 1 | 2 |\n> | 3 | 4 |\n\nFin"
        let doc = t as NSString
        let a = Analyzer.analyze(doc)
        let p = doc.range(of: "| 3 |").location + 3
        let (b, partielle) = AnalysePartielleTests.verifier(a, t, remplace: NSRange(location: p, length: 0), par: "x")
        #expect(partielle && AnalysePartielleTests.ligneDeTableau(b))
        #expect(b.styles[4].callout == .note && b.styles[4].calloutLast)
    }

    // MARK: Entrée

    @Test func entreeSurLeTitreOuvreLeCorps() {
        #expect(geste("> [!NOTE]") { EditRules.newline(at: 9, in: $0) }! == ("> [!NOTE]\n> ", 12))
        #expect(geste("> [!NOTE] Titre") { EditRules.newline(at: 15, in: $0) }! == ("> [!NOTE] Titre\n> ", 18))
    }

    @Test func entreeDansLeCorpsContinueLEncadre() {
        let s = "> [!TIP]\n> abc"
        #expect(geste(s) { EditRules.newline(at: 14, in: $0) }! == ("> [!TIP]\n> abc\n> ", 17))
        // Au milieu : la fin de la ligne passe sur la nouvelle ligne de l'encadré.
        #expect(geste(s) { EditRules.newline(at: 12, in: $0) }! == ("> [!TIP]\n> a\n> bc", 15))
        // Au début d'une ligne non vide : une ligne vide de l'encadré au-dessus, le curseur reste sur le texte.
        #expect(geste(s) { EditRules.newline(at: 11, in: $0) }! == ("> [!TIP]\n> \n> abc", 14))
        // Un gras coupé se referme et se rouvre.
        #expect(geste("> [!TIP]\n> **ab**") { EditRules.newline(at: 14, in: $0) }! == ("> [!TIP]\n> **a**\n> **b**", 21))
    }

    @Test func entreeSurLaDerniereLigneVideSortDeLEncadre() {
        let s = "> [!NOTE]\n> a\n> "
        let (texte, curseur) = geste(s) { EditRules.newline(at: 16, in: $0) }!
        #expect(texte == "> [!NOTE]\n> a\n\n")
        #expect(curseur == 15)
        let a = analyse(texte)
        #expect(a.styles[3].callout == nil && a.styles[3].kind == .empty)
        // Une ligne vide au milieu de l'encadré ne le coupe pas.
        #expect(geste("> [!NOTE]\n> \n> b") { EditRules.newline(at: 12, in: $0) }! == ("> [!NOTE]\n> \n> \n> b", 15))
    }

    @Test func entreeDansUneCitationNormaleInchangee() {
        #expect(geste("> abc") { EditRules.newline(at: 5, in: $0) }! == ("> abc\n\n", 7))
    }

    @Test func entreeFinsDeLigneWindows() {
        #expect(geste("> [!NOTE]\r\n> a") { EditRules.newline(at: 14, in: $0) }! == ("> [!NOTE]\r\n> a\r\n> ", 18))
    }

    // MARK: Menu « / »

    @Test func menuSlashProposeCallout() {
        for q in ["callout", "call", "encadre", "encadré", "alert", "admonition"] {
            #expect(SlashMenu.filter(q).first?.action == .callout, "/\(q)")
        }
        let tous = SlashMenu.filter("")
        let i = tous.firstIndex { $0.action == .callout }
        #expect(i != nil && tous[i!].group == "Basic blocks", "proposé quand rien n'est tapé")
    }

    @Test func insererUnEncadreSurUneLigneVide() {
        #expect(geste("") { EditRules.insertCallout(at: 0, in: $0) }! == ("> [!NOTE]\n> ", 12))
        #expect(geste("abc\n\n") { EditRules.insertCallout(at: 5, in: $0) }! == ("abc\n\n> [!NOTE]\n> ", 17))
        // Avant un autre bloc : une ligne vide le sépare de l'encadré (sinon il continuerait la citation).
        let (t, c) = geste("abc\n\n\n\nsuite") { EditRules.insertCallout(at: 5, in: $0) }!
        #expect(t == "abc\n\n> [!NOTE]\n> \n\nsuite" && c == 17)
        #expect(analyse(t).styles[5].callout == nil)
        let (t2, c2) = geste("abc\n\n\nsuite") { EditRules.insertCallout(at: 5, in: $0) }!
        #expect(t2 == "abc\n\n> [!NOTE]\n> \n\nsuite" && c2 == 17)
        #expect(analyse(t2).styles[5].callout == nil)
    }

    @Test func insererUnEncadreApresUnBloc() {
        #expect(geste("abc") { EditRules.insertCallout(at: 3, in: $0) }! == ("abc\n\n> [!NOTE]\n> ", 17))
        #expect(geste("abc\n\ndef") { EditRules.insertCallout(at: 1, in: $0) }! == ("abc\n\n> [!NOTE]\n> \n\ndef", 17))
    }
}
