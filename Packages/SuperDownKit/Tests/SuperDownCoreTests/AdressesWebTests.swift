import Foundation
import Testing
@testable import SuperDownCore

/// Q152 (3/11) : les adresses tapées telles quelles deviennent des liens à l'affichage, selon l'extension « autolink »
/// de GFM (GitHub). Le fichier n'est jamais touché.
@Suite struct AdressesWebTests {
    /// Le texte et la destination de chaque adresse trouvée.
    func trouve(_ s: String) -> [String] {
        Autolinks.find(in: s).map { (s as NSString).substring(with: $0.range) + " → " + $0.destination }
    }

    // MARK: Reconnaissance (table de cas, d'après les exemples de la spécification GFM)

    @Test(arguments: [
        // http, https et www.
        ("voir https://exemple.com/x", ["https://exemple.com/x → https://exemple.com/x"]),
        ("http://exemple.com", ["http://exemple.com → http://exemple.com"]),
        ("HTTPS://EXEMPLE.COM/A", ["HTTPS://EXEMPLE.COM/A → HTTPS://EXEMPLE.COM/A"]),
        ("www.commonmark.org", ["www.commonmark.org → https://www.commonmark.org"]),
        ("Visit www.commonmark.org/help for more information.", ["www.commonmark.org/help → https://www.commonmark.org/help"]),
        // Ponctuation finale exclue.
        ("Visit www.commonmark.org.", ["www.commonmark.org → https://www.commonmark.org"]),
        ("Visit www.commonmark.org/a.b.", ["www.commonmark.org/a.b → https://www.commonmark.org/a.b"]),
        ("Voir https://exemple.com/x, puis", ["https://exemple.com/x → https://exemple.com/x"]),
        ("https://exemple.com/x?!:*_~'\"", ["https://exemple.com/x → https://exemple.com/x"]),
        // Parenthèses : équilibrées gardées, une `)` en trop exclue.
        ("www.google.com/search?q=Markup+(business)", ["www.google.com/search?q=Markup+(business) → https://www.google.com/search?q=Markup+(business)"]),
        ("www.google.com/search?q=Markup+(business)))", ["www.google.com/search?q=Markup+(business) → https://www.google.com/search?q=Markup+(business)"]),
        ("(www.google.com/search?q=Markup+(business))", ["www.google.com/search?q=Markup+(business) → https://www.google.com/search?q=Markup+(business)"]),
        ("(www.google.com/search?q=Markup+(business)", ["www.google.com/search?q=Markup+(business) → https://www.google.com/search?q=Markup+(business)"]),
        ("(Voir https://fr.wikipedia.org/wiki/Gras_(typographie))", ["https://fr.wikipedia.org/wiki/Gras_(typographie) → https://fr.wikipedia.org/wiki/Gras_(typographie)"]),
        ("www.google.com/search?q=(business))+ok", ["www.google.com/search?q=(business))+ok → https://www.google.com/search?q=(business))+ok"]),
        // `;` d'une entité exclu ; `&` au milieu gardé.
        ("www.google.com/search?q=commonmark&hl=en", ["www.google.com/search?q=commonmark&hl=en → https://www.google.com/search?q=commonmark&hl=en"]),
        ("www.google.com/search?q=commonmark&hl;", ["www.google.com/search?q=commonmark → https://www.google.com/search?q=commonmark"]),
        // `<` arrête l'adresse.
        ("www.commonmark.org/he<lp", ["www.commonmark.org/he → https://www.commonmark.org/he"]),
        // Domaine : un `_` dans les deux derniers segments refuse ; `localhost` sans point, avec `http://`.
        ("www.exem_ple.com", []),
        ("www.a_b.exemple.com", ["www.a_b.exemple.com → https://www.a_b.exemple.com"]),
        ("http://localhost:8080/x", ["http://localhost:8080/x → http://localhost:8080/x"]),
        // Pas une adresse : collée à un mot, `www.` en majuscules, rien après le schéma ou `www.`.
        ("xhttps://exemple.com", []), ("awww.exemple.com", []), ("WWW.exemple.com", []),
        ("https://", []), ("https:// x", []), ("www.", []), ("www. exemple", []),
        // `www.` après `*`, `_`, `~` ou `(`.
        ("*www.exemple.com*", ["www.exemple.com → https://www.exemple.com"]),
        ("(www.exemple.com)", ["www.exemple.com → https://www.exemple.com"]),
        // Une adresse qui contient des signes de mise en forme reste entière.
        ("https://exemple.com/a_b*c*d~e~f", ["https://exemple.com/a_b*c*d~e~f → https://exemple.com/a_b*c*d~e~f"]),
        // Accents et espace insécable (choix SuperDown : une espace insécable, courante avant `:` en français, finit
        // l'adresse ; cmark-gfm la garderait).
        ("Café https://exemple.com/été", ["https://exemple.com/été → https://exemple.com/été"]),
        ("Site\u{A0}: https://exemple.com/x\u{A0}!", ["https://exemple.com/x → https://exemple.com/x"]),
        ("https://exemple.com/x\u{202F}?", ["https://exemple.com/x → https://exemple.com/x"]),
        // Plusieurs adresses.
        ("a https://un.fr et www.deux.fr", ["https://un.fr → https://un.fr", "www.deux.fr → https://www.deux.fr"]),
    ])
    func adressesWeb(_ cas: (String, [String])) {
        #expect(trouve(cas.0) == cas.1, "\(cas.0)")
    }

