import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Les notes de bas de page dans l'éditeur : l'appel en petit numéro en exposant (symboles cachés), la définition en
/// plus petit avec son numéro, ⌘-clic aller-retour, menu « / », texte gardé octet pour octet.
@MainActor @Suite struct NotesDeBasDePageEditeurTests {
    static let texte = "Une phrase avec une note[^1] et une autre[^nom].\n\nSuite du texte.\n\n[^1]: La première note.\n[^nom]: La seconde, nommée,\n  sur deux lignes."

    func editeurMisEnPage(_ s: String, caret: Int = 0) throws -> EditorController {
        let e = editeur(s, caret: caret)
        e.textView.setFrameSize(NSSize(width: 760, height: 900))
        e.finishStyling()
        let lm = try #require(e.textView.textLayoutManager)
        lm.ensureLayout(for: lm.documentRange)
        return e
    }

    /// Dans la zone de texte : l'abscisse du caractère `i` et la ligne de base de sa ligne.
    func place(_ e: EditorController, _ i: Int) throws -> (x: CGFloat, baseline: CGFloat, top: CGFloat) {
        let lm = try #require(e.textView.textLayoutManager)
        let cs = try #require(lm.textContentManager as? NSTextContentStorage)
        let l = e.analysis.lines.line(containing: i)
        let loc = try #require(cs.location(cs.documentRange.location, offsetBy: i))
        let frag = try #require(lm.textLayoutFragment(for: loc))
        let local = i - e.analysis.lines.starts[l]
        let line = try #require(frag.textLineFragments.first { NSLocationInRange(local, $0.characterRange) })
        let o = e.textView.textContainerOrigin
        let b = line.typographicBounds
        return (o.x + frag.layoutFragmentFrame.minX + b.minX + line.locationForCharacter(at: local).x,
                o.y + frag.layoutFragmentFrame.minY + b.minY + line.glyphOrigin.y,
                o.y + frag.layoutFragmentFrame.minY + b.minY)
    }

    func pos(_ s: String, _ cherche: String) -> Int { (s as NSString).range(of: cherche).location }

    // MARK: Attributs

