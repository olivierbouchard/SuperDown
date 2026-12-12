import Foundation
import Testing
@testable import SuperDownCore

/// Tape une chaîne caractère par caractère comme l'éditeur (règles de frappe comprises), en partant de `caret`.
func taper(_ initial: String, _ keys: String, caret: Int? = nil) -> (text: String, caret: Int) {
    var text = initial
    var p = caret ?? (initial as NSString).length
    var afterMarks = false
    for ch in keys {
        let a = analyse(text)
        if !afterMarks { p = a.hidden.normalize(p) }
        afterMarks = false
        if let edits = EditRules.typed(String(ch), at: p, in: a) {
            for e in edits {
                text = e.applied(to: text)
                p = e.caret
                afterMarks = e.caretAfterMarks
            }
        } else {
            text = (text as NSString).replacingCharacters(in: NSRange(location: p, length: 0), with: String(ch))
            p += (String(ch) as NSString).length
        }
    }
    return (text, p)
}

@Suite struct FrappeTests {
    @Test func raccourcisDeDebutDeBloc() {
        #expect(taper("", "- a").text == "- a")
        #expect(taper("", "* a").text == "- a")
        #expect(taper("", "[] a").text == "- [ ] a")
        #expect(taper("", "1. a").text == "1. a")
        #expect(taper("", "## a").text == "## a")
        #expect(taper("", "\" a").text == "> a")
        #expect(taper("", "“ a").text == "> a", "guillemet typographique (réglage Smart quotes)")
        #expect(taper("x\n\n", "- a").text == "x\n\n- a")
        #expect(taper("", "# Mon titre").text == "# Mon titre")
        #expect(visible("# Titre ##") == "Titre")
    }

    @Test func raccourciDefaitParAnnulerLaisseLeTexte() {
        let a = analyse("-")
        let edits = EditRules.typed(" ", at: 1, in: a)!
        #expect(edits.count == 2)
        let literal = edits[0].applied(to: "-")
        #expect(literal == "\\- ")
        #expect(visible(literal) == "- ")
        #expect(analyse(literal).styles[0].marker == nil)
    }

    @Test func raccourciBlocRepliableEtCitation() {
        let r = taper("", "> Titre")
        #expect(r.text == "<details>\n<summary>Titre</summary>\n\n</details>")
        let edits = EditRules.typed(" ", at: 1, in: analyse(">"))!
        #expect(edits.count == 2)
        let literal = edits[0].applied(to: ">")
        #expect(visible(literal) == "> ")
        #expect(analyse(literal).styles[0].quote == 0 && analyse(literal).toggles.isEmpty)

        let qEdits = EditRules.typed(" ", at: 1, in: analyse("\""))!
        #expect(qEdits.count == 2)
        #expect(qEdits[0].applied(to: "\"") == "\" ")
    }

    @Test func misesEnFormeEnTapant() {
        #expect(taper("", "**gras** x").text == "**gras** x")
        #expect(taper("", "*it* x").text == "*it* x")
        #expect(taper("", "`code` x").text == "`code` x")
        #expect(taper("", "~barré~ x").text == "~~barré~~ x")
    }

    @Test func apresLeRaccourciOnEcritSansLaMiseEnForme() {
        let r = taper("", "**gras**")
        #expect(r.text == "**gras**")
        #expect(r.caret == 8)
    }

    @Test func signesTapesPourDeVraiSontProteges() {
        #expect(taper("", "2*3*4").text == "2*3*4")
        #expect(taper("", "a_b").text == "a_b")
        #expect(taper("", "<div>").text == "<div>")
        #expect(taper("", "[texte]").text == "[texte]")
        #expect(taper("", "#hashtag").text == "#hashtag")
        #expect(taper("", "2024. an").text == "2024\\. an")
        #expect(taper("", "a $5").text == "a $5")
    }

    @Test func pasDeProtectionDansLeCode() {
        #expect(taper("```\n\n```", "a*b", caret: 4).text == "```\na*b\n```")
        #expect(taper("", "`a*b` x").text == "`a*b` x")
    }

    @Test func separateurEtBlocDeCodeEnTapant() {
        #expect(taper("", "---").text == "---\n\n")
        let code = taper("", "```")
        #expect(code.text == "```\n\n```" && code.caret == 4)
    }