    @Test(arguments: [
        ("foo@bar.baz", ["foo@bar.baz → mailto:foo@bar.baz"]),
        ("Écrire à prenom.nom@exemple.fr.", ["prenom.nom@exemple.fr → mailto:prenom.nom@exemple.fr"]),
        ("hello@mail+xyz.example isn't valid, but hello+xyz@mail.example is.", ["hello+xyz@mail.example → mailto:hello+xyz@mail.example"]),
        ("a.b-c_d@a.b", ["a.b-c_d@a.b → mailto:a.b-c_d@a.b"]),
        ("a.b-c_d@a.b.", ["a.b-c_d@a.b → mailto:a.b-c_d@a.b"]),
        ("a.b-c_d@a.b-", []), ("a.b-c_d@a.b_", []),
        // Sans point après `@`, `@` seul, deux `@`, un `/` avant (une adresse web).
        ("nom@exemple", []), ("@exemple.fr", []), ("x/foo@bar.com", []),
        // Deux `@` : le second courriel seul, comme cmark-gfm.
        ("a@b@c.fr", ["b@c.fr → mailto:b@c.fr"]),
        // Le courriel dans une adresse web en fait partie : un seul lien.
        ("https://exemple.com/a@b.com", ["https://exemple.com/a@b.com → https://exemple.com/a@b.com"]),
        ("(moi@exemple.fr)", ["moi@exemple.fr → mailto:moi@exemple.fr"]),
    ])
    func courriels(_ cas: (String, [String])) {
        #expect(trouve(cas.0) == cas.1, "\(cas.0)")
    }

    @Test func passagesExclusIgnores() {
        let s = "`https://a.fr` et https://b.fr" as NSString
        let found = Autolinks.find(in: s, range: NSRange(location: 0, length: s.length), excluded: [NSRange(location: 0, length: 14)])
        #expect(found.map { s.substring(with: $0.range) } == ["https://b.fr"])
        // Un passage exclu arrête une adresse commencée avant lui.
        let t = "https://a.fr/x`code`" as NSString
        let cut = Autolinks.find(in: t, range: NSRange(location: 0, length: t.length), excluded: [NSRange(location: 14, length: 6)])
        #expect(cut.map { t.substring(with: $0.range) } == ["https://a.fr/x"])
    }

    @Test func adresseSeule() {
        #expect(Autolinks.single("https://exemple.com/x") == "https://exemple.com/x")
        #expect(Autolinks.single("  www.exemple.com/x\n") == "https://www.exemple.com/x")
        #expect(Autolinks.single("moi@exemple.fr") == "mailto:moi@exemple.fr")
        for pas in ["voir https://exemple.com", "https://exemple.com voir", "https://a.fr https://b.fr", "texte", "",
                    "https://exemple.com.", "javascript:alert(1)", "file:///etc/passwd", "ftp://exemple.com"] {
            #expect(Autolinks.single(pas) == nil, "\(pas)")
        }
    }

    // MARK: Dans l'analyse

    /// Les liens de l'analyse : texte visible → destination.
    func liens(_ s: String) -> [String] {
        let a = Analyzer.analyze(s as NSString)
        return a.spans.compactMap {
            guard case .link(let url) = $0.style else { return nil }
            return (s as NSString).substring(with: $0.range) + " → " + url
        }
    }

