import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

@MainActor
extension EditorController {
    /// Abscisse du curseur posé en `i` (après mise en page hors écran).
    func x(_ i: Int) -> CGFloat {
        textView.firstRect(forCharacterRange: NSRange(location: i, length: 0), actualRange: nil).minX
    }

    /// Met tout le document en page dans une fenêtre jamais affichée.
    func miseEnPage(largeur: CGFloat = 900) {
        _ = snapshotPNG(width: largeur)
    }

    func decoration(ligne l: Int) -> BlockDecoration? {
        storage.attribute(.superDownBlock, at: analysis.lines.starts[l], effectiveRange: nil) as? BlockDecoration
    }
}

/// Les tableaux dans l'éditeur (décisions 0.3.0, points 5, 6 et 7) : colonnes alignées par le crénage d'un
/// caractère caché, grille dessinée, rien de modifié à l'ouverture, TextKit 2 gardé.
@MainActor @Suite struct TableauxEditeurTests {
    let tableau = "| a | b |\n|---|---|\n| une longue cellule | c |"

    /// Les cellules d'un tableau ne passent jamais à la ligne dans le paragraphe (issue #9) : chaque ligne
    /// reste sur une seule ligne de mise en page (`textLineFragments.count == 1`), sans que le texte des colonnes
    /// suivantes ne vienne polluer les premières colonnes par un retour à la ligne.
    @Test func cellulesDeTableauNePassentPasALaLigne() throws {
        let md = """
## Aperçu rapide

| # | Modification | Fichier | Type | Résistant aux MàJ ? |
| --- | --- | --- | --- | --- |
| 1 | Remplissage auto du code → date de création + type | `templates/mon_theme_5.0/html/com_boutique/fichemarchand/edition.php` | Override de template | 🟢 Oui (site/boutique/module tiers) |
| 2 | Correctif icônes Font Awesome (carrés) | `templates/mon_theme_5.0/index.php` | Fichier du template | 🟡 Oui sauf MàJ du template lui-même |

Deux autres points ont été diagnostiqués mais réglés hors-code (voir section « Réglages / à
"""
        let e = editeur(md)
        e.theme.fullWidth = true
        e.miseEnPage(largeur: 1700)
        let lm = try #require(e.textView.textLayoutManager)
        let cs = try #require(lm.textContentManager as? NSTextContentStorage)

        for t in e.analysis.tables {
            for row in t.rows {
                let start = e.analysis.lines.starts[row.line]
                let loc = try #require(cs.location(cs.documentRange.location, offsetBy: start))
                let f = try #require(lm.textLayoutFragment(for: loc) as? BlockLayoutFragment)
                #expect(f.textLineFragments.count == 1, "ligne \(row.line) : une seule ligne de texte, pas de retour à la ligne")
            }
        }
        let s = md as NSString
        let xModif = e.x(s.range(of: "Remplissage auto").location)
        let xCode = e.x(s.range(of: "templates/").location)
        let xType = e.x(s.range(of: "Override").location)
        let xMaj = e.x(s.range(of: "🟢").location)

        #expect(xModif > 80, "colonne Modification après #")
        #expect(xCode > xModif + 300, "colonne Fichier après Modification")
        #expect(xType > xCode + 500, "colonne Type après le code en ligne")
        #expect(xMaj > xType + 100, "colonne Résistant aux MàJ après Type")

        // Même dans une fenêtre étroite (800 pt, sans Full Width comme sur la capture du bug),
        // aucune ligne de tableau ne passe à la ligne.
        let eEtroit = editeur(md)
        eEtroit.miseEnPage(largeur: 800)
        let lmEtroit = try #require(eEtroit.textView.textLayoutManager)
        let csEtroit = try #require(lmEtroit.textContentManager as? NSTextContentStorage)
        for t in eEtroit.analysis.tables {
            for row in t.rows {
                let start = eEtroit.analysis.lines.starts[row.line]
                let loc = try #require(csEtroit.location(csEtroit.documentRange.location, offsetBy: start))
                let f = try #require(lmEtroit.textLayoutFragment(for: loc) as? BlockLayoutFragment)
                #expect(f.textLineFragments.count == 1, "fenêtre étroite, ligne \(row.line) : une seule ligne de texte, pas de coupure")
            }
        }
    }

