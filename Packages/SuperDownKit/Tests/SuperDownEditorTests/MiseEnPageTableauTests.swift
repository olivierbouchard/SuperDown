import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Après des frappes dans un tableau (colonnes qui s'élargissent ou rétrécissent), la mise en page de chaque ligne
/// (crénage avant chaque cellule, retraits, grille) est exactement celle d'une remise en page complète.
@MainActor @Suite struct MiseEnPageTableauTests {
    /// Les attributs de mise en page des lignes de tableau : crénages (position, valeur), retraits, grille.
    func miseEnPage(_ e: EditorController) -> [String] {
        let s = e.textView.textStorage!
        var out: [String] = []
        for t in e.analysis.tables {
            for row in t.rows {
                let start = e.analysis.lines.starts[row.line]
                let ps = s.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle
                let d = s.attribute(.superDownBlock, at: start, effectiveRange: nil) as? BlockDecoration
                var kerns: [String] = []
                for cell in row.cells.dropFirst() {
                    let c = (cell.slot ?? cell.content.location) - 1
                    kerns.append("\(s.attribute(.kern, at: c, effectiveRange: nil) as? CGFloat ?? .nan)")
                }
                let g = d?.table
                out.append("\(row.line) \(ps?.firstLineHeadIndent ?? -1) \(ps?.headIndent ?? -1) \(g?.columns ?? []) \(g?.header ?? false) \(g?.first ?? false) \(g?.last ?? false) \(g?.top ?? -1) \(g?.below ?? -1) \(ps?.paragraphSpacingBefore ?? -1) \(ps?.paragraphSpacing ?? -1) \(ps?.minimumLineHeight ?? -1) \(kerns)")
            }
        }
        return out
    }

    /// Une colonne qui s'élargit : la grille, commune au tableau, change sur place ; les lignes non touchées gardent
    /// leurs attributs (même décor), TextKit n'a pas à les remettre en forme une à une.
    @Test func grilleCommuneModifieeSurPlace() {
        var t = "| Produit | Note |\n| --- | --- |\n"
        for r in 1...20 { t += "| Article \(r) | n\(r) |\n" }
        let e = editeur(t)
        let s = e.textView.textStorage!
        func decor(_ l: Int) -> BlockDecoration? {
            s.attribute(.superDownBlock, at: e.analysis.lines.starts[l], effectiveRange: nil) as? BlockDecoration
        }
        let lignes = e.analysis.tables[0].rows.map(\.line)
        let avant = lignes.map { decor($0).map(ObjectIdentifier.init) }
        let largeur = decor(lignes[0])?.table?.columns.last ?? 0
        let p = (t as NSString).range(of: "| n10 |").location + 5
        e.textView.setSelectedRange(NSRange(location: p, length: 0))
        e.textView.insertText(" une note bien plus longue", replacementRange: e.textView.selectedRange())
        let touchee = e.analysis.lines.line(containing: p)
        for (i, l) in lignes.enumerated() where l != touchee {
            #expect(decor(l).map(ObjectIdentifier.init) == avant[i], "ligne \(l)")
            #expect((decor(l)?.table?.columns.last ?? 0) > largeur, "ligne \(l) : grille élargie")
        }
    }

    @Test func frappesQuiElargissentPuisRetrecissent() {
        var t = "| Produit | Prix | Note |\n| :-- | --: | :-: |\n"
        for r in 1...12 { t += "| Article \(r) | \(r),00 € | n\(r) |\n" }
        let e = editeur(t)
        let cible = (t as NSString).range(of: "| n5 |").location + 4
        let etapes: [(Int, String)] = [(cible, "une note beaucoup plus longue"), ((t as NSString).range(of: "Article 3").location + 9, " et bien plus"),
                                       ((t as NSString).range(of: "7,00").location, "1234567")]
        for (p, mots) in etapes {
            e.textView.setSelectedRange(NSRange(location: p, length: 0))
            for ch in mots { e.textView.insertText(String(ch), replacementRange: e.textView.selectedRange()) }
            for _ in 0..<5 { e.textView.deleteBackward(nil) }
            let apres = miseEnPage(e)
            e.restyleAll()
            #expect(apres == miseEnPage(e), "après « \(mots) »")
        }
    }
}