    @Test func liensDansLesBlocs() {
        #expect(liens("Voir https://exemple.com/x.") == ["https://exemple.com/x → https://exemple.com/x"])
        #expect(liens("# Titre www.exemple.com") == ["www.exemple.com → https://www.exemple.com"])
        #expect(liens("- élément moi@exemple.fr") == ["moi@exemple.fr → mailto:moi@exemple.fr"])
        #expect(liens("> cité https://a.fr") == ["https://a.fr → https://a.fr"])
        #expect(liens("| a | b |\n| - | - |\n| https://a.fr | x |") == ["https://a.fr → https://a.fr"])
        #expect(liens("<details>\n<summary>Voir https://a.fr</summary>\n\nx\n\n</details>") == ["https://a.fr → https://a.fr"])
        #expect(liens("> [!NOTE]\n> https://a.fr") == ["https://a.fr → https://a.fr"])
        #expect(liens("Texte[^1].\n\n[^1]: https://a.fr") == ["https://a.fr → https://a.fr"])
        #expect(liens("$a+b$ et https://c.fr") == ["https://c.fr → https://c.fr"])
        #expect(liens("**https://a.fr** et *www.b.fr*") == ["https://a.fr → https://a.fr", "www.b.fr → https://www.b.fr"])
    }

    @Test func jamaisDansCodeEquationEnTeteOuLien() {
        for s in ["`https://a.fr`", "```\nhttps://a.fr\n```", "    https://a.fr",
                  "---\nsource: https://a.fr\n---\n\nTexte", "[[www.a.fr]]", "![www.a.fr](i.png)",
                  "<a href=\"https://a.fr\">x</a>", "<div>\nhttps://a.fr\n</div>", "Texte <span title=\"https://a.fr\">x</span>"] {
            #expect(liens(s).isEmpty, "\(s.debugDescription)")
        }
        // Un lien existant, ou une adresse déjà entre `<…>` : un seul lien, le sien.
        #expect(liens("[https://a.fr](https://b.fr)") == ["https://a.fr → https://b.fr"])
        #expect(liens("[voir www.a.fr ici](https://b.fr)") == ["voir www.a.fr ici → https://b.fr"])
        #expect(liens("<https://a.fr>") == ["https://a.fr → https://a.fr"])
        #expect(liens("<moi@exemple.fr>") == ["moi@exemple.fr → mailto:moi@exemple.fr"])
    }

    @Test func adresseNueSansSymboleCache() {
        let s = "Voir https://exemple.com/a_b*c*d~e~f et https://x.fr/*a*b."
        let a = Analyzer.analyze(s as NSString)
        #expect(liens(s) == ["https://exemple.com/a_b*c*d~e~f → https://exemple.com/a_b*c*d~e~f", "https://x.fr/*a*b → https://x.fr/*a*b"])
        // Rien de caché, aucune mise en forme dans les adresses : leurs `*` et `~` restent visibles, comme sur GitHub.
        #expect(a.rawHidden.isEmpty)
        #expect(a.spans.allSatisfy { if case .link = $0.style { true } else { false } })
        #expect(a.elements.isEmpty)
        // Le gras autour de l'adresse reste.
        let g = Analyzer.analyze("**https://a.fr**" as NSString)
        #expect(g.spans.contains { $0.style == .strong })
        #expect(g.rawHidden.count == 2)
    }

    @Test func lienNuReconnu() {
        let a = Analyzer.analyze("Voir https://a.fr et [b](https://b.fr) et <https://c.fr>" as NSString)
        let links = a.spans.filter { if case .link = $0.style { true } else { false } }
        #expect(links.map { a.isBareAutolink($0) } == [true, false, false])
    }

    // MARK: ⌘K et collage sur une sélection

    func appliquer(_ e: Edit, _ s: String) -> String {
        let out = NSMutableString(string: s)
        for c in e.changes.reversed() { out.replaceCharacters(in: c.range, with: c.replacement) }
        return out as String
    }