    @Test func lesColonnesSontAlignees() {
        let e = editeur(tableau)
        e.miseEnPage()
        let s = tableau as NSString
        let b = s.range(of: "b").location
        let c = s.range(of: "c |").location
        #expect(abs(e.x(b) - e.x(c)) < 0.5, "« b » et « c » commencent au même endroit")
        #expect(e.x(b) > e.x(s.range(of: "longue").location) + 60, "la colonne 2 commence après la cellule la plus longue")
        #expect(e.textView.textLayoutManager != nil, "TextKit 2 gardé (jamais NSTextTable)")
    }

    @Test func alignementADroiteEtAuCentre() {
        let t = "| a | b | c |\n|---|--:|:-:|\n| 1 | 22222 | 33333 |"
        let e = editeur(t)
        e.miseEnPage()
        let s = t as NSString
        let b = s.range(of: "b").location
        let deux = s.range(of: "22222").location
        #expect(abs(e.x(b + 1) - e.x(deux + 5)) < 0.5, "à droite : les fins de « b » et « 22222 » sont alignées")
        let c = s.range(of: "c").location
        let trois = s.range(of: "33333").location
        let milieuC = (e.x(c) + e.x(c + 1)) / 2
        let milieuTrois = (e.x(trois) + e.x(trois + 5)) / 2
        #expect(abs(milieuC - milieuTrois) < 0.5, "au centre : mêmes milieux")
    }

    @Test func leCurseurDeDebutDeCelluleEstSurLaCellule() {
        let e = editeur(tableau)
        e.miseEnPage()
        let s = tableau as NSString
        let b = s.range(of: "b").location
        let finA = s.range(of: "a").location + 1
        #expect(e.x(b) - e.x(finA) > 20, "le début de « b » et la fin de « a » sont deux places distinctes")
        e.textView.setSelectedRange(NSRange(location: finA, length: 0))
        e.textView.moveRight(nil)
        #expect(e.textView.selectedRange().location == b, "→ depuis la fin de « a » : début de « b »")
    }

    @Test func enTeteEnGrasEtGrille() throws {
        let e = editeur(tableau)
        e.miseEnPage()
        let police = try #require(e.storage.attribute(.font, at: 2, effectiveRange: nil) as? NSFont)
        #expect(police.fontDescriptor.symbolicTraits.contains(.bold))
        let corps = try #require(e.storage.attribute(.font, at: (tableau as NSString).range(of: "une").location, effectiveRange: nil) as? NSFont)
        #expect(!corps.fontDescriptor.symbolicTraits.contains(.bold))
        let entete = try #require(e.decoration(ligne: 0)?.table)
        let ligne = try #require(e.decoration(ligne: 2)?.table)
        #expect(entete.header && !ligne.header)
        #expect(entete.columns.count == 3 && entete.columns == ligne.columns, "trois bords de colonnes, les mêmes sur chaque ligne")
        #expect(entete.first && ligne.last)
    }

    @Test func uneFrappeElargitLaColonnePourToutesLesLignes() {
        let t = "| a | b |\n|---|---|\n| c | d |"
        let e = editeur(t, caret: 3)
        e.miseEnPage()
        let b = (t as NSString).range(of: "b").location
        let avant = e.x(b)
        e.textView.insertText(" et une suite bien plus longue", replacementRange: NSRange(location: 3, length: 0))
        e.miseEnPage()
        let b2 = (e.text as NSString).range(of: "b |").location
        let d2 = (e.text as NSString).range(of: "d |").location
        #expect(e.x(b2) > avant + 100, "la colonne s'élargit")
        #expect(abs(e.x(b2) - e.x(d2)) < 0.5, "la ligne du dessous, non modifiée, suit")
    }

