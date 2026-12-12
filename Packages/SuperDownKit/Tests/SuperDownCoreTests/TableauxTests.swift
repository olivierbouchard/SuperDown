import Foundation
import Testing
@testable import SuperDownCore

/// Le texte d'un passage.
func texte(_ s: String, _ r: NSRange) -> String { (s as NSString).substring(with: r) }

/// Les tableaux (décisions 0.3.0, points 5, 6 et 7) : cellules sur une ligne dans le texte de la page, barres
/// cachées, curseur de cellule en cellule, et seule la cellule touchée change dans le fichier.
@Suite struct TableauxAnalyseTests {
    @Test func cellulesEnTeteEtAlignements() {
        let s = "| a | b |\n| --- | :---: |\n| 1 | 2 |"
        let a = analyse(s)
        #expect(a.tables.count == 1)
        let t = a.tables[0]
        #expect((t.startLine, t.endLine) == (0, 2))
        #expect(t.alignments == [.none, .center])
        #expect(t.rows.map(\.line) == [0, 2])
        #expect(t.rows.map { $0.cells.map { texte(s, $0.content) } } == [["a", "b"], ["1", "2"]])
        #expect(a.styles[0].kind == .table && a.styles[0].tableHeader)
        #expect(a.styles[1].isHidden, "la ligne `| --- |` est cachée")
        #expect(a.styles[2].kind == .table && !a.styles[2].tableHeader)
        #expect(visible(s) == "a b\n1 2", "les barres sont cachées ; l'espace avant une cellule reste la place du curseur")
    }

    @Test func formesVenuesDAilleurs() {
        #expect(visible("a | b\n--|--\n1 | 2") == "a b\n1 2", "sans barres de bord")
        #expect(visible("|a|b|\n|-|-|\n|1|2|") == "ab\n12", "sans espaces")
        let s = "| a \\| b | c |\n|---|---|"
        #expect(analyse(s).tables[0].rows[0].cells.map { texte(s, $0.content) } == ["a \\| b", "c"])
        #expect(visible(s) == "a | b c", "`\\|` reste dans sa cellule, sa barre oblique est cachée")
        #expect(visible("| `x\\|y` | c |\n|---|---|") == "x|y c", "dans du code aussi (GFM)")
        #expect(visible("| **a** | b |\n|---|---|") == "a b")
        #expect(visible("> | a | b |\n> |---|---|\n> | 1 | 2 |") == "a b\n1 2", "dans une citation")
        #expect(visible("```\n| a |\n|---|\n```") == "| a |\n|---|", "dans du code, ce n'est pas un tableau")
    }

    @Test func celluleVideGardeUnePlaceDuCurseur() {
        let s = "|  | b |\n|---|---|"
        let a = analyse(s)
        let cell = a.tables[0].rows[0].cells[0]
        #expect((cell.content.location, cell.content.length) == (2, 0))
        #expect(visible(s) == " b")
        #expect(a.hidden.normalize(0) == 2)
    }

    @Test func leCurseurPasseDUneCelluleALAutre() {
        let a = analyse("| ab | cd |\n|---|---|")
        #expect(a.hidden.position(after: 4) == 7, "fin de « ab » → début de « cd »")
        #expect(a.hidden.position(before: 7) == 4)
        #expect(a.tables[0].rows[0].cells[1].slot == 6)
    }

    @Test func retourALaLigneVenuDAilleurs() {
        let s = "| a<br>b | c |\n|---|---|"
        let a = analyse(s)
        #expect(visible(s) == "a>b c", "`<br` caché, `>` dessiné en ↵")
        #expect(a.elements.contains { $0.whole == NSRange(location: 3, length: 4) && $0.content == NSRange(location: 6, length: 1) })
        #expect(a.spans.contains { $0.style == .lineBreak && $0.range == NSRange(location: 6, length: 1) })
    }

    @Test func unTableauEstUnSeulBloc() {
        let s = "Avant\n\n| a |\n|---|\n| b |\n\nAprès"
        let a = analyse(s)
        #expect(a.blockLines(containing: 2) == 2...4)
        #expect(a.blockLines(containing: 4) == 2...4)
        #expect(geste(s) { EditRules.moveBlock(selection: NSRange(location: 0, length: 0), up: false, in: $0) }!.0
            == "| a |\n|---|\n| b |\n\nAvant\n\nAprès")
    }
}