    @Test func collerUneAdresseSurUneSelection() throws {
        func coller(_ s: String, _ sel: NSRange, _ colle: String) -> String? {
            EditRules.pasteLink(colle, selection: sel, in: Analyzer.analyze(s as NSString)).map { appliquer($0, s) }
        }
        #expect(coller("Un mot ici", NSRange(location: 3, length: 3), "https://exemple.com/x") == "Un [mot](https://exemple.com/x) ici")
        #expect(coller("Un mot ici", NSRange(location: 3, length: 3), " www.exemple.com\n") == "Un [mot](https://www.exemple.com) ici")
        #expect(coller("Écrire ici", NSRange(location: 0, length: 6), "moi@exemple.fr") == "[Écrire](mailto:moi@exemple.fr) ici")
        #expect(coller("**gras** fin", NSRange(location: 0, length: 8), "https://a.fr") == "[**gras**](https://a.fr) fin")
        // Parenthèse non appariée : adresse entre `<…>`.
        #expect(coller("mot", NSRange(location: 0, length: 3), "https://a.fr/x(y") == "[mot](<https://a.fr/x(y>)")
        // Sur le texte d'un lien : son adresse change.
        #expect(coller("[mot](https://a.fr)", NSRange(location: 1, length: 3), "https://b.fr") == "[mot](https://b.fr)")
        // Collage ordinaire : pas une adresse, pas de sélection, plusieurs lignes, code, adresse nue sélectionnée,
        // un morceau de lien ou de gras, en-tête YAML, bloc de code.
        #expect(coller("Un mot", NSRange(location: 3, length: 3), "pas une adresse") == nil)
        #expect(coller("Un mot", NSRange(location: 3, length: 0), "https://a.fr") == nil)
        #expect(coller("Un\nmot", NSRange(location: 0, length: 6), "https://a.fr") == nil)
        #expect(coller("Un `mot`", NSRange(location: 4, length: 3), "https://a.fr") == nil)
        #expect(coller("Voir https://a.fr", NSRange(location: 5, length: 12), "https://b.fr") == nil)
        #expect(coller("[un lien](https://a.fr) et", NSRange(location: 4, length: 10), "https://b.fr") == nil)
        #expect(coller("**gras** fin", NSRange(location: 4, length: 7), "https://a.fr") == nil)
        #expect(coller("---\nt: x\n---\n\nTexte", NSRange(location: 4, length: 4), "https://a.fr") == nil)
        #expect(coller("```\ncode\n```", NSRange(location: 4, length: 4), "https://a.fr") == nil)
        #expect(coller("$x+y$", NSRange(location: 1, length: 3), "https://a.fr") == nil)
        // Tableau : une adresse avec `|` casserait la ligne.
        #expect(coller("| a | b |\n| - | - |\n| mot | x |", NSRange(location: 22, length: 3), "https://a.fr") == "| a | b |\n| - | - |\n| [mot](https://a.fr) | x |")
        #expect(coller("| a | b |\n| - | - |\n| mot | x |", NSRange(location: 22, length: 3), "https://a.fr/x|y") == nil)
    }

    @Test func cmdKSurUneAdresse() throws {
        func lier(_ s: String, _ sel: NSRange, _ url: String) -> String? {
            EditRules.setLink(url, selection: sel, in: Analyzer.analyze(s as NSString)).map { appliquer($0, s) }
        }
        // Adresse nue, curseur dedans : le texte reste, l'adresse change ; la même adresse ou vide : rien.
        #expect(lier("Voir https://a.fr ici", NSRange(location: 8, length: 0), "https://b.fr") == "Voir [https://a.fr](https://b.fr) ici")
        #expect(lier("Voir https://a.fr ici", NSRange(location: 8, length: 0), "https://a.fr") == nil)
        #expect(lier("Voir https://a.fr ici", NSRange(location: 8, length: 0), "") == nil)
        #expect(lier("Voir https://a.fr ici", NSRange(location: 5, length: 12), "https://b.fr") == "Voir [https://a.fr](https://b.fr) ici")
        #expect(lier("Voir https://a.fr ici", NSRange(location: 0, length: 21), "https://b.fr") == "[Voir https://a.fr ici](https://b.fr)",
                "sélection plus large : un lien d'elle")
        // `<…>` : refait en `[texte](adresse)` (avant, ⌘K écrivait `<https://a.fr](…)`, un lien cassé).
        #expect(lier("Voir <https://a.fr> ici", NSRange(location: 9, length: 0), "https://b.fr") == "Voir [https://a.fr](https://b.fr) ici")
        #expect(lier("Voir <https://a.fr> ici", NSRange(location: 9, length: 0), "") == "Voir https://a.fr ici")
        // Un lien ordinaire : comme avant.
        #expect(lier("[mot](https://a.fr)", NSRange(location: 2, length: 0), "https://b.fr") == "[mot](https://b.fr)")
    }
}
