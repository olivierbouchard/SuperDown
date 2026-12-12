import Foundation
import Testing
@testable import SuperDownCore

/// Vérification des invariants de l'analyse des tableaux markdown (GFM) sur un corpus varié.
@Suite struct TableauxInvariantsTests {
    let corpus: [String] = [
        // 1. Tableau standard avec barres de bord et espaces
        "| a | b |\n| --- | --- |\n| 1 | 2 |",

        // 2. Sans barres de bord
        "a | b\n---|---\n1 | 2",

        // 3. Barre de bord au début seulement
        "| a | b\n| --- | ---\n| 1 | 2",

        // 4. Barre de bord à la fin seulement
        "a | b |\n--- | --- |\n1 | 2 |",

        // 5. Sans espaces entre barres (|a|b|)
        "|a|b|\n|-|-|\n|1|2|",

        // 6. Sans espaces et sans barres de bord (a|b)
        "a|b\n-|-\n1|2",

        // 7. Alignements variés :--- :---: ---:
        "| Gauche | Centre | Droite |\n| :--- | :---: | ---: |\n| L | C | R |",

        // 8. Alignements compacts
        "| a | b | c |\n|:---|:---:|---:|\n| 1 | 2 | 3 |",

        // 9. Alignement centré colonne unique
        "| a |\n| :---: |\n| 1 |",

        // 10. Alignement droite colonne unique
        "| a |\n| ---: |\n| 1 |",

        // 11. Cellules vides sans espaces (||)
        "| a || c |\n| --- | --- | --- |\n| 1 || 3 |",

        // 12. Cellules vides avec espaces (|  |)
        "| a |   | c |\n| --- | --- | --- |\n| 1 |  | 3 |",

        // 13. Lignes entièrement vides (||)
        "| ||\n|---|---|\n| ||",

        // 14. Lignes entièrement vides avec espaces (|    |)
        "|    |    |\n| --- | --- |\n|    |    |",

        // 15. Cellules vides aux extrémités
        "| | b | |\n| --- | --- | --- |\n| | 2 | |",

        // 16. Ligne trop courte avec barres
        "| a | b | c |\n| --- | --- | --- |\n| 1 | 2 |",

        // 17. Ligne trop courte d'une seule cellule
        "| a | b | c |\n| --- | --- | --- |\n| 1 |",

        // 18. Ligne trop courte sans barres de bord
        "a | b | c\n---|---|---\n1 | 2",

        // 19. Ligne trop longue avec barres
        "| a | b |\n| --- | --- |\n| 1 | 2 | 3 | 4 |",

        // 20. En-tête avec plus de colonnes que le séparateur
        "| a | b | c | d |\n| --- | --- |\n| 1 | 2 |",

        // 21. Barre protégée \\| dans une cellule
        "| a \\| b | c |\n| --- | --- |\n| 1 | 2 |",

        // 22. Barre protégée \\| dans du code inline
        "| `a\\|b` | c |\n| --- | --- |\n| 1 | 2 |",

        // 23. Plusieurs barres protégées dans une cellule
        "| a\\|b\\|c | d |\n| --- | --- |\n| 1 | 2 |",

        // 24. Balise <br> dans une cellule
        "| a<br>b | c |\n| --- | --- |\n| 1 | 2 |",

        // 25. Balise <br/> dans une cellule
        "| a<br/>b | c |\n| --- | --- |\n| 1 | 2 |",

        // 26. Balise <br /> avec espaces dans une cellule
        "| a<br />b | c<br  />d |\n| --- | --- |\n| 1 | 2 |",

        // 27. Gras et italique dans les cellules
        "| **gras** | *italique* |\n| --- | --- |\n| ***gras et italique*** | texte |",

        // 28. Liens et texte barré dans les cellules
        "| [lien](https://example.com) | ~~barre~~ |\n| --- | --- |\n| texte | [autre](doc.md) |",

        // 29. Code en ligne dans les cellules
        "| `code simple` | `code avec *étoiles*` |\n| --- | --- |\n| normal | `1 + 1` |",

        // 30. Accents et émojis variés
        "| Éléphant café | 👍🏽 drapeau 🇫🇷 |\n| --- | --- |\n| naïve | 🚀 espace |",

        // 31. Accents en NFD (décomposés)
        "| e\u{0301}le\u{0301}phant | cafe\u{0301} |\n| --- | --- |\n| 1 | 2 |",

        // 32. Fins de ligne CRLF (\\r\\n) avec saut final
        "| a | b |\r\n| --- | --- |\r\n| 1 | 2 |\r\n",

        // 33. Fins de ligne CRLF (\\r\\n) sans saut final
        "| a | b |\r\n| --- | --- |\r\n| 1 | 2 |",

        // 34. Fins de ligne mixtes (\\r\\n et \\n)
        "| a | b |\r\n| --- | --- |\n| 1 | 2 |",

        // 35. Tabulations dans les cellules
        "|\ta\t|\tb\t|\n|---\t|---\t|\n|\t1\t|\t2\t|",

        // 36. Tabulations sans barres de bord
        "a\t|\tb\n---\t|---\n1\t|\t2",

        // 37. Tableau dans une citation (> )
        "> | a | b |\n> | --- | --- |\n> | 1 | 2 |",

        // 38. Tableau dans une citation imbriquée (> > )
        "> > | a | b |\n> > | --- | --- |\n> > | 1 | 2 |",

        // 39. Tableau dans une liste à puces (indenté de 2 espaces après '- item\\n\\n')
        "- item\n\n  | a | b |\n  | --- | --- |\n  | 1 | 2 |",

        // 40. Tableau dans une liste numérotée
        "1. premier\n\n   | a | b |\n   | --- | --- |\n   | 1 | 2 |",

        // 41. Tableau dans un bloc <details>
        "<details>\n<summary>Tableau</summary>\n\n| a | b |\n| --- | --- |\n| 1 | 2 |\n\n</details>",

        // 42. Tableau dans un bloc <details open>
        "<details open>\n<summary>Tableau ouvert</summary>\n\n| a | b |\n| --- | --- |\n| 1 | 2 |\n\n</details>",

        // 43. Deux tableaux à la suite avec ligne vide
        "| a | b |\n| --- | --- |\n| 1 | 2 |\n\n| c | d |\n| --- | --- |\n| 3 | 4 |",

        // 44. Deux tableaux consécutifs sans ligne vide
        "| a | b |\n| --- | --- |\n| 1 | 2 |\n| c | d |\n| --- | --- |\n| 3 | 4 |",

        // 45. Tableau en fin de texte sans fin de ligne
        "| a | b |\n| --- | --- |\n| 1 | 2 |",

        // 46. Tableau en fin de texte avec fin de ligne
        "| a | b |\n| --- | --- |\n| 1 | 2 |\n",

        // 47. Tableau suivi d'un paragraphe après une ligne vide
        "| a | b |\n| --- | --- |\n| 1 | 2 |\n\nParagraphe de fin.",

        // 48. Tableau précédé d'un paragraphe après une ligne vide
        "Titre avant\n\n| a | b |\n| --- | --- |\n| 1 | 2 |",

        // 49. Ligne | --- | seule (pas un tableau)
        "| --- |",

        // 50. Ligne | --- | --- | seule (pas un tableau)
        "| --- | --- |",

        // 51. En-tête sans ligne | --- | (pas un tableau)
        "| a | b |\n| 1 | 2 |",

        // 52. En-tête sans ligne | --- | sans barres (pas un tableau)
        "a | b\n1 | 2",

        // 53. Tableau dans un bloc de code ``` (pas un tableau)
        "```\n| a | b |\n| --- | --- |\n| 1 | 2 |\n```",

        // 54. Tableau dans un bloc de code ~~~ (pas un tableau)
        "~~~\n| a | b |\n| --- | --- |\n| 1 | 2 |\n~~~",

        // 55. Très longue cellule
        "| " + String(repeating: "cellule ", count: 30) + "| courte |\n| --- | --- |\n| 1 | 2 |",

        // 56. Tableau avec plusieurs lignes de corps
        "| h1 | h2 |\n| --- | --- |\n| r1 | v1 |\n| r2 | v2 |\n| r3 | v3 |\n| r4 | v4 |\n| r5 | v5 |",
    ]