@Suite struct TableauxEditionTests {
    let s = "| a | b |\n|---|---|\n| c | d |"

    @Test func retourArriereEtSupprAuBordDUneCelluleNeFontRien() {
        #expect(geste("| ab | cd |\n|---|---|") { EditRules.backspace(at: 7, in: $0) }! == ("| ab | cd |\n|---|---|", 7))
        #expect(geste(s) { EditRules.backspace(at: 22, in: $0) }! == (s, 22))
        #expect(geste("Avant\n\n" + s) { EditRules.backspace(at: 9, in: $0) }! == ("Avant\n\n" + s, 9), "pas de fusion avec le bloc d'avant")
        #expect(geste("| ab | cd |\n|---|---|") { EditRules.deleteForward(at: 4, in: $0) }! == ("| ab | cd |\n|---|---|", 4))
        #expect(geste("| ab | cd |\n|---|---|") { EditRules.backspace(at: 4, in: $0) }! == ("| a | cd |\n|---|---|", 3))
    }

    @Test func effacerUneSelectionVideLesCellulesSansLesBarres() {
        let t = "| ab | cd |\n|---|---|"
        let a = analyse(t)
        #expect(EditRules.adjustDeletion(NSRange(location: 3, length: 5), in: a) == [NSRange(location: 3, length: 1), NSRange(location: 7, length: 1)])
        #expect(EditRules.adjustDeletion(NSRange(location: 0, length: 21), in: a) == [NSRange(location: 0, length: 21)], "tout le tableau part d'un coup")
    }

    @Test func entreeDescendEtSortDuTableau() {
        #expect(geste(s) { EditRules.newline(at: 3, in: $0) }! == (s, 23))
        #expect(geste(s) { EditRules.newline(at: 23, in: $0) }! == (s + "\n\n", 31))
        #expect(geste(s) { EditRules.newline(at: 3, in: $0, soft: true) }! == (s, 3), "⇧Entrée ne fait rien")
    }

    @Test func tabulationDeCelluleEnCellule() {
        #expect(geste(s) { EditRules.tableTab(at: 3, backward: false, in: $0) }! == (s, 7))
        #expect(geste(s) { EditRules.tableTab(at: 7, backward: true, in: $0) }! == (s, 3))
        #expect(geste(s) { EditRules.tableTab(at: 7, backward: false, in: $0) }! == (s, 23))
        #expect(geste(s) { EditRules.tableTab(at: 23, backward: true, in: $0) }! == (s, 7))
        #expect(geste(s) { EditRules.tableTab(at: 2, backward: true, in: $0) }! == (s, 2))
        #expect(geste(s) { EditRules.tableTab(at: 27, backward: false, in: $0) }! == (s + "\n|   |   |", 32), "Tab dans la dernière cellule ajoute une ligne")
        #expect(geste("Hors tableau") { EditRules.tableTab(at: 2, backward: false, in: $0) } == nil)
    }

    @Test func frappeDansUneCellule() {
        #expect(taper("| a | b |\n|---|---|", "|", caret: 3).text == "| a\\| | b |\n|---|---|", "une barre tapée est protégée")
        #expect(taper("|a|b|\n|-|-|", "x", caret: 2).text == "| ax |b|\n|-|-|", "une espace de chaque côté de la cellule modifiée")
        #expect(taper("|     |     |\n| --- | --- |", "x", caret: 0).text == "| x    |     |\n| --- | --- |")
        #expect(taper("| \\*a | b |\n|---|---|", "*", caret: 9).text == "| \\*a | b* |\n|---|---|", "pas de mise en forme à cheval sur deux cellules")
        #expect(taper("|  |\n|---|", "**x**", caret: 2).text == "| **x** |\n|---|")
        #expect(taper("| a |\n|---|", "- ", caret: 2).text == "| - a |\n|---|", "pas de raccourci de bloc dans une cellule")
    }

