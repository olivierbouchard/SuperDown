import Foundation
import Testing
@testable import SuperDownCore

/// Collage de texte riche (Q152, audit MD-7) : HTML du presse-papiers → markdown. Les échantillons imitent le HTML
/// réel de Safari, Chrome, Notion, Google Docs et Word (structure et attributs typiques, sans contenu personnel).
@Suite struct CollageRicheTests {
    /// Le markdown des blocs, avant protection du texte.
    func md(_ html: String) -> String? {
        RichPaste.blocks(fromHTML: html).map { RichPaste.render($0).text }
    }

    /// Le texte après collage de `html` dans `source` au curseur (ou sur la sélection).
    func colle(_ html: String, dans source: String = "", caret: Int? = nil, longueur: Int = 0) -> String {
        let a = analyse(source)
        let blocks = RichPaste.blocks(fromHTML: html) ?? []
        let sel = NSRange(location: caret ?? (source as NSString).length, length: longueur)
        return EditRules.pasteRich(blocks, replacing: sel, in: a).applied(to: source)
    }

    // MARK: Échantillons réels

    @Test func chrome() {
        let html = #"""
        <meta charset='utf-8'><h2 style="color: rgb(0, 0, 0); font-family: -apple-system, system-ui;">Getting started</h2><p style="margin: 0px 0px 16px;">Install the <strong>latest</strong> version with <code>brew install tool</code>. See <a href="https://example.com/docs" target="_blank">the docs</a> for <em>more</em>.</p><ul><li>First item</li><li>Second <b>bold</b> item<ul><li>Nested</li></ul></li></ul><ol start="3"><li>three</li><li>four</li></ol>
        """#
        #expect(md(html) == """
        ## Getting started

        Install the **latest** version with `brew install tool`. See [the docs](https://example.com/docs) for *more*.

        - First item
        - Second **bold** item
          - Nested

        3. three
        4. four
        """)
    }

    @Test func safari() {
        let html = #"""
        <span style="caret-color: rgb(0, 0, 0); font-family: Helvetica; font-size: 16px;">Le prix est de 5&nbsp;€ *net*</span><span class="Apple-converted-space">&nbsp;</span><a href="https://example.com/a_b" style="color: rgb(0, 102, 204);">lien</a><span style="font-family: Helvetica;">.</span>
        """#
        #expect(md(html) == "Le prix est de 5 € *net* [lien](https://example.com/a_b).")
        #expect(colle(html) == #"Le prix est de 5 € \*net\* [lien](https://example.com/a_b)."#)
    }

    @Test func archiveWebDeSafari() throws {
        let html = "<p>Un <b>mot</b></p>"
        let plist: [String: Any] = ["WebMainResource": ["WebResourceData": Data(html.utf8),
                                                        "WebResourceTextEncodingName": "UTF-8",
                                                        "WebResourceMIMEType": "text/html",
                                                        "WebResourceURL": "https://example.com/"]]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        #expect(RichPaste.html(fromWebArchive: data) == html)
        #expect(RichPaste.html(fromWebArchive: Data("pas une archive".utf8)) == nil)
    }

    @Test func notion() {
        let html = #"""
        <meta charset="utf-8"><h1>Projet</h1><p>Texte avec <strong>gras</strong>, <em>italique</em>, <s>barré</s> et <code>code</code>.</p><ul class="to-do-list"><li><div class="checkbox checkbox-off"></div> <span class="to-do-children-unchecked">À faire</span></li><li><div class="checkbox checkbox-on"></div> <span class="to-do-children-checked">Fait</span></li></ul><blockquote>Une citation</blockquote><pre><code class="language-Swift">let x = 1
        print(x)</code></pre><hr/>
        """#
        #expect(md(html) == """
        # Projet

        Texte avec **gras**, *italique*, ~~barré~~ et `code`.

        - [ ] À faire
        - [x] Fait

        > Une citation

        ```swift
        let x = 1
        print(x)
        ```

        ---
        """)
    }

    @Test func googleDocs() {
        let html = #"""
        <meta charset="utf-8"><b style="font-weight:normal;" id="docs-internal-guid-0a1b2c3d-7fff-1234-5678-9abcdef01234"><h1 dir="ltr" style="line-height:1.38;margin-top:20pt;margin-bottom:6pt;"><span style="font-size:20pt;font-family:Arial,sans-serif;color:#000000;background-color:transparent;font-weight:400;font-style:normal;">Compte rendu</span></h1><p dir="ltr" style="line-height:1.38;margin-top:0pt;margin-bottom:0pt;"><span style="font-size:11pt;font-family:Arial,sans-serif;font-weight:700;">Important</span><span style="font-size:11pt;font-family:Arial,sans-serif;font-weight:400;"> : voir </span><a href="https://docs.example.com/x" style="text-decoration:none;"><span style="font-size:11pt;color:#1155cc;font-weight:400;text-decoration:underline;-webkit-text-decoration-skip:none;">ce lien</span></a><span style="font-size:11pt;font-weight:400;font-style:italic;"> en italique</span></p><ul style="margin-top:0;margin-bottom:0;padding-inline-start:48px;"><li dir="ltr" style="list-style-type:disc;font-size:11pt;font-weight:400;" aria-level="1"><p dir="ltr" style="line-height:1.38;" role="presentation"><span style="font-size:11pt;font-weight:400;">Un</span></p></li><ul style="margin-top:0;"><li dir="ltr" style="list-style-type:circle;font-weight:400;" aria-level="2"><p dir="ltr" role="presentation"><span style="font-weight:400;">Un point un</span></p></li></ul><li dir="ltr" style="list-style-type:disc;" aria-level="1"><p dir="ltr" role="presentation"><span style="font-weight:400;text-decoration:line-through;">Deux</span></p></li></ul><br /><div dir="ltr" style="margin-left:0pt;" align="left"><table style="border:none;border-collapse:collapse;"><colgroup><col width="100" /><col width="100" /></colgroup><tbody><tr style="height:0pt"><td style="border-left:solid #000000 1pt;"><p dir="ltr"><span style="font-weight:400;">Nom</span></p></td><td><p dir="ltr"><span style="font-weight:400;">Valeur</span></p></td></tr><tr><td><p dir="ltr"><span style="font-weight:400;">a|b</span></p></td><td><p dir="ltr"><span style="font-weight:700;">2</span></p></td></tr></tbody></table></div></b><br class="Apple-interchange-newline">
        """#
        #expect(md(html) == """
        # Compte rendu

        **Important** : voir [ce lien](https://docs.example.com/x) *en italique*

        - Un
          - Un point un
        - ~~Deux~~

        | Nom | Valeur |
        | --- | --- |
        | a\\|b | **2** |
        """)
    }

    @Test func googleDocsCasesACocher() {
        let html = #"<ul><li role="checkbox" aria-checked="true"><p>fait</p></li><li role="checkbox" aria-checked="false"><p>pas fait</p></li></ul>"#
        #expect(md(html) == "- [x] fait\n- [ ] pas fait")
    }

    @Test func word() {
        let html = #"""
        <html xmlns:o="urn:schemas-microsoft-com:office:office" xmlns:w="urn:schemas-microsoft-com:office:word"><head><meta charset="utf-8"><meta name=Generator content="Microsoft Word 16"><style><!-- p.MsoNormal {margin:0cm; font-size:12.0pt;} @list l0:level1 {mso-level-number-format:bullet;} --></style></head><body lang=FR style='tab-interval:35.4pt'><!--StartFragment--><p class=MsoNormal><b>Titre gras</b><o:p></o:p></p><p class=MsoListParagraphCxSpFirst style='text-indent:-18.0pt;mso-list:l0 level1 lfo1'><![if !supportLists]><span style='font-family:Symbol'>·<span style='font:7.0pt "Times New Roman"'>&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp; </span></span><![endif]>Premier<o:p></o:p></p><p class=MsoListParagraphCxSpLast style='margin-left:72.0pt;mso-add-space:auto;text-indent:-18.0pt;mso-list:l0 level2 lfo1'><![if !supportLists]><span style='font-family:"Courier New"'>o<span style='font:7.0pt "Times New Roman"'>&nbsp;&nbsp; </span></span><![endif]>Sous-point<o:p></o:p></p><p class=MsoNormal><o:p>&nbsp;</o:p></p><p class=MsoListParagraph style='text-indent:-18.0pt;mso-list:l1 level1 lfo2'><![if !supportLists]><span>1.<span style='font:7.0pt "Times New Roman"'>&nbsp;&nbsp; </span></span><![endif]>Un<o:p></o:p></p><p class=MsoListParagraph style='text-indent:-18.0pt;mso-list:l1 level1 lfo2'><span style='mso-list:Ignore'>2.<span style='font:7.0pt "Times New Roman"'>&nbsp;&nbsp; </span></span>Deux<o:p></o:p></p><p class=MsoNormal>Texte <i>italique</i> et <s>barré</s>.<o:p></o:p></p><!--EndFragment--></body></html>
        """#
        #expect(md(html) == """
        **Titre gras**

        - Premier
          - Sous-point

        1. Un
        2. Deux

        Texte *italique* et ~~barré~~.
        """)
    }

    @Test func editeurDeCodeDonneLeTexteBrut() {
        let vsCode = #"""
        <meta charset='utf-8'><div style="color: #cccccc;background-color: #1f1f1f;font-family: Menlo, Monaco, 'Courier New', monospace;font-weight: normal;font-size: 12px;line-height: 18px;white-space: pre;"><div><span style="color: #569cd6;">let</span><span style="color: #cccccc;"> </span><span style="color: #9cdcfe;">x</span><span style="color: #cccccc;"> = </span><span style="color: #b5cea8;">1</span></div><br><div><span style="color: #dcdcaa;">print</span><span>(x)</span></div></div>
        """#
        #expect(RichPaste.blocks(fromHTML: vsCode) == nil)
        let xcode = #"<div style="font-family: 'SF Mono'"><span style="color: #fc5fa3">let</span> x = 1</div>"#
        #expect(RichPaste.blocks(fromHTML: xcode) == nil)
        // Un vrai `<pre>` (JetBrains, exemple de code d'une page web) : un bloc de code.
        let jetBrains = #"<pre style="background-color:#1e1f22;color:#bcbec4"><span style="color:#cf8e6d;">val </span>x = <span style="color:#2aacb8;">1</span></pre>"#
        #expect(md(jetBrains) == "```\nval x = 1\n```")
        // Du code en ligne au milieu d'un texte normal n'en fait pas un éditeur de code.
        #expect(md(#"<span style="font-family: Helvetica">Lancer </span><code>make</code>"#) == "Lancer `make`")
        #expect(RichPaste.blocks(fromHTML: "<span> </span>") == nil)
    }

    // MARK: Sécurité

    @Test func liensEtImagesSurs() {
        let html = #"""
        <p><a href="javascript:alert(1)">clic</a> <a href=" JAVASCRIPT:alert(1)">deux</a> <a href="file:///etc/hosts">f</a> <a href="/relatif">r</a> <a href="mailto:a@example.com">courriel</a> <img src="data:image/png;base64,AAAA" alt="pixel"> <img src="https://example.com/i.png" alt="logo"></p>
        """#
        #expect(md(html) == "clic deux f r [courriel](mailto:a@example.com) pixel ![logo](https://example.com/i.png)")
        #expect(RichPaste.safeLinkURL("vbscript:x") == nil)
        #expect(RichPaste.safeLinkURL("https://e.com/a b(c)") == "https://e.com/a%20b%28c%29")
    }

    // MARK: Détails

    @Test func imagesEtTexteDeLien() {
        #expect(md(#"<p><img src="https://example.com/a b.png" alt="un [x]"></p>"#) == #"![un \[x\]](https://example.com/a%20b.png)"#)
        #expect(md(#"<a href="https://e.com/(x)">voir [1]</a>"#) == #"[voir \[1\]](https://e.com/%28x%29)"#)
        #expect(md(#"<p><img class="emoji" alt="🎉" src="https://example.com/e.png"> fête</p>"#) == "🎉 fête")
        #expect(md(#"<a href="https://e.com/"><b>gras</b> lien</a>"#) == "[**gras** lien](https://e.com/)")
    }

    @Test func blocsDeCode() {
        #expect(md(#"<pre class="lang-js"><code>a ``` b</code></pre>"#) == "````js\na ``` b\n````")
        #expect(md(#"<div class="highlight highlight-source-python"><pre>x = 1<br>y = 2</pre></div>"#) == "```\nx = 1\ny = 2\n```")
        #expect(md("<pre>\n  indenté\n\tet tab\n</pre>") == "```\n  indenté\n\tet tab\n```")
        #expect(md("<code>a`b</code>") == "``a`b``")
        #expect(md("<code>`x</code>") == "`` `x ``")
        #expect(md("<pre> </pre>") == nil)
    }

    @Test func espacesEtLignes() {
        #expect(md("<p>  a   <b> b </b>  c </p>") == "a **b** c")
        #expect(md("<p>ligne 1<br>ligne 2</p>") == "ligne 1\nligne 2")
        #expect(md("<b>a<br>b</b>") == "**a**\n**b**")
        #expect(md("<p>a<br><br>b</p>") == "a\n\nb")
        #expect(md("<p>a<br></p>") == "a")
        #expect(md("<p>\n  texte\n  sur deux lignes\n</p>") == "texte sur deux lignes")
        #expect(md("<b>gras</b><i>italique</i>") == "**gras***italique*")
    }

    @Test func citationsEtSeparateurs() {
        #expect(md("<blockquote><p>a</p><p>b</p></blockquote>") == "> a\n>\n> b")
        #expect(md("<blockquote><ul><li>x</li></ul></blockquote>") == "> - x")
        #expect(md("<p>a</p><hr><p>b</p>") == "a\n\n---\n\nb")
    }

    @Test func titres() {
        #expect(md("<h2><b>Titre</b> <i>penché</i></h2>") == "## Titre *penché*")
        #expect(md("<h3>a<br>b</h3>") == "### a b")
        #expect(md("<h1> </h1><p>x</p>") == "x")
        #expect(md("<ul><li><h2>Dans une liste</h2></li></ul>") == "- Dans une liste")
    }

    @Test func listes() {
        #expect(md("<ol><li>a<ol><li>b</li></ol></li><li>c</li></ol>") == "1. a\n   1. b\n2. c")
        #expect(md("<ul><li><p>a</p><p>b</p></li></ul>") == "- a\n\n  b")
        #expect(md("<ul><li></li><li>x</li></ul>") == "- x")
        #expect(md(#"<ul class="contains-task-list"><li class="task-list-item"><input type="checkbox" class="task-list-item-checkbox" disabled checked> done</li><li class="task-list-item"><input type="checkbox" disabled> todo<ul><li>sous</li></ul></li></ul>"#)
                == "- [x] done\n- [ ] todo\n  - sous")
        #expect(md("<ul><li><pre>code</pre></li></ul>") == "-\n  ```\n  code\n  ```")
    }

    @Test func tableaux() {
        #expect(md("<table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td>2<br>3</td></tr><tr><td>seul</td></tr></table>")
                == "| A | B |\n| --- | --- |\n| 1 | 2<br>3 |\n| seul |  |")
        // Fusion de cellules, une seule colonne ou une liste dans une cellule : le texte seul.
        #expect(md(#"<table><tr><td colspan="2">titre</td></tr><tr><td>a</td><td>b</td></tr></table>"#) == "titre\n\na\n\nb")
        #expect(md("<table><tr><td><p>mise en page</p></td></tr></table>") == "mise en page")
        #expect(md("<table><tr><td>a</td><td><ul><li>x</li></ul></td></tr><tr><td>b</td><td>c</td></tr></table>") == "a\n\n- x\n\nb\n\nc")
    }

    @Test func soulignéEtBarré() {
        #expect(md("<u>souligné</u> <del>effacé</del> <span style=\"text-decoration: underline line-through\">les deux</span>")
                == "<u>souligné</u> ~~effacé <u>les deux</u>~~")
    }

    @Test func htmlMalForme() {
        #expect(md("<p>a &amp; b &lt;tag&gt; &eacute;t&#233; &#x1F600; AT&T &copy<p>second") == "a & b <tag> été 😀 AT&T &copy\n\nsecond")
        #expect(md("<!-- note --><script>alert('<p>x</p>')</script><style>p { color: red }</style><p>ok</p><unknown>texte</unknown>") == "ok\n\ntexte")
        #expect(md("<b>gras <i>les deux</b> italique</i>") == "**gras *les deux*** italique")
        #expect(md("<p>a < b et c > d</p>") == "a < b et c > d")
        #expect(md("<p title='x>y' data-x=\"<b>\">ok</p>") == "ok")
        #expect(md("<div><div><div>profond</div></div></div>") == "profond")
        #expect(md("<li>seul</li>") == "- seul")
        #expect(md("<p>coupé <b>sans fin") == "coupé **sans fin**")
        #expect(md("<a href=\"https://e.com\">jamais fermé") == "[jamais fermé](https://e.com)")
    }

    @Test func imbricationTresProfondeSansPlantage() {
        for tag in ["div", "span", "blockquote", "b"] {
            let html = String(repeating: "<\(tag)>", count: 5000) + "fond" + String(repeating: "</\(tag)>", count: 5000)
            #expect(md(html)?.contains("fond") == true, "\(tag)")
        }
    }

    // MARK: Collage dans le texte

    @Test func protectionDuTexteColle() {
        let html = "<p># pas un titre</p><p>1. pas une liste</p><p>a *b* c et 2*3*4 et snake_case et https://e.com/a_b*c*</p>"
        #expect(colle(html) == "\\# pas un titre\n\n1\\. pas une liste\n\na \\*b\\* c et 2*3*4 et snake_case et https://e.com/a_b*c*")
        // Le balisage produit n'est jamais protégé, le texte dans le gras l'est.
        #expect(colle("<b>a*b*c</b> <code>*x*</code>") == "**a\\*b\\*c** `*x*`")
        let v = visible(colle("<b>a*b*c</b> <code>*x*</code>"))
        #expect(v == "a*b*c *x*")
    }

    @Test func grasPuisItaliqueRestentDistincts() {
        let s = colle("<b>gras</b><i>italique</i>")
        let a = analyse(s)
        #expect(visible(s) == "grasitalique")
        #expect(a.spans.contains { $0.style == .strong })
        #expect(a.spans.contains { $0.style == .emphasis })
    }

    @Test func placementAutourDuCurseur() {
        // Un paragraphe : dans la ligne.
        #expect(colle("<p>milieu</p>", dans: "avant après", caret: 6) == "avant milieuaprès")
        // Ligne vide : les blocs tels quels.
        #expect(colle("<h2>T</h2><p>P</p>") == "## T\n\nP")
        // Au milieu d'une ligne : le premier bloc s'y fond, la fin reste avec le dernier.
        #expect(colle("<h2>T</h2><p>P</p>", dans: "avant après", caret: 6) == "avant T\n\nPaprès")
        // Un bloc de code ne se fond pas : nouveaux blocs avant et après.
        #expect(colle("<pre>x</pre>", dans: "avant après", caret: 6) == "avant \n\n```\nx\n```\n\naprès")
        // Dans un élément de liste.
        #expect(colle("<ul><li>a</li><li>b</li></ul>", dans: "- item", caret: 6) == "- itema\n- b")
        // Titre collé sur un titre vide : son texte seulement.
        #expect(colle("<h1>T</h1><p>x</p>", dans: "## ", caret: 3) == "## T\n\nx")
        // Sélection remplacée.
        #expect(colle("<b>gras</b>", dans: "un mot ici", caret: 3, longueur: 3) == "un **gras** ici")
        // Fins de ligne Windows gardées.
        #expect(colle("<p>a</p><p>b</p>", dans: "x\r\n\r\n") == "x\r\n\r\na\r\n\r\nb")
        #expect(colle("<pre>1\n2</pre>", dans: "x\r\n\r\n") == "x\r\n\r\n```\r\n1\r\n2\r\n```")
    }

    @Test func collageGardeLeReste() {
        let source = "# Titre\r\n\r\nPremier *mot* et 2*3\r\n\r\n- liste\r\n"
        let caret = (source as NSString).range(of: "Premier").location
        let out = colle("<i>nouveau</i> ", dans: source, caret: caret)
        #expect(out == "# Titre\r\n\r\n*nouveau* Premier *mot* et 2*3\r\n\r\n- liste\r\n")
    }

    @Test func endroitsOuLeTexteResteBrut() {
        let code = "```\nlet x\n```"
        #expect(EditRules.keepsPlainPaste(at: NSRange(location: 6, length: 0), in: analyse(code)))
        let inline = "a `code` b"
        #expect(EditRules.keepsPlainPaste(at: NSRange(location: 5, length: 0), in: analyse(inline)))
        #expect(!EditRules.keepsPlainPaste(at: NSRange(location: 1, length: 0), in: analyse(inline)))
        let math = "a $x+y$ b"
        #expect(EditRules.keepsPlainPaste(at: NSRange(location: 4, length: 0), in: analyse(math)))
        let table = "| a | b |\n| - | - |\n| c | d |"
        #expect(EditRules.keepsPlainPaste(at: NSRange(location: 2, length: 0), in: analyse(table)))
        let yaml = "---\ntitle: x\n---\n\ntexte"
        #expect(EditRules.keepsPlainPaste(at: NSRange(location: 6, length: 0), in: analyse(yaml)))
        #expect(!EditRules.keepsPlainPaste(at: NSRange(location: 20, length: 0), in: analyse(yaml)))
        #expect(!EditRules.keepsPlainPaste(at: NSRange(location: 0, length: 0), in: analyse("")))
    }

    // MARK: Rapidité

    @Test func unMegaOctetDeHTML() {
        var html = "<meta charset='utf-8'><div>"
        var i = 0
        while html.utf8.count < 1_000_000 {
            html += #"<p style="margin:0"><span style="font-weight:700">Titre \#(i)</span> du texte avec <a href="https://example.com/\#(i)">un lien</a>, <em>de l'italique</em> et 2*3 &amp; <code>x_\#(i)</code>.</p>"#
            if i % 20 == 0 { html += "<ul><li>un</li><li>deux<ul><li>trois</li></ul></li></ul>" }
            i += 1
        }
        html += "</div>"
        let start = Date()
        let blocks = RichPaste.blocks(fromHTML: html) ?? []
        let converted = Date()
        let edit = EditRules.pasteRich(blocks, replacing: NSRange(location: 0, length: 0), in: analyse(""))
        let end = Date()
        let text = edit.applied(to: "")
        print("Collage de 1 Mo de HTML : conversion \(Int(converted.timeIntervalSince(start) * 1000)) ms, "
              + "protection et modification \(Int(end.timeIntervalSince(converted) * 1000)) ms, "
              + "\(text.utf8.count / 1024) Kio de markdown")
        #expect(text.hasPrefix("**Titre 0** du texte"))
        #expect(end.timeIntervalSince(start) < 5)
    }
}
