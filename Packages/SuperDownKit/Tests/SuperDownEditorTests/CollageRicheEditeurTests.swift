import AppKit
import Testing
@testable import SuperDownCore
@testable import SuperDownEditor

/// Collage de texte riche dans l'éditeur (Q152) : chaque test a son propre presse-papiers (jamais celui du
/// propriétaire), et rien ne s'affiche à l'écran.
@MainActor @Suite(.serialized) struct CollageRicheEditeurTests {
    func pressePapiers(html: String? = nil, texte: String? = nil, rtf: NSAttributedString? = nil) -> NSPasteboard {
        let pb = NSPasteboard(name: NSPasteboard.Name("superdown-test-\(UUID().uuidString)"))
        pb.clearContents()
        if let html { pb.setString(html, forType: .html) }
        if let texte { pb.setString(texte, forType: .string) }
        if let rtf {
            let data = try! rtf.data(from: NSRange(location: 0, length: rtf.length),
                                     documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
            pb.setData(data, forType: .rtf)
        }
        return pb
    }

    @Test func collageRicheDansLaLigne() {
        let e = editeur("avant après", caret: 6)
        let pb = pressePapiers(html: "<meta charset='utf-8'><b>gras</b> et <a href=\"https://example.com\">lien</a> ", texte: "gras et lien ")
        #expect(e.pasteRich(from: pb))
        #expect(e.text == "avant **gras** et [lien](https://example.com) après")
        #expect(e.textView.selectedRange() == NSRange(location: ("avant **gras** et [lien](https://example.com) " as NSString).length, length: 0))
    }

    @Test func uneSeuleEtapeDAnnulation() {
        let e = editeur("Début\n\n", caret: 7)
        let undo = UndoManager()
        // Sans boucle d'événements, un groupe par geste (frappe, puis collage), comme dans l'app.
        undo.groupsByEvent = false
        e.undoManagerProvider = { undo }
        undo.beginUndoGrouping()
        e.textView.insertText("x", replacementRange: e.textView.selectedRange())
        undo.endUndoGrouping()
        let avant = e.text
        let pb = pressePapiers(html: "<h2>Titre</h2><ul><li>a</li><li>b</li></ul><p>fin *x*</p>")
        undo.beginUndoGrouping()
        #expect(e.pasteRich(from: pb))
        undo.endUndoGrouping()
        // Au milieu de la ligne « x » : le titre s'y fond (sans `## `), le reste suit en blocs.
        #expect(e.text == "Début\n\nxTitre\n\n- a\n- b\n\nfin \\*x\\*")
        undo.undo()
        #expect(e.text == avant, "un seul ⌘Z enlève tout le collage, pas la frappe d'avant")
        undo.redo()
        #expect(e.text != avant)
    }

    @Test func seulLePassageColleChange() {
        let source = "# Titre\r\n\r\nUn *mot* et 2*3\r\n\r\n- liste\r\n\r\nFin  \r\n"
        let caret = (source as NSString).range(of: "Fin").location
        let e = editeur(source, caret: caret)
        #expect(e.pasteRich(from: pressePapiers(html: "<p><i>neuf</i></p><p>deux</p>")))
        let out = e.text
        let avant = String(source[..<source.range(of: "Fin")!.lowerBound])
        #expect(out.hasPrefix(avant))
        #expect(out.hasSuffix("Fin  \r\n"))
        #expect(out == avant + "*neuf*\r\n\r\ndeuxFin  \r\n")
    }

    @Test func casOuLeTexteResteBrut() {
        let pb = pressePapiers(html: "<b>gras</b>", texte: "gras")
        // Mode brut.
        let brut = editeur("texte", caret: 5)
        brut.isRaw = true
        #expect(!brut.pasteRich(from: pb))
        // Fichiers de code et texte simple.
        for kind in [DocumentKind.plainText, .code(.swift)] {
            let e = editeur("texte", caret: 5)
            e.documentKind = kind
            #expect(!e.pasteRich(from: pb), "\(kind)")
        }
        // Bloc de code, code en ligne, équation, tableau (l'en-tête YAML, où le curseur ne va pas, est vu dans le Core).
        for (source, caret) in [("```\nlet x\n```", 6), ("a `code` b", 5), ("a $x+y$ b", 4),
                                ("| a | b |\n| - | - |\n| c | d |", 2)] {
            let e = editeur(source, caret: caret)
            #expect(!e.pasteRich(from: pb), "\(source)")
            #expect(e.text == source)
        }
        // Page non modifiable.
        let lecture = editeur("texte", caret: 5)
        lecture.textView.isEditable = false
        #expect(!lecture.pasteRich(from: pb))
        // Que du texte, ou du HTML d'éditeur de code : texte brut.
        let e = editeur("x", caret: 1)
        #expect(!e.pasteRich(from: pressePapiers(texte: "**déjà du markdown**")))
        let vsCode = #"<div style="font-family: Menlo, monospace; white-space: pre;"><div><span style="color: #569cd6;">let</span> x</div></div>"#
        #expect(!e.pasteRich(from: pressePapiers(html: vsCode, texte: "let x")))
        #expect(e.text == "x")
    }

    @Test func copierCollerDansSuperDownResteLeMarkdown() {
        let source = "# Titre\n\nDu **gras**, `code` et [lien](https://example.com)\n\n- a\n- b"
        let e = editeur(source)
        e.textView.setSelectedRange(NSRange(location: 0, length: (source as NSString).length))
        let pb = NSPasteboard(name: NSPasteboard.Name("superdown-test-\(UUID().uuidString)"))
        pb.clearContents()
        #expect(e.textView.writeSelection(to: pb, types: e.textView.writablePasteboardTypes))
        #expect(pb.availableType(from: [.html, .rtf, .rtfd]) == nil, "seul le texte part dans le presse-papiers")
        #expect(pb.string(forType: .string) == source)
        let f = editeur("")
        #expect(!f.pasteRich(from: pb), "collé comme texte : le markdown copié, exactement")
    }

    @Test func rtfDeWordPagesTextEdit() throws {
        let m = NSMutableAttributedString()
        let base = NSFont(name: "Helvetica", size: 12)!
        let bold = NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask)
        let italic = NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)
        m.append(NSAttributedString(string: "Du ", attributes: [.font: base]))
        m.append(NSAttributedString(string: "gras", attributes: [.font: bold]))
        m.append(NSAttributedString(string: ", de l'", attributes: [.font: base]))
        m.append(NSAttributedString(string: "italique", attributes: [.font: italic]))
        m.append(NSAttributedString(string: ", du ", attributes: [.font: base]))
        m.append(NSAttributedString(string: "barré", attributes: [.font: base, .strikethroughStyle: 1]))
        m.append(NSAttributedString(string: ", un ", attributes: [.font: base]))
        m.append(NSAttributedString(string: "lien", attributes: [.font: base, .link: URL(string: "https://example.com/a")!, .underlineStyle: 1]))
        m.append(NSAttributedString(string: " et *ceci*.\n", attributes: [.font: base]))
        let puces = NSTextList(markerFormat: .disc, options: 0)
        let sous = NSTextList(markerFormat: .circle, options: 0)
        let nums = NSTextList(markerFormat: .decimal, options: 0)
        func item(_ t: String, _ lists: [NSTextList]) {
            let ps = NSMutableParagraphStyle()
            ps.textLists = lists
            m.append(NSAttributedString(string: "\t" + lists.last!.marker(forItemNumber: 1) + "\t" + t + "\n",
                                        attributes: [.font: base, .paragraphStyle: ps]))
        }
        item("un", [puces])
        item("sous", [puces, sous])
        item("deux", [puces])
        m.append(NSAttributedString(string: "Entre\n", attributes: [.font: base]))
        item("premier", [nums])
        item("second", [nums])
        let e = editeur("")
        #expect(e.pasteRich(from: pressePapiers(rtf: m)))
        #expect(e.text == """
        Du **gras**, de l'*italique*, du ~~barré~~, un [lien](https://example.com/a) et \\*ceci\\*.