    @Test func tableauCreeParLeMenu() {
        let vide = "|     |     |     |\n| --- | --- | --- |\n|     |     |     |"
        #expect(geste("") { EditRules.insertTable(at: 0, in: $0) }! == (vide, 2))
        #expect(geste("Avant") { EditRules.insertTable(at: 5, in: $0) }! == ("Avant\n\n" + vide, 9))
        #expect(geste("Avant\n\nAprès") { EditRules.insertTable(at: 2, in: $0) }! == ("Avant\n\n" + vide + "\n\nAprès", 9))
        let a = analyse(vide)
        #expect(a.tables.count == 1 && a.tables[0].rows.count == 2 && a.tables[0].columnCount == 3)
    }

    @Test func lignesEtColonnes() {
        let t = "| a | b |\n| --- | --- |\n| c | d |"
        func op(_ f: (Analysis, TableBlock) -> Edit?) -> String? {
            let a = analyse(t)
            return f(a, a.tables[0])?.applied(to: t)
        }
        #expect(op { EditRules.insertRow(at: 2, of: $1, caret: 2, in: $0) } == t + "\n|     |     |")
        #expect(op { EditRules.insertRow(at: 1, of: $1, caret: 2, in: $0) } == "| a | b |\n| --- | --- |\n|     |     |\n| c | d |")
        #expect(op { EditRules.insertRow(at: 0, of: $1, caret: 2, in: $0) } == "|     |     |\n| --- | --- |\n| a | b |\n| c | d |")
        #expect(op { EditRules.deleteRow(1, of: $1, caret: 26, in: $0) } == "| a | b |\n| --- | --- |")
        #expect(op { EditRules.deleteRow(0, of: $1, caret: 2, in: $0) } == "| c | d |\n| --- | --- |")
        #expect(op { EditRules.insertColumn(at: 1, of: $1, caret: 2, in: $0) } == "| a |     | b |\n| --- | --- | --- |\n| c |     | d |")
        #expect(op { EditRules.insertColumn(at: 2, of: $1, caret: 2, in: $0) } == "| a | b |     |\n| --- | --- | --- |\n| c | d |     |")
        #expect(op { EditRules.insertColumn(at: 0, of: $1, caret: 2, in: $0) } == "|     | a | b |\n| --- | --- | --- |\n|     | c | d |")
        #expect(op { EditRules.deleteColumn(0, of: $1, caret: 2, in: $0) } == "| b |\n| --- |\n| d |")
        #expect(op { EditRules.deleteColumn(1, of: $1, caret: 2, in: $0) } == "| a |\n| --- |\n| c |")
        #expect(op { EditRules.setAlignment(.right, column: 1, of: $1, caret: 2, in: $0) } == "| a | b |\n| --- | ---: |\n| c | d |")
        #expect(op { EditRules.setAlignment(.center, column: 0, of: $1, caret: 2, in: $0) } == "| a | b |\n| :---: | --- |\n| c | d |")
        let centre = "| a |\n| :-: |"
        let a = analyse(centre)
        #expect(EditRules.setAlignment(.left, column: 0, of: a.tables[0], caret: 2, in: a)?.applied(to: centre) == "| a |\n| - |")
        let sans = "a | b\n--|--\nc | d"
        let b = analyse(sans)
        #expect(EditRules.insertColumn(at: 2, of: b.tables[0], caret: 0, in: b)?.applied(to: sans) == "a | b |     |\n--|-- | --- |\nc | d |     |")
        #expect(EditRules.deleteColumn(1, of: b.tables[0], caret: 0, in: b)?.applied(to: sans) == "a |\n--|\nc |", "il reste une barre : toujours un tableau")
    }

    @Test func leCurseurSuitLaCellule() {
        let t = "| a | b |\n| --- | --- |\n| c | d |"
        let a = analyse(t)
        #expect(EditRules.insertColumn(at: 0, of: a.tables[0], caret: 3, in: a)?.caret == 9, "le curseur reste après « a »")
        #expect(EditRules.insertRow(at: 1, of: a.tables[0], caret: 3, in: a)?.caret == 26, "dans la nouvelle ligne")
        #expect(EditRules.deleteRow(1, of: a.tables[0], caret: 26, in: a)?.caret == 3)
    }
}

