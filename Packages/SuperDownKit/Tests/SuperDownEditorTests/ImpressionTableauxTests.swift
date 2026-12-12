import AppKit
import PDFKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Un tableau plus large que la page (Q142) : à l'impression, il est réduit pour tenir dans la largeur de la colonne,
/// texte compris, au lieu d'être coupé au bord ; sa barre de défilement n'est pas imprimée. L'écran ne change pas.
/// Rendus PNG dans `build.noindex/banc/impression-tableaux/`.
@MainActor @Suite(.serialized) struct ImpressionTableauxTests {
    let outils = ImpressionTests()

    /// Un tableau de 9 colonnes, bien plus large qu'une page A4 ; la dernière colonne a des mots repérables.
    static let documentLarge: String = {
        var lignes = ["Avant le tableau, un paragraphe ordinaire qui garde sa taille.", ""]
        lignes.append("| " + (1...9).map { "Colonne numéro \($0)" }.joined(separator: " | ") + " |")
        lignes.append("|" + String(repeating: "---|", count: 9))
        for r in 1...6 {
            lignes.append("| " + (1...8).map { "Cellule \(r)-\($0) assez longue" }.joined(separator: " | ") + " | Zoulou\(r) fin |")
        }
        lignes += ["", "Après le tableau, la fin du document."]
        return lignes.joined(separator: "\n")
    }()

    static var dossierRendus: URL {
        ImpressionTests.dossierRendus.deletingLastPathComponent().appendingPathComponent("impression-tableaux")
    }

    func enregistrer(_ rep: NSBitmapImageRep, _ nom: String) throws {
        try FileManager.default.createDirectory(at: Self.dossierRendus, withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])?.write(to: Self.dossierRendus.appendingPathComponent(nom))
    }

    /// Les fragments de tableau de la page imprimée (la copie hors écran).
    func lignesDeTableau(_ e: EditorController) -> [BlockLayoutFragment] {
        var lignes: [BlockLayoutFragment] = []
        guard let lm = e.textView.textLayoutManager else { return [] }
        lm.enumerateTextLayoutFragments(from: lm.documentRange.location, options: [.ensuresLayout]) { f in
            if let b = f as? BlockLayoutFragment, b.decoration?.table != nil { lignes.append(b) }
            return true
        }
        return lignes
    }

    @Test func tableauTropLargeReduitDansLaPage() throws {
        for apparence in [NSAppearance.Name.aqua, .darkAqua] {
            let e = editeur(Self.documentLarge)
            e.textView.appearance = NSAppearance(named: apparence)
            e.finishStyling()
            let info = outils.miseEnPage()
            let doc = try outils.pdf(e, info: info)
            let texte = try #require(doc.string)
            // Tout le texte de la dernière colonne est imprimé (avant : coupé au bord de la page).
            for r in 1...6 { #expect(texte.contains("Zoulou\(r)"), "Zoulou\(r) manque") }
            #expect(texte.contains("Colonne numéro 9"))
            #expect(texte.contains("Après le tableau"))
            // Rien hors de la largeur imprimable : ni texte, ni trait de la grille.
            let droite = info.paperSize.width - info.rightMargin
            for i in 0..<doc.pageCount {
                let page = try #require(doc.page(at: i))
                for r in 1...6 {
                    for s in doc.findString("Zoulou\(r)", withOptions: []) where s.pages.contains(page) {
                        let b = s.bounds(for: page)
                        #expect(b.maxX <= droite + 1, "Zoulou\(r) dépasse : \(b.maxX) > \(droite)")
                        #expect(b.minX >= info.leftMargin - 1)
                    }
                }
                let rep = outils.image(page)
                try enregistrer(rep, "page\(i + 1)-\(apparence == .aqua ? "clair" : "mac-en-sombre").png")
                var horsPage = 0
                for y in 0..<rep.pixelsHigh {
                    for x in Int(droite.rounded(.up)) + 1..<rep.pixelsWide {
                        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                        if c.redComponent + c.greenComponent + c.blueComponent < 2.9 { horsPage += 1 }
                    }
                }
                #expect(horsPage == 0, "\(horsPage) pixels dessinés dans la marge de droite")
            }
        }
    }

    @Test func pasDeBarreDeDefilementEtEcranInchange() throws {
        let e = editeur(Self.documentLarge)
        e.finishStyling()
        // À l'écran, le tableau déborde : il défile, avec sa barre.
        let ecran = lignesDeTableau(e)
        #expect(ecran.count == 7)
        let avant = try #require(ecran.last?.tableViewport)
        #expect(avant.content > avant.visible)
        #expect(TableScroll.thumb(offset: avant.offset, content: avant.content, visible: avant.visible) != nil)
        let texte = e.text
        let vue = e.makePrintView(printInfo: outils.miseEnPage())
        // Imprimé : tout le tableau est montré, sans défilement, donc sans barre.
        let imprimees = lignesDeTableau(vue.copy)
        #expect(imprimees.count == 7)
        for f in imprimees {
            let v = try #require(f.tableViewport)
            #expect(v.offset == 0 && v.content <= v.visible)
            #expect(TableScroll.thumb(offset: v.offset, content: v.content, visible: v.visible) == nil)
        }
        // Le tableau est réduit, et seulement lui.
        let reduction = try #require(vue.shrinks.first)
        #expect(vue.shrinks.count == 1)
        #expect(reduction.scale < 0.7 && reduction.scale > 0.1)
        // L'écran n'a pas bougé.
        #expect(e.text == texte)
        let apres = try #require(lignesDeTableau(e).last?.tableViewport)
        #expect(apres.content == avant.content && apres.visible == avant.visible)
    }

    @Test func tableauQuiTientPasReduit() throws {
        let e = editeur("| A | B |\n|---|---|\n| un | deux |\n\nFin.")
        e.finishStyling()
        let vue = e.makePrintView(printInfo: outils.miseEnPage())
        #expect(vue.shrinks.isEmpty)
    }

    @Test func pagesCoupeesSousLeTableauReduit() throws {
        // Un long tableau large : réduit, il prend moins de hauteur, et les pages ne coupent aucune de ses lignes.
        var lignes = ["| " + (1...9).map { "Titre \($0) un peu long" }.joined(separator: " | ") + " |",
                      "|" + String(repeating: "---|", count: 9)]
        for r in 1...150 { lignes.append("| " + (1...9).map { "Case \(r)-\($0) assez longue" }.joined(separator: " | ") + " |") }
        let e = editeur(lignes.joined(separator: "\n") + "\n\nFin.")
        e.finishStyling()
        let vue = e.makePrintView(printInfo: outils.miseEnPage())
        let reduction = try #require(vue.shrinks.first)
        #expect(vue.lineBoxes.count >= 151)
        for haut in vue.pageTops.dropFirst() {
            #expect(!vue.lineBoxes.contains { $0.lowerBound + 0.5 < haut && $0.upperBound > haut + 0.5 })
        }
        // La hauteur imprimée est celle du tableau réduit (avant : pleine hauteur).
        let pleine = reduction.bottom - reduction.top
        #expect(vue.contentHeight < pleine)
        let doc = try outils.pdf(e)
        let texte = try #require(doc.string)
        #expect(texte.contains("Case 150-9"))
        #expect(texte.contains("Fin."))
    }
}