    @Test func toutTaperPuisRelireDonneLeMemeAffichage() {
        let phrase = "Prix : 2*3 = 6, a_b, <tag>, [x], ~tilde, `tick, $5, \\ fin"
        let r = taper("", phrase)
        #expect(visible(r.text) == phrase)
    }
}

@Suite struct CommandesTests {
    @Test func typeDeBloc() {
        let a = analyse("abc")
        #expect(EditRules.setBlockType(.heading2, line: 0, caret: 1, in: a).applied(to: "abc") == "## abc")
        #expect(EditRules.setBlockType(.todo, line: 0, caret: 1, in: a).applied(to: "abc") == "- [ ] abc")
        #expect(EditRules.setBlockType(.code, line: 0, caret: 1, in: a).applied(to: "abc") == "```\nabc\n```")
        let h = analyse("# abc")
        #expect(EditRules.setBlockType(.text, line: 0, caret: 3, in: h).applied(to: "# abc") == "abc")
        let li = analyse("- a\n- b")
        #expect(EditRules.setBlockType(.heading1, line: 1, caret: 6, in: li).applied(to: "- a\n- b") == "- a\n\n# b")
    }

    @Test func grasSurUneSelection() {
        let a = analyse("un mot ici")
        let e = EditRules.toggleInline(.strong, selection: NSRange(location: 3, length: 3), in: a)!
        #expect(e.applied(to: "un mot ici") == "un **mot** ici")
        #expect(e.caret == 5 && e.selectionLength == 3)
        let b = analyse("un **mot** ici")
        let off = EditRules.toggleInline(.strong, selection: NSRange(location: 5, length: 3), in: b)!
        #expect(off.applied(to: "un **mot** ici") == "un mot ici")
        let part = EditRules.toggleInline(.strong, selection: NSRange(location: 6, length: 1), in: b)!
        #expect(part.applied(to: "un **mot** ici") == "un **m**o**t** ici")
    }

    @Test func grasSansLesBlancsDeBord() {
        let a = analyse("un mot ici")
        #expect(EditRules.toggleInline(.emphasis, selection: NSRange(location: 2, length: 5), in: a)!.applied(to: "un mot ici") == "un *mot* ici")
        #expect(EditRules.toggleInline(.underline, selection: NSRange(location: 3, length: 3), in: a)!.applied(to: "un mot ici") == "un <u>mot</u> ici")
    }

