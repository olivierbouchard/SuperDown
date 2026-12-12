import Foundation
import Testing
@testable import SuperDownCore

/// Q152 (5/11) : le surligneur d'Obsidian, `==texte==`, reconnu après cmark (qui ne le connaît pas). Règles : un `==`
/// ouvrant suivi d'un non-blanc, un `==` fermant précédé d'un non-blanc, dans un même paragraphe (ou titre, ou
/// cellule) ; exactement deux `=` (comme `~~` dans cmark-gfm) ; jamais dans du code, une équation, une adresse, une
/// image, la destination d'un lien, l'en-tête YAML.
@Suite struct SurlignageTests {
    /// Le texte (source) de chaque surlignage trouvé.
    func surligne(_ s: String) -> [String] {
        let a = analyse(s)
        return a.spans.filter { $0.style == .highlight }.sorted { $0.range.location < $1.range.location }
            .map { (s as NSString).substring(with: $0.range) }
    }

    // MARK: Reconnaissance (table de cas)

    @Test(arguments: [
        ("==mot==", ["mot"]),
        ("un ==mot surligné== ici", ["mot surligné"]),
        ("==a== et ==b==", ["a", "b"]),
        // En prose, `==` entouré de blancs reste du texte.
        ("a == b", []),
        ("si a == b et c == d", []),
        ("== mot==", []),
        ("==mot ==", []),
        ("== ==", []),
        // Exactement deux `=` (comme `~~` dans cmark-gfm) : `===` ou `====` ne comptent pas.
        ("====", []),
        ("===a===", []),
        ("=a=", []),
        // Au milieu d'un mot, comme Obsidian.
        ("x==y==z", ["y"]),
        ("==a==b==", ["a"]),
        // Peut contenir gras, italique, lien, code.
        ("==**gras**==", ["**gras**"]),
        ("==*it* et [lien](u) et `code`==", ["*it* et [lien](u) et `code`"]),
        ("**==dans le gras==**", ["dans le gras"]),
        ("[==dans le lien==](u)", ["dans le lien"]),
        // Jamais dans du code, une équation, une adresse, une image, un `[[…]]`, la destination d'un lien.
        ("`==code==`", []),
        ("$==x==$", []),
        ("https://exemple.fr/==a== fin", []),
        ("[a](https://exemple.fr/==b==)", []),
        ("![==a==](i.png)", []),
        ("[[==page==]]", []),
        // À cheval sur une autre mise en forme : non.
        ("**a ==b** c==", []),
        ("==a [b== c](u)", []),
        // Protégé par `\`.
        (#"\==a=="#, []),
        (#"==a\=="#, []),
        // Sur plusieurs lignes d'un même paragraphe, mais pas d'un paragraphe à l'autre.
        ("==a\nb==", ["a\nb"]),
        ("==a\n\nb==", []),
        // Titres, listes, citations, encadrés.
        ("# Titre ==important==", ["important"]),
        ("- élément ==x==", ["x"]),
        ("1. élément ==x==", ["x"]),
        ("> citation ==x==", ["x"]),
        ("> [!NOTE]\n> encadré ==x==", ["x"]),
        // Tableaux : chaque cellule à part (comme Obsidian).
        ("| ==a== | b |\n| - | - |\n| c | ==d== |", ["a", "d"]),
        ("| ==a | b== |\n| - | - |\n| c | d |", []),
        // Jamais dans un bloc de code, l'en-tête YAML, une équation en bloc, du HTML.
        ("```\n==x==\n```", []),
        ("    ==x==", []),
        ("---\ntitre: ==x==\n---\ntexte", []),
        ("$$\n==x==\n$$", []),
        ("<div>\n==x==\n</div>", []),
    ])
    func reconnaissance(_ cas: (String, [String])) {
        #expect(surligne(cas.0) == cas.1, "\(cas.0)")
    }

    @Test func symbolesCachesEtElement() throws {
        let s = "un ==mot== ici"
        #expect(visible(s) == "un mot ici")
        let a = analyse(s)
        let el = try #require(a.elements.first { $0.content == NSRange(location: 5, length: 3) })
        #expect(el.whole == NSRange(location: 3, length: 7))
        // Les symboles s'accrochent à gauche, comme ceux du gras : le curseur après « mot » reste dans le surlignage.
        #expect(a.hidden.isHidden(3) && a.hidden.isHidden(4) && a.hidden.isHidden(8) && a.hidden.isHidden(9))
        #expect(!a.hidden.isHidden(5))
        #expect(visible("==**gras** et *it*==") == "gras et it")
        #expect(visible("a == b") == "a == b")
        #expect(visible(#"\==a=="#) == "==a==")
    }

    @Test func passagesRangesParDebut() {
        // L'affichage par morceaux (`StyleIndex`) va plus vite si les passages sont rangés par début.
        let a = analyse("du **gras** puis ==surligné *it*== et `code`")
        let starts = a.spans.map(\.range.location)
        #expect(starts == starts.sorted())
    }

    // MARK: Les autres usages de l'analyse

    @Test func nombreDeMotsEtPlanSansSymboles() {
        let a = analyse("# Le ==titre==\n\nun ==mot== ici")
        #expect(WordCount.visible(a).words == 5)
        #expect(Outline.headings(a).map(\.title) == ["Le titre"])
    }

    @Test func collageRicheMark() {
        let md = RichPaste.blocks(fromHTML: "<p>Un <mark>passage</mark> et <mark><b>gras</b></mark>.</p>")
            .map { RichPaste.render($0).text }
        #expect(md == "Un ==passage== et ==**gras**==.")
        // Le texte venu de la source qui ferait un surlignage est protégé ; `a == b` reste tel quel.
        let blocks = RichPaste.blocks(fromHTML: "<p>==pas surligné== et a == b</p>") ?? []
        let lit = EditRules.pasteRich(blocks, replacing: NSRange(location: 0, length: 0), in: analyse("")).applied(to: "")
        #expect(visible(lit) == "==pas surligné== et a == b")
        #expect(surligne(lit).isEmpty)
        #expect(lit.hasSuffix("et a == b"))
    }

    /// Le fond coloré de Google Docs et de Word devient un surlignage (reporté par Q162, fait le 2026-12-10).
    @Test func collageFondDeGoogleDocs() {
        let html = #"<meta charset="utf-8"><b style="font-weight:normal;" id="docs-internal-guid-1"><p dir="ltr" style="line-height:1.38;background-color:#ffffff;"><span style="font-size:11pt;font-family:Arial;color:#000000;background-color:transparent;font-weight:400;">Du texte </span><span style="font-size:11pt;font-family:Arial;color:#000000;background-color:#ffff00;font-weight:400;">surligné</span><span style="font-size:11pt;color:#000000;background-color:transparent;font-weight:700;"> et gras</span></p></b>"#
        let md = RichPaste.blocks(fromHTML: html).map { RichPaste.render($0).text }
        #expect(md == "Du texte ==surligné== **et gras**")
    }

    @Test func collageFondDeWord() {
        let html = #"<p class=MsoNormal>Un <span style='background:yellow;mso-highlight:yellow'>passage</span> jaune, un <span style='mso-highlight:lime'>vert</span> et <b><span style='background:#FFFF00'>gras</span></b>.</p>"#
        let md = RichPaste.blocks(fromHTML: html).map { RichPaste.render($0).text }
        #expect(md == "Un ==passage== jaune, un ==vert== et ==**gras**==.")
    }

    @Test func collageSansFondNiFondDeBloc() {
        for style in ["background-color:transparent", "background:none", "background-color:#fff", "background-color: rgb(255, 255, 255)",
                      "background-color:rgba(0, 0, 0, 0)", "background-color:inherit", "background:white", "background-color:initial",
                      "mso-highlight:none", "background-color:#FFFFFF"] {
            let html = "<p>Un <span style=\"\(style)\">mot</span>.</p>"
            #expect(RichPaste.blocks(fromHTML: html).map { RichPaste.render($0).text } == "Un mot.", "\(style)")
        }
        // Chrome copie le fond calculé de chaque passage : page sombre, gris très pâle d'un code : pas un surlignage.
        let sombre = #"<p><span style="color: rgb(230, 237, 243); background-color: rgb(13, 17, 23);">Texte</span> <span style="background-color: #444444">gris</span> <span style="background-color: rgb(246, 248, 250);">pâle</span></p>"#
        #expect(RichPaste.blocks(fromHTML: sombre).map { RichPaste.render($0).text } == "Texte gris pâle")
        // Le fond d'un bloc (paragraphe, cellule, page) n'est pas un surlignage.
        let blocs = #"<body style="background:#222"><p style="background-color:#ffff00">Para</p><table><tr><td style="background-color:#eeeeee">a</td></tr></table></body>"#
        #expect(RichPaste.blocks(fromHTML: blocs).map { RichPaste.render($0).text }?.contains("==") == false)
    }

    // MARK: Échappement (Q98) et commandes

    @Test func collageProtegeLeSurlignage() {
        let escaped = EditRules.escapeLiteral("==mot==")
        #expect(escaped != "==mot==")
        #expect(visible(escaped) == "==mot==")
        #expect(surligne(escaped).isEmpty)
        for text in ["a == b", "x = 2", "si a == b et c == d", "====", "https://exemple.fr/==a=="] {
            #expect(EditRules.escapeLiteral(text) == text, "\(text)")
        }
    }

    @Test func frappeDuRaccourci() throws {
        // Taper `==mot==` le reconnaît comme `**mot**` : deux étapes, ⌘Z laisse les symboles en texte.
        #expect(taper("", "==mot==").text == "==mot==")
        #expect(surligne(taper("", "un ==mot== ici").text) == ["mot"])
        let source = "==mot="
        let edits = try #require(EditRules.typed("=", at: 6, in: analyse(source)))
        #expect(edits.count == 2)
        let literal = edits[0].applied(to: source)
        #expect(visible(literal) == "==mot==")
        #expect(surligne(literal).isEmpty)
        #expect(edits[1].applied(to: literal) == "==mot==")
    }

    @Test func frappeSansSurlignageVoulu() {
        // Au milieu d'un mot, le `==` fermant ferait un surlignage : il est protégé (Q98), comme `a*b*`.
        let t = taper("", "a==b==").text
        #expect(visible(t) == "a==b==")
        #expect(surligne(t).isEmpty)
        // En prose ou en calcul : rien à protéger.
        for text in ["a == b", "x = 2", "si a == b et c == d", "a==b", "== titre"] {
            #expect(taper("", text).text == text, "\(text)")
        }
        // Dans du code ou une équation : tel quel.
        #expect(taper("`x`", "==a==", caret: 2).text == "`x==a==`")
        #expect(taper("$x$", "==a==", caret: 2).text == "$x==a==$")
    }

    @Test func frappeDansUneCellule() {
        let initial = "| a | b |\n| - | - |\n|  | c |"
        let p = (initial as NSString).range(of: "  | c").location + 1
        let t = taper(initial, "==x==", caret: p).text
        #expect(surligne(t) == ["x"])
    }

    @Test func basculerLeSurlignage() throws {
        let s = "un mot ici"
        let on = try #require(EditRules.toggleInline(.highlight, selection: NSRange(location: 3, length: 3), in: analyse(s)))
        let t = on.applied(to: s)
        #expect(t == "un ==mot== ici")
        let off = try #require(EditRules.toggleInline(.highlight, selection: NSRange(location: 5, length: 3), in: analyse(t)))
        #expect(off.applied(to: t) == s)
    }
}
