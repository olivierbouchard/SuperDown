import Foundation
import Testing
@testable import SuperDownCore

/// Q152 (11/11) : la largeur d'une image réécrite dans sa forme (`<img width>`, `![[x|200]]`, `![alt|200](x)`
/// d'Obsidian ; une image markdown sans largeur devient `<img>`), ses bornes, le retour à la taille d'origine, le
/// texte alternatif ; seule cette image change, le reste du fichier reste octet pour octet.
@Suite struct TailleImagesTests {
    /// L'image en bloc de la ligne `l` du texte.
    func image(_ s: String, ligne l: Int = 0) throws -> ImageItem {
        try #require(Analyzer.analyze(s as NSString).image(onLine: l))
    }

    /// La largeur `w` écrite dans l'image de la ligne `l`.
    func largeur(_ s: String, _ w: Int?, hauteur: Int? = nil, ligne l: Int = 0) throws -> String {
        let edit = try #require(ImageEditing.setWidth(w, height: hauteur, of: try image(s, ligne: l), in: s as NSString, caret: 0))
        return edit.applied(to: s)
    }

    // MARK: <img>

    @Test func imgLargeurRemplacee() throws {
        #expect(try largeur("<img src=\"a.png\" width=\"300\">", 240) == "<img src=\"a.png\" width=\"240\">")
        #expect(try largeur("<img src='a.png' width='300px' alt='x'>", 240) == "<img src='a.png' width='240' alt='x'>")
        #expect(try largeur("<img src=a.png width=300>", 120) == "<img src=a.png width=120>")
    }

    @Test func imgLargeurAjoutee() throws {
        #expect(try largeur("<img src=\"a.png\">", 240) == "<img src=\"a.png\" width=\"240\">")
        #expect(try largeur("<img src=\"a.png\" />", 240) == "<img src=\"a.png\" width=\"240\" />")
        #expect(try largeur("<img src=\"a.png\"/>", 240) == "<img src=\"a.png\" width=\"240\"/>")
    }