    @Test func invariantsTableaux() {
        for texte in corpus {
            // 1. analyse(texte) ne plante pas.
            let a = analyse(texte)

            // 2. Pour chaque tableau t et chaque ligne r de t.rows :
            //    analysis.styles[r.line].kind == .table ;
            //    chaque cellule a range et content dans la ligne (lines.starts[r.line] <= range.location et range.upperBound <= lines.contentEnds[r.line])
            //    et content inclus dans range (sauf content vide, qui peut être à range.location ou range.location+1).
            for t in a.tables {
                for r in t.rows {
                    let isClosedToggle = a.toggles.contains { toggle in
                        !toggle.hasOpenAttribute && (toggle.summaryLine < r.line && r.line <= toggle.endLine)
                    }
                    if isClosedToggle {
                        #expect(a.styles[r.line].kind == .hidden, "Ligne \(r.line) dans un bloc repliable fermé doit être .hidden dans:\n\(texte)")
                    } else {
                        #expect(a.styles[r.line].kind == .table, "Ligne \(r.line) doit avoir kind == .table dans:\n\(texte)")
                    }
                    let lineStart = a.lines.starts[r.line]
                    let lineEnd = a.lines.contentEnds[r.line]
                    for (ci, cell) in r.cells.enumerated() {
                        #expect(lineStart <= cell.range.location && cell.range.upperBound <= lineEnd,
                                "Cellule \(ci) range [\(cell.range.location), \(cell.range.upperBound)] hors de la ligne [\(lineStart), \(lineEnd)] dans:\n\(texte)")
                        #expect(lineStart <= cell.content.location && cell.content.upperBound <= lineEnd,
                                "Cellule \(ci) content [\(cell.content.location), \(cell.content.upperBound)] hors de la ligne [\(lineStart), \(lineEnd)] dans:\n\(texte)")
                        if cell.content.length > 0 {
                            #expect(cell.content.location >= cell.range.location && cell.content.upperBound <= cell.range.upperBound,
                                    "Cellule \(ci) content non inclus dans range dans:\n\(texte)")
                        } else {
                            #expect((cell.content.location == cell.range.location || cell.content.location == cell.range.location + 1) && cell.content.upperBound <= cell.range.upperBound,
                                    "Cellule vide \(ci) content hors de range dans:\n\(texte)")
                        }
                    }
                }
            }

            // 3. Aucun caractère '|' NON précédé de '\' n'est visible dans une ligne .table
            //    (utilise analysis.hidden.isHidden(i) ; un '|' qui est un slot de cellule est permis : TableCell.slot).
            for l in 0..<a.lines.count where a.styles[l].kind == .table {
                let lineStart = a.lines.starts[l]
                let lineEnd = a.lines.contentEnds[l]
                let t = a.table(containing: l)
                let row = t?.rows.first(where: { $0.line == l })
                let slots = Set(row?.cells.compactMap(\.slot) ?? [])
                for i in lineStart..<lineEnd {
                    if a.string.character(at: i) == 0x7C { // '|'
                        let isEscaped = i > lineStart && a.string.character(at: i - 1) == 0x5C // '\'
                        if !isEscaped {
                            let isHidden = a.hidden.isHidden(i)
                            let isSlot = slots.contains(i)
                            #expect(isHidden || isSlot, "Caractère '|' à l'index \(i) non caché et non slot dans la ligne \(l) de style .table dans:\n\(texte)")
                        }
                    }
                }
            }

            // 4. La ligne | --- | (t.startLine + 1) est cachée : analysis.styles[t.startLine + 1].isHidden.
            for t in a.tables {
                let delimLine = t.startLine + 1
                #expect(delimLine < a.styles.count && a.styles[delimLine].isHidden,
                        "Ligne de séparation | --- | (\(delimLine)) doit être cachée dans:\n\(texte)")
            }

            // 5. Pour toute position p de 0 à la longueur du texte :
            //    analysis.hidden.normalize(p) est dans [0, longueur] ;
            //    position(after:) et position(before:) restent dans [0, longueur] et ne plantent pas.
            let textLength = a.string.length
            for p in 0...textLength {
                let norm = a.hidden.normalize(p)
                #expect(norm >= 0 && norm <= textLength, "normalize(\(p)) = \(norm) hors [0, \(textLength)] dans:\n\(texte)")
                let after = a.hidden.position(after: p)
                #expect(after >= 0 && after <= textLength, "position(after: \(p)) = \(after) hors [0, \(textLength)] dans:\n\(texte)")
                let before = a.hidden.position(before: p)
                #expect(before >= 0 && before <= textLength, "position(before: \(p)) = \(before) hors [0, \(textLength)] dans:\n\(texte)")
            }

            // 6. Pour toute position p d'une ligne .table :
            //    EditRules.backspace(at:in:), EditRules.deleteForward(at:in:), EditRules.newline(at:in:), EditRules.tableTab(at:backward:in:) (les deux sens) ne plantent pas,
            //    et si un Edit est rendu, edit.applied(to: texte) ne plante pas et son caret est dans [0, longueur du nouveau texte].
            for l in 0..<a.lines.count where a.styles[l].kind == .table {
                for p in a.lines.starts[l]...a.lines.contentEnds[l] {
                    if let edit = EditRules.backspace(at: p, in: a) {
                        let nouveau = edit.applied(to: texte)
                        let len = (nouveau as NSString).length
                        #expect(edit.caret >= 0 && edit.caret <= len,
                                "backspace(at: \(p)) caret \(edit.caret) hors limites [0, \(len)] dans:\n\(texte)")
                    }
                    if let edit = EditRules.deleteForward(at: p, in: a) {
                        let nouveau = edit.applied(to: texte)
                        let len = (nouveau as NSString).length
                        #expect(edit.caret >= 0 && edit.caret <= len,
                                "deleteForward(at: \(p)) caret \(edit.caret) hors limites [0, \(len)] dans:\n\(texte)")
                    }
                    let editNl = EditRules.newline(at: p, in: a)
                    let nouveauNl = editNl.applied(to: texte)
                    let lenNl = (nouveauNl as NSString).length
                    #expect(editNl.caret >= 0 && editNl.caret <= lenNl,
                            "newline(at: \(p)) caret \(editNl.caret) hors limites [0, \(lenNl)] dans:\n\(texte)")

                    if let edit = EditRules.tableTab(at: p, backward: false, in: a) {
                        let nouveau = edit.applied(to: texte)
                        let len = (nouveau as NSString).length
                        #expect(edit.caret >= 0 && edit.caret <= len,
                                "tableTab(at: \(p), forward) caret \(edit.caret) hors limites [0, \(len)] dans:\n\(texte)")
                    }
                    if let edit = EditRules.tableTab(at: p, backward: true, in: a) {
                        let nouveau = edit.applied(to: texte)
                        let len = (nouveau as NSString).length
                        #expect(edit.caret >= 0 && edit.caret <= len,
                                "tableTab(at: \(p), backward) caret \(edit.caret) hors limites [0, \(len)] dans:\n\(texte)")
                    }
                }
            }

            // 7. Pour chaque tableau :
            //    EditRules.insertRow(at: 0...rows.count), deleteRow(0..<rows.count), insertColumn(at: 0...columnCount), deleteColumn(0..<columnCount), setAlignment(.left/.center/.right, column: 0..<columnCount) (caret: début du texte de la 1re cellule) :
            //    rendus appliqués sans plantage ;
            //    et après insertColumn, analyse(nouveau texte).tables[même indice].columnCount == columnCount + 1 quand le tableau a des barres de bord sur toutes ses lignes.
            for (tableIndex, t) in a.tables.enumerated() {
                let caret = t.rows.first?.cells.first?.content.location ?? a.lines.starts[t.startLine]

                // insertRow(at: 0...rows.count)
                for rIndex in 0...t.rows.count {
                    if let edit = EditRules.insertRow(at: rIndex, of: t, caret: caret, in: a) {
                        let nouveau = edit.applied(to: texte)
                        let len = (nouveau as NSString).length
                        #expect(edit.caret >= 0 && edit.caret <= len,
                                "insertRow(at: \(rIndex)) caret \(edit.caret) hors limites [0, \(len)] dans:\n\(texte)")
                    }
                }

                // deleteRow(0..<rows.count)
                for rIndex in 0..<t.rows.count {
                    if let edit = EditRules.deleteRow(rIndex, of: t, caret: caret, in: a) {
                        let nouveau = edit.applied(to: texte)
                        let len = (nouveau as NSString).length
                        #expect(edit.caret >= 0 && edit.caret <= len,
                                "deleteRow(\(rIndex)) caret \(edit.caret) hors limites [0, \(len)] dans:\n\(texte)")
                    }
                }

                // insertColumn(at: 0...columnCount)
                let allBorders = t.delimiter.leadingPipe && t.delimiter.trailingPipe && t.rows.allSatisfy { $0.leadingPipe && $0.trailingPipe }
                for cIndex in 0...t.columnCount {
                    if let edit = EditRules.insertColumn(at: cIndex, of: t, caret: caret, in: a) {
                        let nouveau = edit.applied(to: texte)
                        let len = (nouveau as NSString).length
                        #expect(edit.caret >= 0 && edit.caret <= len,
                                "insertColumn(at: \(cIndex)) caret \(edit.caret) hors limites [0, \(len)] dans:\n\(texte)")
                        if allBorders {
                            let a2 = analyse(nouveau)
                            if a2.tables.indices.contains(tableIndex) {
                                #expect(a2.tables[tableIndex].columnCount == t.columnCount + 1,
                                        "insertColumn(at: \(cIndex)) columnCount attendu \(t.columnCount + 1) mais reçu \(a2.tables[tableIndex].columnCount) dans:\n\(texte)")
                            } else {
                                #expect(Bool(false), "Table disparue après insertColumn(at: \(cIndex)) dans:\n\(texte)")
                            }
                        }
                    }
                }

                // deleteColumn(0..<columnCount)
                for cIndex in 0..<t.columnCount {
                    if let edit = EditRules.deleteColumn(cIndex, of: t, caret: caret, in: a) {
                        let nouveau = edit.applied(to: texte)
                        let len = (nouveau as NSString).length
                        #expect(edit.caret >= 0 && edit.caret <= len,
                                "deleteColumn(\(cIndex)) caret \(edit.caret) hors limites [0, \(len)] dans:\n\(texte)")
                    }
                }

                // setAlignment(.left/.center/.right, column: 0..<columnCount)
                for cIndex in 0..<t.columnCount {
                    for align in [TableAlignment.left, .center, .right] {
                        if let edit = EditRules.setAlignment(align, column: cIndex, of: t, caret: caret, in: a) {
                            let nouveau = edit.applied(to: texte)
                            let len = (nouveau as NSString).length
                            #expect(edit.caret >= 0 && edit.caret <= len,
                                    "setAlignment(\(align), column: \(cIndex)) caret \(edit.caret) hors limites [0, \(len)] dans:\n\(texte)")
                        }
                    }
                }
            }
        }
    }
}