    @Test func ouvrirNeModifieRien() {
        let corpus = [
            "| a | b |\n| --- | :---: |\n| 1 | 2 |",
            "a | b\n--|--\n1 | 2",
            "|a|b|\n|-|-|\n|1|2|",
            "| a \\| b | `c\\|d` | <br> |\n|---|---|---|\n|  | x<br/>y |",
            "> | a |\n> |---|\n> | b |",
            "- liste\n\n  | a | b |\n  |---|---|\n  | 1 | 2 |",
            "| a | b |\r\n|---|---|\r\n| 1 | 2 |\r\n",
            "| a | b | c |\n|---|---|---|\n| court |\n| trop | de | cellules | ici |",
        ]
        for texte in corpus {
            let e = editeur(texte)
            e.miseEnPage()
            #expect(e.text == texte)
            #expect(e.textView.undoManager?.canUndo != true)
        }
    }

    @Test func imageDUnDocumentAvecTableaux() throws {
        guard let dossier = ProcessInfo.processInfo.environment["SUPERDOWN_RENDU"] else { return }
        let texte = "Avant le tableau.\n\n| Nom | Quantité | Prix |\n| --- | :---: | ---: |\n| Pommes | 3 | 1,20 € |\n| Une poire **mûre** | 12 | 0,80 € |\n|  | `a\\|b` | x<br>y |\n\nAprès le tableau."
        let e = editeur(texte)
        let png = try #require(e.snapshotPNG())
        try png.write(to: URL(fileURLWithPath: dossier).appendingPathComponent("tableaux.png"))
    }
}

/// Créer un tableau, passer de cellule en cellule, ajouter des lignes et des colonnes (décision 0.3.0, point 6).
@MainActor @Suite struct TableauxGestesTests {
    let s = "| a | b |\n|---|---|\n| c | d |"

    @Test func clavierDansUnTableau() {
        let e = editeur(s, caret: 3)
        e.textView.insertTab(nil)
        #expect(e.textView.selectedRange().location == 7, "Tab : cellule suivante")
        e.textView.insertBacktab(nil)
        #expect(e.textView.selectedRange().location == 3, "⇧Tab : cellule précédente")
        e.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(e.text == s && e.textView.selectedRange().location == 23, "Entrée : cellule du dessous")
        e.textView.insertLineBreak(nil)
        #expect(e.text == s, "⇧Entrée ne fait rien")
        e.textView.setSelectedRange(NSRange(location: 27, length: 0))
        e.textView.insertTab(nil)
        #expect(e.text == s + "\n|   |   |", "Tab dans la dernière cellule ajoute une ligne")
        e.taper("x")
        #expect(e.text == s + "\n| x  |   |")
    }

    @Test func menuSlashCreeUnTableau() {
        let e = editeur("")
        e.taper("/table")
        #expect(e.slash?.selectedItem?.id == "table")
        e.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(e.text == "|     |     |     |\n| --- | --- | --- |\n|     |     |     |", "écrit aligné, une fois")
        e.taper("Nom")
        #expect(e.text == "| Nom    |     |     |\n| --- | --- | --- |\n|     |     |     |", "seule la cellule touchée change")
    }

    @Test func pasDeMenuSlashNiDeTypeDeBlocDansUneCellule() {
        let e = editeur(s, caret: 3)
        e.taper("/")
        #expect(e.slash == nil)
        #expect(e.text == "| a/ | b |\n|---|---|\n| c | d |")
        e.setBlockType(.heading1)
        #expect(e.text == "| a/ | b |\n|---|---|\n| c | d |")
    }