@Suite struct TableauxMenuEtCollerTests {
    @Test func commandeTable() {
        for q in ["table", "tableau", "tab", "grille", "grid"] {
            #expect(SlashMenu.filter(q).first?.action == .table, "/\(q)")
        }
        #expect(SlashMenu.filter("").contains { $0.action == .table && $0.group == "Basic blocks" }, "visible sans rien taper")
        #expect(!SlashMenu.filter("turn").contains { $0.action == .table })
    }

    @Test func collerDansUneCellule() {
        let s = "| a | b |\n|---|---|"
        #expect(geste(s) { EditRules.pasteInTable("x\ny | z", selection: NSRange(location: 3, length: 0), in: $0) }!
            == ("| ax y \\| z | b |\n|---|---|", 11), "une ligne, la barre protégée")
        #expect(geste("|a|b|\n|-|-|") { EditRules.pasteInTable("x", selection: NSRange(location: 1, length: 1), in: $0) }!
            == ("| x |b|\n|-|-|", 3), "la sélection remplacée, une espace de chaque côté")
        #expect(geste("Hors tableau") { EditRules.pasteInTable("x", selection: NSRange(location: 0, length: 0), in: $0) } == nil)
    }

    @Test func grasSurDeuxCellules() {
        let s = "| ab | cd |\n|---|---|"
        let a = analyse(s)
        #expect(EditRules.toggleInline(.strong, selection: NSRange(location: 2, length: 6), in: a)?.applied(to: s)
            == "| **ab** | **c**d |\n|---|---|", "chaque cellule à part, jamais à cheval sur une barre")
    }
}

@Suite struct TableauxEspacesTests {
    @Test func espaceEnFinDeCellule() {
        #expect(taper("| a | b |\n|---|---|", " et c", caret: 3).text == "| a et c | b |\n|---|---|", "l'espace tapée n'est pas perdue")
        #expect(taper("| a | b |\n|---|---|", "  x", caret: 3).text == "| a  x | b |\n|---|---|")
    }
}

@Suite struct TableauxRemplacementTests {
    @Test func remplacerDansUnTableauResteSurUneLigne() {
        let s = "| ab | cd |\n|---|---|"
        #expect(geste(s) { EditRules.replace(NSRange(location: 3, length: 5), with: "x\ny|z", in: $0) }!.0
            == "| ax y\\|z | d |\n|---|---|", "fins de ligne → espaces, barre protégée")
    }
}

/// Des lignes de paragraphe juste avant un tableau (sans ligne vide) : comme dans GFM, l'en-tête est la ligne juste
/// au-dessus de la séparation, et les lignes d'avant restent un paragraphe (cmark ne donne pas sa position).
@Suite struct ParagrapheAvantTableauTests {
    @Test func uneLigne() {
        let a = analyse("Para **gras**\n| a | b |\n| - | - |\n| 1 | 2 |\n")
        #expect(a.styles[0].kind == .text)
        #expect(a.spans.contains { $0.style == .strong && $0.range == NSRange(location: 7, length: 4) })
        #expect(a.styles[1].kind == .table && a.styles[1].tableHeader)
        #expect(a.styles[2].isHidden)
        #expect(a.styles[3].kind == .table && !a.styles[3].tableHeader)
        #expect(a.tables.map(\.startLine) == [1])
        #expect(a.tables.first?.rows.map(\.line) == [1, 3])
    }

    @Test func deuxLignesEtCitation() {
        let a = analyse("Un\nDeux\n| a |\n| - |\n| 1 |\n\n> Cité\n> | q |\n> | - |\n> | 2 |\n")
        #expect(a.styles[0].kind == .text && a.styles[1].kind == .text)
        #expect(a.styles[2].tableHeader && a.styles[3].isHidden && a.styles[4].kind == .table)
        #expect(a.styles[6].kind == .text && a.styles[6].quote == 1 && a.styles[6].prefix == 2)
        #expect(a.styles[7].tableHeader && a.styles[7].quote == 1)
        #expect(a.tables.map(\.startLine) == [2, 7])
    }
}