    @Test func appelEnExposantSymbolesCaches() throws {
        let s = Self.texte
        let e = try editeurMisEnPage(s)
        let crochet = pos(s, "[^1]") + 3
        #expect(e.storage.attribute(.superDownFootnote, at: crochet, effectiveRange: nil) as? Int == 1)
        #expect(e.storage.attribute(.foregroundColor, at: crochet, effectiveRange: nil) as? NSColor == NSColor.clear,
                "le `]` est transparent : le numéro est dessiné à sa place")
        #expect(e.storage.attribute(.toolTip, at: crochet, effectiveRange: nil) as? String == "La première note.")
        let nomme = pos(s, "[^nom]") + 5
        #expect(e.storage.attribute(.superDownFootnote, at: nomme, effectiveRange: nil) as? Int == 2, "numéroté, pas « nom »")
        #expect(e.storage.attribute(.toolTip, at: nomme, effectiveRange: nil) as? String == "La seconde, nommée, sur deux lignes.")
        // `[^1` et `[^nom` sont cachés comme les autres symboles.
        for i in [pos(s, "[^1]"), pos(s, "[^nom]") + 2] {
            #expect((e.storage.attribute(.font, at: i, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 1)
        }
        // La place du numéro : l'appel prend sa largeur (à l'approche près entre le `]` et ses voisins).
        let base = try #require(e.storage.attribute(.font, at: crochet, effectiveRange: nil) as? NSFont)
        let largeur = try place(e, crochet + 1).x - place(e, pos(s, "[^1]")).x
        let chiffre = FootnoteStyle.advance(FootnoteStyle.referenceText(1, base: base))
        #expect(largeur >= chiffre + FootnoteStyle.referencePadding && largeur <= FootnoteStyle.referenceWidth(1, base: base) + 1,
                "\(largeur) pour un chiffre de \(chiffre)")
    }

    /// Le curseur avant et juste après un appel : de part et d'autre de la place du numéro. (Le piège du guide, curseur
    /// dessiné au milieu de l'écart quand le crénage est sur le `]`, ne se voit pas hors écran : la mutation survit.)
    @Test func curseurAvantEtApresLAppel() throws {
        let s = "Une note[^1] ici.\n\n[^1]: n"
        let e = try editeurMisEnPage(s, caret: pos(s, "]") + 1)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = e.scrollView
        defer { window.contentView = nil }
        e.scrollView.frame = NSRect(x: 0, y: 0, width: 760, height: 400)
        e.textView.layoutSubtreeIfNeeded()
        let apres = try place(e, pos(s, "]") + 1).x
        #expect(abs(e.caretRect().minX - apres) < 1, "\(e.caretRect().minX) au lieu de \(apres)")
        e.textView.setSelectedRange(NSRange(location: pos(s, "[^1]"), length: 0))
        #expect(abs(e.caretRect().minX - (try place(e, pos(s, "[^1]")).x)) < 1, "avant l'appel")
        e.textView.moveRight(nil)
        #expect(e.textView.selectedRange().location == pos(s, "]") + 1, "une flèche passe l'appel d'un coup")
    }

    @Test func definitionPlusPetiteEnGrisApresSonNumero() throws {
        let s = Self.texte
        let e = try editeurMisEnPage(s)
        let note = pos(s, "La première")
        let corps = pos(s, "Suite")
        let police = try #require(e.storage.attribute(.font, at: note, effectiveRange: nil) as? NSFont)
        #expect(police.pointSize == (e.theme.body.pointSize * FootnoteStyle.definitionScale).rounded())
        #expect(e.storage.attribute(.foregroundColor, at: note, effectiveRange: nil) as? NSColor == NSColor.secondaryLabelColor)
        let pn = try #require(e.storage.attribute(.paragraphStyle, at: note, effectiveRange: nil) as? NSParagraphStyle)
        let pc = try #require(e.storage.attribute(.paragraphStyle, at: corps, effectiveRange: nil) as? NSParagraphStyle)
        #expect(pn.firstLineHeadIndent == pc.firstLineHeadIndent + FootnoteStyle.numberColumn(police), "la colonne du numéro")
        // La suite de la seconde note s'aligne sur son texte.
        let suite = pos(s, "sur deux")
        let ps = try #require(e.storage.attribute(.paragraphStyle, at: suite, effectiveRange: nil) as? NSParagraphStyle)
        #expect(ps.firstLineHeadIndent == pn.firstLineHeadIndent)
        #expect(try abs(place(e, suite).x - place(e, note).x) < 0.5)
        // `[^1]: ` est caché.
        #expect((e.storage.attribute(.font, at: pos(s, "[^1]:"), effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 1)
    }

    @Test func appelOrphelinResteDuTexte() throws {
        let s = "Sans définition[^1]."
        let e = try editeurMisEnPage(s)
        #expect(e.storage.attribute(.superDownFootnote, at: pos(s, "]"), effectiveRange: nil) == nil)
        #expect(e.storage.attribute(.foregroundColor, at: pos(s, "["), effectiveRange: nil) as? NSColor == NSColor.labelColor)
    }

    // MARK: ⌘-clic

    @Test func commandeClicAllerRetour() throws {
        let s = Self.texte
        let e = try editeurMisEnPage(s)
        // Sur le numéro du second appel : la définition de « nom ».
        let crochet = pos(s, "[^nom]") + 5
        let a = try place(e, crochet)
        #expect(e.followFootnote(at: CGPoint(x: a.x + 3, y: a.baseline - 4)))
        #expect(e.textView.selectedRange() == NSRange(location: pos(s, "La seconde"), length: 0), "au début du texte de la note")
        // Sur le numéro de cette définition, dans la marge : retour juste après l'appel.
        let d = try place(e, pos(s, "La seconde"))
        #expect(e.followFootnote(at: CGPoint(x: d.x - 10, y: d.baseline - 3)))
        #expect(e.textView.selectedRange() == NSRange(location: crochet + 1, length: 0))
        // Ailleurs : rien.
        let t = try place(e, pos(s, "Suite") + 2)
        #expect(!e.followFootnote(at: CGPoint(x: t.x, y: t.baseline - 3)))
        let d1 = try place(e, pos(s, "La première") + 4)
        #expect(!e.followFootnote(at: CGPoint(x: d1.x, y: d1.baseline - 3)), "le texte de la note n'est pas le numéro")
    }

    @Test func retourAuPremierDesAppels() throws {
        let s = "a[^x] b[^x]\n\n[^x]: X"
        let e = try editeurMisEnPage(s)
        let d = try place(e, pos(s, "X"))
        #expect(e.followFootnote(at: CGPoint(x: d.x - 10, y: d.baseline - 3)))
        #expect(e.textView.selectedRange().location == 5)
    }

    // MARK: Menu « / »

    @Test func menuSlashInsereUneNote() throws {
        let e = editeur("Texte\n\nSuite /", caret: 14)
        e.openSlashMenu(at: 13)
        let item = try #require(SlashMenu.filter("foot").first)
        #expect(item.action == .footnote)
        e.chooseSlashItem(item)
        #expect(e.text == "Texte\n\nSuite [^1]\n\n[^1]: ")
        #expect(e.textView.selectedRange() == NSRange(location: (e.text as NSString).length, length: 0), "le curseur dans la définition")
        #expect(e.analysis.styles[4].footnote == 1 && e.analysis.styles[4].footnoteFirst)
        e.textView.insertText("Ma note", replacementRange: e.textView.selectedRange())
        #expect(e.text.hasSuffix("[^1]: Ma note"))
        #expect(SlashMenu.filter("").contains { $0.action == .footnote }, "dans le menu sans recherche")
        #expect(SlashMenu.filter("note de bas").first?.action == .footnote, "alias français")
    }

    // MARK: Le fichier

    @Test func ouvertPuisEnregistreSansModificationIdentique() {
        for s in [Self.texte + "\n", "x[^1]\r\n\r\n[^1]: a\r\n  b\r\n", "`[^1]` [^z]\n\n[^1]: https://example.com", "[^1]: seule"] {
            let e = editeur(s)
            e.finishStyling()
            #expect(Data(e.text.utf8) == Data(s.utf8), "\(s.debugDescription)")
        }
    }

    // MARK: Rendu

    /// Rendu hors écran, en clair et en sombre : le numéro de l'appel est peint de la couleur des liens dans le haut
    /// de la ligne (exposant), celui de la définition dans la marge. Avec `SUPERDOWN_RENDUS=1`, les images vont dans
    /// `build.noindex/banc/notes-de-bas-de-page/`.
    @Test func renduClairEtSombre() throws {
        let s = "# Notes de bas de page\n\nUne phrase avec une note[^1] et une autre, nommée[^source]. Le même appel revient[^1].\n\n"
            + "Un appel sans définition[^2] reste du texte, et `[^1]` dans le code aussi.\n\n"
            + "[^1]: La première note, avec du **gras** et un [lien](https://example.com).\n"
            + "[^source]: Une note nommée, numérotée 2 dans l'ordre des appels,\n  sur deux lignes.\n"
        let dossier = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../build.noindex/banc/notes-de-bas-de-page").standardizedFileURL
        for nom in [NSAppearance.Name.aqua, .darkAqua] {
            let e = editeur(s)
            let (image, rep) = try rendu(e, apparence: nom)
            let echelle = CGFloat(rep.pixelsWide) / rep.size.width
            func encre(_ x: CGFloat, _ y: CGFloat) -> (bleu: Bool, encre: Bool) {
                var p = [Int](repeating: 0, count: 4)
                rep.getPixel(&p, atX: Int(x * echelle), y: Int(y * echelle))
                let fond = nom == .aqua ? 0xF8 : 0x1E
                return (p[2] - p[0] > 60, abs(p[1] - fond) > 40)
            }
            // L'appel : de l'encre bleue au-dessus du milieu de la ligne, aucune en dessous.
            let crochet = pos(s, "[^source]") + 8
            let a = try place(e, crochet)
            let b = try place(e, crochet + 1)
            var haut = 0, bas = 0
            for y in stride(from: a.top, to: a.baseline + 3, by: 0.5) {
                for x in stride(from: a.x, to: b.x, by: 0.5) where encre(x, y).bleu {
                    if y < a.baseline - 6 { haut += 1 } else if y > a.baseline - 1 { bas += 1 }
                }
            }
            #expect(haut > 5 && bas == 0, "exposant en \(nom.rawValue) : \(haut) en haut, \(bas) en bas")
            // La définition : du texte dans la colonne du numéro.
            let d = try place(e, pos(s, "La première"))
            var marge = 0
            for y in stride(from: d.top, to: d.baseline, by: 0.5) {
                for x in stride(from: d.x - 16, to: d.x - 2, by: 0.5) where encre(x, y).encre { marge += 1 }
            }
            #expect(marge > 5, "numéro de la définition en \(nom.rawValue)")
            if ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS"] == "1" {
                try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
                try image.write(to: dossier.appendingPathComponent(nom == .aqua ? "notes-clair.png" : "notes-sombre.png"))
            }
        }
    }

    func rendu(_ e: EditorController, apparence: NSAppearance.Name) throws -> (Data, NSBitmapImageRep) {
        e.finishStyling()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: apparence)
        window.contentView = e.scrollView
        defer { window.contentView = nil }
        e.scrollView.frame = NSRect(x: 0, y: 0, width: 760, height: 560)
        let lm = try #require(e.textView.textLayoutManager)
        lm.ensureLayout(for: lm.documentRange)
        e.textView.layoutSubtreeIfNeeded()
        lm.textViewportLayoutController.layoutViewport()
        let r = e.textView.visibleRect
        let rep = try #require(e.textView.bitmapImageRepForCachingDisplay(in: r))
        e.textView.effectiveAppearance.performAsCurrentDrawingAppearance { e.textView.cacheDisplay(in: r, to: rep) }
        rep.size = r.size
        return (try #require(rep.representation(using: .png, properties: [:])), rep)
    }
}