    @Test(arguments: [
        // Gras et italique partagés (*** ou ___), ou séparés (**_…_**, *__…__*).
        ("***mot***", InlineStyle.strong, "*mot*"),
        ("***mot***", .emphasis, "**mot**"),
        ("___mot___", .strong, "_mot_"),
        ("___mot___", .emphasis, "__mot__"),
        ("**_mot_**", .strong, "_mot_"),
        ("**_mot_**", .emphasis, "**mot**"),
        ("*__mot__*", .strong, "*mot*"),
        ("*__mot__*", .emphasis, "__mot__"),
        // Surlignage et gras / italique.
        ("**==mot==**", .strong, "==mot=="),
        ("**==mot==**", .highlight, "**mot**"),
        ("==**mot**==", .highlight, "**mot**"),
        ("==**mot**==", .strong, "==mot=="),
        ("*==mot==*", .emphasis, "==mot=="),
        ("*==mot==*", .highlight, "*mot*"),
        ("==*mot*==", .highlight, "*mot*"),
        ("==*mot*==", .emphasis, "==mot=="),
        // Souligné <u>…</u> avec gras, italique, surlignage, barré.
        ("**<u>mot</u>**", .strong, "<u>mot</u>"),
        ("**<u>mot</u>**", .underline, "**mot**"),
        ("<u>**mot**</u>", .underline, "**mot**"),
        ("<u>**mot**</u>", .strong, "<u>mot</u>"),
        ("*<u>mot</u>*", .emphasis, "<u>mot</u>"),
        ("<u>*mot*</u>", .underline, "*mot*"),
        ("==<u>mot</u>==", .highlight, "<u>mot</u>"),
        ("<u>==mot==</u>", .underline, "==mot=="),
        ("<u>~~mot~~</u>", .underline, "~~mot~~"),
        ("~~<u>mot</u>~~", .strike, "<u>mot</u>"),
        // Barré ~~…~~ avec gras, italique, surlignage.
        ("**~~mot~~**", .strong, "~~mot~~"),
        ("**~~mot~~**", .strike, "**mot**"),
        ("~~**mot**~~", .strike, "**mot**"),
        ("~~**mot**~~", .strong, "~~mot~~"),
        ("*~~mot~~*", .emphasis, "~~mot~~"),
        ("~~*mot*~~", .strike, "*mot*"),
        ("==~~mot~~==", .highlight, "~~mot~~"),
        ("~~==mot==~~", .strike, "==mot=="),
        // Code en ligne entouré d'une mise en forme.
        ("**`mot`**", .strong, "`mot`"),
        ("**`mot`**", .code, "**mot**"),
        ("*`mot`*", .emphasis, "`mot`"),
        ("~~`mot`~~", .strike, "`mot`"),
        ("<u>`mot`</u>", .underline, "`mot`"),
        ("==`mot`==", .highlight, "`mot`"),
        // Liens markdown et wiki avec mise en forme externe ou interne.
        ("**[mot](https://x.fr)**", .strong, "[mot](https://x.fr)"),
        ("[**mot**](https://x.fr)", .strong, "[mot](https://x.fr)"),
        ("==[mot](https://x.fr)==", .highlight, "[mot](https://x.fr)"),
        ("**[[Page|mot]]**", .strong, "[[Page|mot]]"),
        // Trois niveaux d'imbrication.
        ("<u>**==mot==**</u>", .underline, "**==mot==**"),
        ("<u>**==mot==**</u>", .strong, "<u>==mot==</u>"),
        ("<u>**==mot==**</u>", .highlight, "<u>**mot**</u>"),
        ("***==mot==***", .emphasis, "**==mot==**"),
        ("***==mot==***", .strong, "*==mot==*"),
        ("***==mot==***", .highlight, "***mot***"),
    ])
    func misesEnFormeImbriquees(_ cas: (String, InlineStyle, String)) throws {
        let phrase = "un \(cas.0) ici"
        let attendu = "un \(cas.2) ici"
        let a = analyse(phrase)
        let sel = (phrase as NSString).range(of: "mot")
        #expect(FormattingBar.isActive(cas.1, selection: sel, in: a), "\(cas.0) (\(cas.1))")
        let edit = try #require(EditRules.toggleInline(cas.1, selection: sel, in: a))
        let apres = edit.applied(to: phrase)
        #expect(apres == attendu, "\(cas.0) (\(cas.1)) → \(apres)")
        #expect((apres as NSString).substring(with: NSRange(location: edit.caret, length: edit.selectionLength)) == "mot",
                "\(cas.0) (\(cas.1)) : sélection gardée sur « mot »")
    }

    @Test func ouvertureTriplePartageeEtCoupesImbriquees() throws {
        func basculer(_ s: String, _ cible: String, _ style: InlineStyle) throws -> String {
            let a = analyse(s)
            let sel = (s as NSString).range(of: cible)
            return try #require(EditRules.toggleInline(style, selection: sel, in: a)).applied(to: s)
        }
        // `***` partagé au début ou à la fin d'un passage dont seule une moitié a les deux styles.
        #expect(try basculer("***a* b**", "a", .emphasis) == "**a b**")
        #expect(try basculer("***a* b**", "a* b", .strong) == "*a* b")
        #expect(try basculer("***a** b*", "a", .strong) == "*a b*")
        #expect(try basculer("***a** b*", "a** b", .emphasis) == "**a** b")
        #expect(try basculer("**a *b***", "b", .emphasis) == "**a b**")
        #expect(try basculer("**a *b***", "a *b", .strong) == "a *b*")
        #expect(try basculer("*a **b***", "b", .strong) == "*a b*")
        #expect(try basculer("*a **b***", "a **b", .emphasis) == "a **b**")
        // Couper un gras autour d'un élément imbriqué sans croiser ses symboles.
        #expect(try basculer("**==un== deux**", "un", .strong) == "==un==** deux**")
        #expect(try basculer("**un ==deux==**", "deux", .strong) == "**un **==deux==")
        #expect(try basculer("**un ==milieu== deux**", "milieu", .strong) == "**un **==milieu==** deux**")
        // Ajouter une mise en forme sur du code en ligne place les symboles autour des accents graves (pas dedans).
        #expect(try basculer("un `mot` ici", "mot", .strong) == "un **`mot`** ici")
        #expect(try basculer("un `mot` ici", "mot", .emphasis) == "un *`mot`* ici")
        #expect(try basculer("un `mot` ici", "mot", .highlight) == "un ==`mot`== ici")
        #expect(try basculer("un `mot` ici", "mot", .strike) == "un ~~`mot`~~ ici")
        #expect(try basculer("un `mot` ici", "mot", .underline) == "un <u>`mot`</u> ici")
    }

    @Test func lien() {
        let a = analyse("voir ici")
        #expect(EditRules.setLink("https://x.y", selection: NSRange(location: 5, length: 3), in: a)!.applied(to: "voir ici") == "voir [ici](https://x.y)")
        let l = analyse("voir [ici](https://x.y)")
        #expect(EditRules.linkURL(at: 7, in: l) == "https://x.y")
        #expect(EditRules.setLink("https://z", selection: NSRange(location: 7, length: 0), in: l)!.applied(to: "voir [ici](https://x.y)") == "voir [ici](https://z)")
        #expect(EditRules.setLink("", selection: NSRange(location: 7, length: 0), in: l)!.applied(to: "voir [ici](https://x.y)") == "voir ici")
    }

    @Test func tabulationDansUneListe() {
        let s = "- a\n- b\n  - c"
        let a = analyse(s)
        #expect(EditRules.indent(line: 1, outdent: false, caret: 6, in: a)!.applied(to: s) == "- a\n  - b\n    - c")
        #expect(EditRules.indent(line: 0, outdent: false, caret: 2, in: a) == nil)
        #expect(EditRules.indent(line: 2, outdent: true, caret: 12, in: a)!.applied(to: s) == "- a\n- b\n- c")
        let n = "1. a\n2. b"
        #expect(EditRules.indent(line: 1, outdent: false, caret: 8, in: analyse(n))!.applied(to: n) == "1. a\n   2. b")
    }

    @Test func dupliquerEtSupprimer() {
        let s = "a\n\nb\n\nc"
        let a = analyse(s)
        #expect(EditRules.duplicateBlock(line: 2, caret: 3, in: a).applied(to: s) == "a\n\nb\n\nb\n\nc")
        #expect(EditRules.deleteBlock(line: 2, in: a).applied(to: s) == "a\n\nc")
        #expect(EditRules.deleteBlock(line: 4, in: a).applied(to: s) == "a\n\nb")
        let l = "- a\n  - sous\n- b"
        #expect(EditRules.deleteBlock(line: 0, in: analyse(l)).applied(to: l) == "- b")
        #expect(EditRules.duplicateBlock(line: 2, caret: 14, in: analyse(l)).applied(to: l) == "- a\n  - sous\n- b\n- b")
    }

    @Test func collerSansMiseEnForme() {
        #expect(EditRules.escapeLiteral("# titre *x*\n- a\n1. b") == "\\# titre \\*x\\*\n\\- a\n1\\. b")
        #expect(visible(EditRules.escapeLiteral("# titre *x*\n- a")) == "# titre *x*\n- a")
    }

    @Test func transformerEnBlocRepliableEtRetour() {
        #expect(BlockType.menuOrder[7] == .toggle)
        let s = "Titre"
        let t = EditRules.setBlockType(.toggle, line: 0, caret: 2, in: analyse(s)).applied(to: s)
        #expect(t == "<details>\n<summary>Titre</summary>\n\n</details>")
        let back = EditRules.setBlockType(.text, line: 1, caret: 19, in: analyse(t, open: true)).applied(to: t)
        #expect(back == "Titre")
        let quote = EditRules.setBlockType(.quote, line: 1, caret: 19, in: analyse(t, open: true)).applied(to: t)
        #expect(quote == "> Titre")
    }

    @Test func deplacerUnBlocAuClavier() {
        let s = "a\n\nb\n\nc"
        let up = EditRules.moveBlock(selection: NSRange(location: 3, length: 0), up: true, in: analyse(s))!
        #expect(up.applied(to: s) == "b\n\na\n\nc" && up.caret == 0)
        let down = EditRules.moveBlock(selection: NSRange(location: 3, length: 0), up: false, in: analyse(s))!
        #expect(down.applied(to: s) == "a\n\nc\n\nb" && down.caret == 6)
        #expect(EditRules.moveBlock(selection: NSRange(location: 0, length: 0), up: true, in: analyse(s)) == nil)
        #expect(EditRules.moveBlock(selection: NSRange(location: 6, length: 0), up: false, in: analyse(s)) == nil)

        let crlf = "a\r\n\r\nb"
        #expect(EditRules.moveBlock(selection: NSRange(location: 5, length: 0), up: true, in: analyse(crlf))!.applied(to: crlf) == "b\r\n\r\na")

        let list = "- a\n  - a1\n- b"
        #expect(EditRules.moveBlock(selection: NSRange(location: 2, length: 0), up: false, in: analyse(list))!.applied(to: list) == "- b\n- a\n  - a1")

        let sub = "- a\n  - x\n  - y\n- b"
        #expect(EditRules.moveBlock(selection: NSRange(location: 8, length: 0), up: false, in: analyse(sub))!.applied(to: sub) == "- a\n  - y\n  - x\n- b")
        #expect(EditRules.moveBlock(selection: NSRange(location: 8, length: 0), up: true, in: analyse(sub)) == nil)

        let num = "1. a\n2. b\n3. c"
        #expect(EditRules.moveBlock(selection: NSRange(location: 3, length: 0), up: false, in: analyse(num))!.applied(to: num) == "1. b\n2. a\n3. c")
        #expect(EditRules.moveBlock(selection: NSRange(location: 8, length: 0), up: false, in: analyse(num))!.applied(to: num) == "1. a\n3. c\n2. b")

        let tog = "<details>\n<summary>T</summary>\n\nC\n\n</details>\n\nAprès"
        #expect(EditRules.moveBlock(selection: NSRange(location: 19, length: 0), up: false, in: analyse(tog))!.applied(to: tog) == "Après\n\n<details>\n<summary>T</summary>\n\nC\n\n</details>")

        let code = "Avant\n\n```\nl1\nl2\n```\n\nAprès"
        #expect(EditRules.moveBlock(selection: NSRange(location: 0, length: 0), up: false, in: analyse(code))!.applied(to: code) == "```\nl1\nl2\n```\n\nAvant\n\nAprès")
        #expect(EditRules.moveBlock(selection: NSRange(location: 11, length: 0), up: false, in: analyse(code))!.applied(to: code) == "Avant\n\nAprès\n\n```\nl1\nl2\n```")

        let multi = EditRules.moveBlock(selection: NSRange(location: 0, length: 4), up: false, in: analyse(s))!
        #expect(multi.applied(to: s) == "c\n\na\n\nb")
    }
}