    @Test func collerDansUneCellule() {
        let e = editeur(s, caret: 3)
        #expect(e.pasteInTable("x\ny | z"))
        #expect(e.text == "| ax y \\| z | b |\n|---|---|\n| c | d |")
        let f = editeur("Hors", caret: 2)
        #expect(!f.pasteInTable("x"), "hors d'un tableau : collage ordinaire")
    }

    @Test func menuDuClicDroit() throws {
        let e = editeur(s, caret: 3)
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        let menu = try #require(e.tableMenu(at: 3))
        #expect(menu.items.map(\.title) == ["Insert Row Above", "Insert Row Below", "Insert Column Left", "Insert Column Right", "",
                                            "Delete Row", "Delete Column", "", "Align Column"])
        #expect(menu.items.last?.submenu?.items.map(\.title) == ["Left", "Center", "Right"])
        menu.performActionForItem(at: 3)
        #expect(e.text == "| a |     | b |\n|---| --- |---|\n| c |     | d |")
        let menu2 = try #require(e.tableMenu(at: 6), "dans la nouvelle colonne")
        menu2.performActionForItem(at: 6)
        #expect(e.text == s, "Delete Column")
        let align = try #require(e.tableMenu(at: 7)?.items.last?.submenu)
        align.performActionForItem(at: 2)
        #expect(e.text == "| a | b |\n|---|---:|\n| c | d |", "seule la ligne `| --- |` change")
        #expect(e.tableMenu(at: 7)?.items.last?.submenu?.items[2].state == .on)
        #expect(editeur("Hors").tableMenu(at: 1) == nil)
        undo.undo()
        #expect(e.text == s, "une seule annulation")
    }

    @Test func boutonsPlusAuSurvol() throws {
        let e = editeur(s, caret: 3)
        e.miseEnPage()
        let cadre = try #require(e.tableFrame(0))
        e.updateTableHover(at: CGPoint(x: cadre.midX, y: cadre.midY))
        #expect(!e.tableAddRow.isHidden && !e.tableAddColumn.isHidden)
        #expect(e.tableAddRow.frame.minY >= cadre.maxY && e.tableAddColumn.frame.minX >= cadre.maxX, "sous le tableau, à sa droite")
        e.tableAddRow.performClick(nil)
        #expect(e.text == s + "\n|   |   |")
        e.miseEnPage()
        e.updateTableHover(at: CGPoint(x: cadre.midX, y: cadre.midY))
        e.tableAddColumn.performClick(nil)
        #expect(e.text == "| a | b |     |\n|---|---| --- |\n| c | d |     |\n|   |   |     |")
        e.updateTableHover(at: CGPoint(x: cadre.midX, y: cadre.maxY + 400))
        #expect(e.tableAddRow.isHidden && e.tableAddColumn.isHidden, "loin du tableau : cachés")
    }
}

/// Ce qui s'écrit dans le fichier (décision 0.3.0, point 7) : seule la cellule touchée change, avec une espace de
/// chaque côté ; un tableau venu d'ailleurs n'est jamais réaligné.
@MainActor @Suite struct TableauxFichierTests {
    @Test func seuleLaCelluleToucheeChange() {
        let t = "| Nom    | Qté |\n| ------ | --- |\n| Pommes | 3   |\n| Poires | 12  |"
        let fin = (t as NSString).range(of: "Pommes").upperBound
        let e = editeur(t, caret: fin)
        e.taper("s et prunes")
        let avant = t.components(separatedBy: "\n")
        let apres = e.text.components(separatedBy: "\n")
        #expect(apres[2] == "| Pommess et prunes | 3   |")
        #expect(apres[0] == avant[0] && apres[1] == avant[1] && apres[3] == avant[3], "les autres lignes ne bougent pas")
    }

    @Test func celluleSansEspacesEnRecoitUneDeChaqueCote() {
        let e = editeur("|a|b|\n|-|-|\n|c|d|", caret: 2)
        e.taper("x")
        #expect(e.text == "| ax |b|\n|-|-|\n|c|d|")
    }