        - un
          - sous
        - deux

        Entre

        1. premier
        2. second
        """)
    }

    /// Le fond coloré du RTF (Word, Pages, TextEdit) devient un surlignage ; un fond blanc ne compte pas.
    @Test func rtfFondColore() {
        let base = NSFont(name: "Helvetica", size: 12)!
        let m = NSMutableAttributedString(string: "Un ", attributes: [.font: base])
        m.append(NSAttributedString(string: "passage", attributes: [.font: base, .backgroundColor: NSColor.yellow]))
        m.append(NSAttributedString(string: " et ", attributes: [.font: base, .backgroundColor: NSColor.white]))
        m.append(NSAttributedString(string: "vert", attributes: [.font: base, .backgroundColor: NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)]))
        m.append(NSAttributedString(string: " noir", attributes: [.font: base, .backgroundColor: NSColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1)]))
        m.append(NSAttributedString(string: ".", attributes: [.font: base]))
        let e = editeur("")
        #expect(e.pasteRich(from: pressePapiers(rtf: m)))
        #expect(e.text == "Un ==passage== et ==vert== noir.")
    }

    @Test func rtfToutEnChasseFixeResteBrut() {
        let code = NSAttributedString(string: "let x = 1\nprint(x)\n",
                                      attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)])
        let e = editeur("", caret: 0)
        #expect(!e.pasteRich(from: pressePapiers(rtf: code)))
    }

    @Test func archiveWebDeSafari() throws {
        let html = "<p>Un <b>mot</b> de Safari</p>"
        let plist: [String: Any] = ["WebMainResource": ["WebResourceData": Data(html.utf8), "WebResourceTextEncodingName": "UTF-8",
                                                        "WebResourceMIMEType": "text/html", "WebResourceURL": "https://example.com/"]]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        let pb = pressePapiers(texte: "Un mot de Safari")
        pb.setData(data, forType: RichPasteReading.webArchive)
        let e = editeur("")
        #expect(e.pasteRich(from: pb))
        #expect(e.text == "Un **mot** de Safari")
    }

    /// Rendu hors écran, clair et sombre, d'une page après un collage riche (Google Docs) : titres, gras, lien,
    /// listes, case à cocher, citation, bloc de code et tableau. Avec `SUPERDOWN_RENDUS=1`, les images vont dans
    /// `build.noindex/banc/collage-riche/`.
    @Test func renduClairEtSombre() throws {
        let html = #"""
        <meta charset="utf-8"><b style="font-weight:normal;" id="docs-internal-guid-1"><h1 dir="ltr"><span style="font-weight:400;">Compte rendu</span></h1><p dir="ltr"><span style="font-weight:700;">Important</span><span style="font-weight:400;"> : voir </span><a href="https://example.com/x"><span style="text-decoration:underline;">ce lien</span></a><span style="font-style:italic;"> en italique</span>, et <span style="text-decoration:line-through;">ceci</span> barré.</p><h2>Points</h2><ul><li><p>Un</p></li><ul><li><p>Un point un</p></li></ul><li><p>Deux avec <code>du code</code></p></li></ul><ul><li role="checkbox" aria-checked="true"><p>Fait</p></li><li role="checkbox" aria-checked="false"><p>À faire</p></li></ul><blockquote>Une citation collée.</blockquote><pre><code class="language-swift">let x = 1
        print(x)</code></pre><table><tbody><tr><td><p>Nom</p></td><td><p>Valeur</p></td></tr><tr><td><p>a</p></td><td><p>2</p></td></tr></tbody></table></b>
        """#
        let dossier = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../build.noindex/banc/collage-riche").standardizedFileURL
        for nom in [NSAppearance.Name.aqua, .darkAqua] {
            let e = editeur("")
            #expect(e.pasteRich(from: pressePapiers(html: html)))
            #expect(e.text.hasPrefix("# Compte rendu\n\n**Important** : voir [ce lien](https://example.com/x) *en italique*"))
            #expect(e.text.contains("- [x] Fait\n- [ ] À faire"))
            #expect(e.text.contains("```swift\nlet x = 1\nprint(x)\n```"))
            #expect(e.text.hasSuffix("| Nom | Valeur |\n| --- | --- |\n| a | 2 |"))
            let (image, rep) = try rendu(e, apparence: nom)
            #expect(rep.pixelsWide > 0)
            if ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS"] == "1" {
                try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
                try image.write(to: dossier.appendingPathComponent(nom == .aqua ? "collage-clair.png" : "collage-sombre.png"))
                try e.text.write(to: dossier.appendingPathComponent("collage.md"), atomically: true, encoding: .utf8)
            }
        }
    }

    func rendu(_ e: EditorController, apparence: NSAppearance.Name) throws -> (Data, NSBitmapImageRep) {
        e.finishStyling()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 900), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: apparence)
        window.contentView = e.scrollView
        defer { window.contentView = nil }
        e.scrollView.frame = NSRect(x: 0, y: 0, width: 760, height: 900)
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