    @Test func imgHauteurSuitLaLargeur() throws {
        #expect(try largeur("<img src=\"a.png\" width=\"300\" height=\"200\">", 150, hauteur: 100)
                == "<img src=\"a.png\" width=\"150\" height=\"100\">")
        // Hauteur inconnue : elle est retirée (sinon GitHub déformerait l'image).
        #expect(try largeur("<img src=\"a.png\" height=\"200\" width=\"300\">", 150)
                == "<img src=\"a.png\" width=\"150\">")
    }

    @Test func imgTailleDOrigine() throws {
        #expect(try largeur("<img src=\"a.png\" width=\"300\" alt=\"x\">", nil) == "<img src=\"a.png\" alt=\"x\">")
        #expect(try largeur("<img src=\"a.png\" width=\"300\" height=\"20\" />", nil) == "<img src=\"a.png\" />")
        #expect(ImageEditing.setWidth(nil, of: try image("<img src=\"a.png\">"), in: "<img src=\"a.png\">", caret: 0) == nil,
                "rien à retirer")
    }

    // MARK: ![[x]] (Obsidian)

    @Test func wikiLargeur() throws {
        #expect(try largeur("![[chat.png|300]]", 200) == "![[chat.png|200]]")
        #expect(try largeur("![[chat.png|300x100]]", 200) == "![[chat.png|200]]", "proportions gardées : la largeur seule")
        #expect(try largeur("![[chat.png]]", 200) == "![[chat.png|200]]")
        #expect(try largeur("![[chat.png#^a]]", 200) == "![[chat.png#^a|200]]")
        #expect(try largeur("![[chat.png|300]]", nil) == "![[chat.png]]")
        #expect(try largeur("![[chat.png|un chat|300]]", 90) == "![[chat.png|un chat|90]]")
        #expect(try largeur("![[chat.png|un chat]]", 90) == "![[chat.png|un chat|90]]")
        #expect(try largeur("![[chat.png|un chat|300]]", nil) == "![[chat.png|un chat]]")
    }

    @Test func wikiLargeurLueApresUnTexte() throws {
        #expect(try image("![[chat.png|un chat|300]]").width == 300)
        #expect(try image("![[chat.png|300x80]]").width == 300)
    }

    // MARK: ![alt](x)

    @Test func markdownSansLargeurDevientImg() throws {
        #expect(try largeur("![Un chat](Page/chat.png)", 240) == "<img src=\"Page/chat.png\" alt=\"Un chat\" width=\"240\">")
        #expect(try largeur("![](Page/chat.png)", 240) == "<img src=\"Page/chat.png\" width=\"240\">")
        #expect(try largeur("![a \"b\" & c](x.png \"Titre\")", 100)
                == "<img src=\"x.png\" alt=\"a &quot;b&quot; &amp; c\" title=\"Titre\" width=\"100\">")
        #expect(try largeur("![a](<Mon dossier/x.png>)", 100) == "<img src=\"Mon%20dossier/x.png\" alt=\"a\" width=\"100\">")
        // Relue : une image HTML de cette largeur.
        let s = try largeur("![Un chat](Page/chat.png)", 240)
        let i = try image(s)
        #expect(i.syntax == .html && i.width == 240 && i.alt == "Un chat" && i.source == "Page/chat.png")
    }

    @Test func markdownSansLargeurTailleDOrigineRienAFaire() throws {
        #expect(ImageEditing.setWidth(nil, of: try image("![a](x.png)"), in: "![a](x.png)", caret: 0) == nil)
    }

    @Test func markdownObsidianLargeurGardeSaForme() throws {
        #expect(try image("![Un chat|300](chat.png)").width == 300)
        #expect(try image("![Un chat|300](chat.png)").alt == "Un chat")
        #expect(try image("![|300x200](chat.png)").width == 300)
        #expect(try largeur("![Un chat|300](chat.png)", 200) == "![Un chat|200](chat.png)")
        #expect(try largeur("![Un chat|300x200](chat.png)", 200) == "![Un chat|200](chat.png)")
        #expect(try largeur("![Un chat|300](chat.png)", nil) == "![Un chat](chat.png)")
    }

    // MARK: Ailleurs dans le fichier

    @Test func seuleCetteImageChangeOctetPourOctet() throws {
        let s = "# Titre\r\n\r\n<img src=\"a.png\" width=\"300\">\r\n\r\n> ![b](b.png)\r\n\r\n- ![[c.png|50]]\r\n\r\nFin  \r\n"
        let a = Analyzer.analyze(s as NSString)
        #expect(a.images.count == 3)
        for (n, item) in a.images.enumerated() {
            let edit = try #require(ImageEditing.setWidth(77, of: item, in: s as NSString, caret: 0))
            let out = edit.applied(to: s)
            // Tout ce qui est hors de l'étendue de l'image est identique (CRLF compris).
            let r = item.range
            let ns = s as NSString, no = out as NSString
            let delta = no.length - ns.length
            #expect(no.substring(to: r.location) == ns.substring(to: r.location), "image \(n)")
            #expect(no.substring(from: r.upperBound + delta) == ns.substring(from: r.upperBound), "image \(n)")
            #expect(Analyzer.analyze(no).images.first { $0.line == item.line }?.width == 77, "image \(n)")
        }
    }

    @Test func curseurApresLImageSuitLaModification() throws {
        let s = "<img src=\"a.png\">\n\nApres"
        let i = try image(s)
        let edit = try #require(ImageEditing.setWidth(240, of: i, in: s as NSString, caret: 17))
        #expect(edit.caret == 17 + (" width=\"240\"" as NSString).length)
        let avant = try #require(ImageEditing.setWidth(240, of: i, in: s as NSString, caret: 0))
        #expect(avant.caret == 0)
    }

    // MARK: Bornes

    @Test func bornes() {
        #expect(ImageEditing.clampedWidth(30, column: 700) == 48)
        #expect(ImageEditing.clampedWidth(900, column: 700) == 700)
        #expect(ImageEditing.clampedWidth(301.6, column: 700) == 302)
        #expect(ImageEditing.clampedWidth(10, column: 40) == 40, "colonne plus étroite que le minimum : la colonne")
    }

    // MARK: Texte alternatif

    func alt(_ s: String, _ texte: String) throws -> String? {
        ImageEditing.setAlt(texte, of: try image(s), in: s as NSString, caret: 0)?.applied(to: s)
    }

    @Test func altMarkdown() throws {
        #expect(try alt("![Un chat](chat.png)", "Un chien") == "![Un chien](chat.png)")
        #expect(try alt("![](chat.png \"t\")", "Un [gros] chien") == "![Un \\[gros\\] chien](chat.png \"t\")")
        #expect(try alt("![Un chat|300](chat.png)", "Rien") == "![Rien|300](chat.png)", "largeur d'Obsidian gardée")
        #expect(try alt("![Un *chat*](chat.png)", "") == "![](chat.png)")
        #expect(try alt("![Un chat](chat.png)", "Un chat") == nil, "inchangé")
    }

    @Test func altHTML() throws {
        #expect(try alt("<img src=\"a.png\" alt=\"Un chat\" width=\"3\">", "Un \"chien\" & co")
                == "<img src=\"a.png\" alt=\"Un &quot;chien&quot; &amp; co\" width=\"3\">")
        #expect(try alt("<img src=\"a.png\" width=\"3\">", "Chat") == "<img src=\"a.png\" alt=\"Chat\" width=\"3\">")
        #expect(try alt("<img src='a.png' alt='x'>", "l'ami") == "<img src='a.png' alt='l&#39;ami'>")
        #expect(try alt("<img src=\"a.png\" alt=\"x\">", "") == "<img src=\"a.png\" alt=\"\">")
    }

    @Test func altLuDecode() throws {
        for (s, attendu) in [("<img src=\"a.png\" alt=\"a &amp; &quot;b&quot;\">", "a & \"b\""),
                             ("![Un chat|300](chat.png)", "Un chat"),
                             ("![Un \\[gros\\] \"chat\"](chat.png)", "Un [gros] \"chat\"")] {
            #expect(ImageEditing.altText(of: try image(s), in: s as NSString) == attendu)
        }
    }

    @Test func altWikiPasModifiable() throws {
        let i = try image("![[chat.png]]")
        #expect(!ImageEditing.canEditAlt(i))
        #expect(ImageEditing.setAlt("x", of: i, in: "![[chat.png]]", caret: 0) == nil)
    }

    @Test func altCRLFEtReste() throws {
        let s = "a\r\n\r\n![Un chat](chat.png)\r\n\r\nb ![x](y.png)\r\n"
        let out = try #require(ImageEditing.setAlt("Chien", of: try image(s, ligne: 2), in: s as NSString, caret: 0)?.applied(to: s))
        #expect(out == "a\r\n\r\n![Chien](chat.png)\r\n\r\nb ![x](y.png)\r\n")
    }
}