    @Test func viderUneCelluleGardeSesBarres() {
        let t = "| a | b |\n|---|---|"
        let e = editeur(t, caret: 3)
        e.textView.deleteBackward(nil)
        #expect(e.text == "|  | b |\n|---|---|")
        e.textView.deleteBackward(nil)
        #expect(e.text == "|  | b |\n|---|---|", "au bord de la cellule : rien")
    }
}

@MainActor @Suite struct TableauxInsertionTests {
    @Test func texteInsereDUnBlocResteDansLaCellule() {
        let e = editeur("| a | b |\n|---|---|", caret: 3)
        e.textView.insertText("x\ny|z", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(e.text == "| ax y\\|z | b |\n|---|---|")
    }
}

@MainActor @Suite struct TableauxAnnulationTests {
    @Test func annulerUneColonneAjoutee() throws {
        let s = "| a | b |\n|---|---|\n| c | d |"
        let e = editeur(s, caret: 3)
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        try #require(e.tableMenu(at: 3)).performActionForItem(at: 3)
        #expect(e.text == "| a |     | b |\n|---| --- |---|\n| c |     | d |")
        undo.undo()
        #expect(e.text == s, "⌘Z rend le tableau d'avant, en une fois")
        undo.redo()
        #expect(e.text == "| a |     | b |\n|---| --- |---|\n| c |     | d |")
    }
}

@MainActor @Suite struct AnnulationFideleTests {
    /// Pendant ⌘Z, NSTextView repasse par le délégué : le texte remis ne doit pas subir les règles d'édition (vu au
    /// banc : un tableau remis par ⌘Z avait ses barres protégées et ses lignes recollées).
    @Test func lAnnulationNePassePasParLesRegles() {
        let s = "| a |     | b |\n|---| --- |---|\n| c |     | d |"
        let e = editeur(s, caret: 3)
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        var accepte: Bool?
        undo.registerUndo(withTarget: e) { e in
            accepte = e.textView(e.textView, shouldChangeTextInRanges: [NSValue(range: NSRange(location: 3, length: 34))],
                                 replacementStrings: [" | b |\n|---|---|\n| c"])
        }
        undo.undo()
        #expect(accepte == true, "l'annulation passe telle quelle")
        #expect(e.textView(e.textView, shouldChangeTextInRanges: [NSValue(range: NSRange(location: 3, length: 34))],
                           replacementStrings: [" | b |\n|---|---|\n| c"]) == false, "une frappe ordinaire suit les règles")
    }
}

@MainActor @Suite struct TableauLargeTests {
    /// Un tableau plus large que la colonne défile (issue #9) : sa grille est coupée au bord de la colonne, sa surface
    /// de dessin garde la largeur du conteneur.
    @Test func laGrilleDUnTableauLargeSArreteALaColonne() throws {
        let cellule = String(repeating: "x", count: 30)
        let t = "| \(cellule) | \(cellule) | \(cellule) |\n|---|---|---|\n| a | b | c |"
        let e = editeur(t)
        e.miseEnPage(largeur: 600)
        let lm = try #require(e.textView.textLayoutManager)
        let f = try #require(lm.textLayoutFragment(for: lm.documentRange.location) as? BlockLayoutFragment)
        let d = try #require(f.decoration)
        let g = try #require(d.table)
        let largeur = e.textView.textContainer?.size.width ?? 0
        let droite = d.textStart + (g.columns.last ?? 0) - f.layoutFragmentFrame.minX
        #expect(droite > largeur, "le tableau déborde de la colonne de texte")
        #expect(f.renderingSurfaceBounds.maxX + f.layoutFragmentFrame.minX <= largeur + 0.5, "coupé au bord du conteneur")
    }