@Suite struct MenuSlashTests {
    @Test func menuVideMontreLesBlocsDeBase() {
        let items = SlashMenu.filter("")
        #expect(items.first?.id == "text")
        #expect(!items.contains { $0.id == "h4" })
        #expect(SlashMenu.filter("", recent: ["todo"]).first?.group == "Suggestions")
    }

    @Test func rechercheParNomEtAlias() {
        #expect(SlashMenu.filter("h1").first?.id == "h1")
        #expect(SlashMenu.filter("#").first?.id == "h1")
        #expect(SlashMenu.filter("todo").first?.id == "todo")
        #expect(SlashMenu.filter("tâ").first?.id == "todo")
        #expect(SlashMenu.filter("bul").first?.id == "bulleted")
        #expect(SlashMenu.filter("toggle").first?.id == "toggle")
        #expect(SlashMenu.filter(">").first?.id == "toggle")
        #expect(SlashMenu.filter("repliable").first?.id == "toggle")
        #expect(SlashMenu.filter("\"").first?.id == "quote")
        #expect(SlashMenu.filter("h5").first?.id == "h5")
        #expect(SlashMenu.filter("zzz").isEmpty)
        #expect(SlashMenu.filter("titre", title: { $0 == "Heading 1" ? "Titre 1" : $0 }).first?.id == "h1")
    }

    @Test func commandeImage() {
        // `/image` (aussi `/photo`, `/picture`, `/img`, `/illustration`) : dans le groupe « Media » du menu.
        for q in ["image", "ima", "photo", "picture", "img", "illustration"] {
            #expect(SlashMenu.filter(q).first?.action == .image, "/\(q)")
        }
        #expect(SlashMenu.filter("").contains { $0.action == .image && $0.group == "Media" }, "visible sans rien taper")
        #expect(!SlashMenu.filter("turn").contains { $0.action == .image }, "pas un type de bloc à « transformer en »")
    }

    @Test func transformerEn() {
        #expect(SlashMenu.filter("turnh1").first?.action == .turnInto(.heading1))
        #expect(SlashMenu.filter("turn").count == SlashMenu.turnInto.count)
        #expect(SlashMenu.filter("dup").first?.action == .duplicate)
    }
}