    /// Une colonne qui s'élargit ne change pas la taille de la surface de dessin des lignes d'un tableau large :
    /// Core Animation n'a pas à refaire la surface de chaque ligne visible à chaque touche (pic de la séance
    /// « tableaux » 53 → 44 Mo, mesuré quand elle était arrondie à 32 points ; elle garde maintenant la largeur du
    /// conteneur).
    @Test func laSurfaceDUnTableauLargeNeSuitPasChaquePoint() throws {
        let cellule = String(repeating: "x", count: 30)
        let t = "| \(cellule) | \(cellule) | \(cellule) |\n|---|---|---|\n| a | b | c |"
        let e = editeur(t)
        e.miseEnPage(largeur: 600)
        let lm = try #require(e.textView.textLayoutManager)
        func surface() throws -> CGRect {
            let f = try #require(lm.textLayoutFragment(for: lm.documentRange.location) as? BlockLayoutFragment)
            return f.renderingSurfaceBounds
        }
        let avant = try surface()
        e.textView.insertText("yyy", replacementRange: NSRange(location: 2 + 30, length: 0))
        e.miseEnPage(largeur: 600)
        #expect(e.textView.string.hasPrefix("| \(cellule)yyy |"))
        #expect(try surface().width == avant.width)
        #expect(try surface().minX == avant.minX)
    }
}

@MainActor @Suite struct TableauSeulDansLaPageTests {
    /// En tête et en fin de page, TextKit 2 ignore l'espace avant le premier paragraphe et après le dernier : la
    /// grille entoure quand même le texte, avec sa marge (vu au banc : « Nom » collé au trait du haut).
    @Test func laGrilleEntoureLeTexteEnTeteEtEnFinDePage() throws {
        let t = "| Nom |\n|---|\n| Pommes |"
        let e = editeur(t)
        e.miseEnPage()
        let cadre = try #require(e.tableFrame(0))
        let lm = try #require(e.textView.textLayoutManager)
        var lignes: [(NSTextLayoutFragment, NSTextLineFragment)] = []
        lm.enumerateTextLayoutFragments(from: lm.documentRange.location, options: [.ensuresLayout]) { f in
            if let l = f.textLineFragments.first, f.layoutFragmentFrame.height > 1 { lignes.append((f, l)) }
            return true
        }
        let police = e.theme.body
        func ligneDeBase(_ i: Int) -> CGFloat {
            let (f, l) = lignes[i]
            return e.textView.textContainerOrigin.y + f.layoutFragmentFrame.minY + l.typographicBounds.minY + l.glyphOrigin.y
        }
        #expect(lignes.count == 2)
        #expect(ligneDeBase(0) - police.ascender - cadre.minY >= 8, "marge au-dessus du texte de l'en-tête (10,5 pt mesurés ; 4,5 sans elle)")
        #expect(cadre.maxY - (ligneDeBase(1) - police.descender) >= 4, "marge sous le texte de la dernière ligne")

        // Un tableau terminé par \n en fin de fichier a le même cadre et place le bouton « + » au même endroit que sans \n
        // (TextKit 2 ajoute une ligne vide fantôme après le \n final).
        let eAvec = editeur(t + "\n")
        eAvec.miseEnPage()
        let cadreAvec = try #require(eAvec.tableFrame(0))
        #expect(abs(cadreAvec.maxY - cadre.maxY) < 0.5, "cadre avec \\n : \(cadreAvec.maxY) au lieu de \(cadre.maxY)")
        e.updateTableHover(at: CGPoint(x: cadre.midX, y: cadre.midY))
        eAvec.updateTableHover(at: CGPoint(x: cadreAvec.midX, y: cadreAvec.midY))
        #expect(abs(eAvec.tableAddRow.frame.minY - e.tableAddRow.frame.minY) < 0.5,
                "bouton + avec \\n : \(eAvec.tableAddRow.frame.minY) au lieu de \(e.tableAddRow.frame.minY)")
    }
}
