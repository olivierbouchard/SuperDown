import Foundation
import Testing
@testable import SuperDownCore

/// Les liens `[[nom]]` entre les pages d'un Space (issue #15, fonction 1) : repérage dans le texte, crochets cachés
/// comme les autres symboles, page trouvée par son nom de fichier puis par le `name:` de son en-tête YAML.
@Suite struct LiensWikiAnalyseTests {
    @Test func lienWikiCrochetsCaches() {
        let s = "Voir [[note-a]] ici"
        let a = analyse(s)
        #expect(visible(s) == "Voir note-a ici")
        #expect(a.spans.contains { $0.style == .wikiLink("note-a") && ($0.range.location, $0.range.length) == (7, 6) })
        #expect(a.elements.contains { ($0.whole.location, $0.whole.length) == (5, 10) && ($0.content.location, $0.content.length) == (7, 6) })
        #expect(a.images.isEmpty)
    }

    @Test func crochetsAccrochesAGaucheCommeUnLien() {
        let a = analyse("Voir [[a]] ici")
        // `[[` et `]]` : symboles dans le texte, le curseur se met avant eux (comme `[` et `](url)`).
        #expect(a.hidden.isHidden(5) && a.hidden.isHidden(6))
        #expect(a.hidden.isHidden(8) && a.hidden.isHidden(9))
        #expect(!a.hidden.isHidden(7))
        #expect(a.hidden.segments.allSatisfy { $0.attach == .left })
    }

    @Test func libelleEtTitre() {
        #expect(visible("[[nom|Mon libellé]]") == "Mon libellé")
        #expect(analyse("[[nom|Mon libellé]]").spans.contains { $0.style == .wikiLink("nom") })
        #expect(visible("[[nom#Un titre]]") == "nom")
        #expect(analyse("[[nom#Un titre]]").spans.contains { $0.style == .wikiLink("nom") })
        #expect(visible("[[ nom ]]") == " nom ")
        #expect(analyse("[[ nom ]]").spans.contains { $0.style == .wikiLink("nom") }, "blancs de bord ignorés pour chercher")
    }

    @Test func imageWikiResteUneImage() {
        let a = analyse("Voir ![[a.png]] et [[b]]")
        #expect(a.images.map(\.source) == ["a.png"])
        #expect(a.spans.filter { if case .wikiLink = $0.style { true } else { false } }.map(\.style) == [.wikiLink("b")])
        #expect(analyse("![[a.png]]").spans.allSatisfy { if case .wikiLink = $0.style { false } else { true } })
    }

    @Test func pasDeLienDansLeCodeNiVide() {
        for s in ["`[[a]]`", "```\n[[a]]\n```", "[[]]", "[[ ]]", "[[a\nb]]", "[[a]", "[a]]"] {
            #expect(analyse(s).spans.allSatisfy { if case .wikiLink = $0.style { false } else { true } }, "\(s)")
        }
    }

    @Test func lienWikiDansUneListeUneCitationUnGras() {
        #expect(visible("- [[a]]") == "a")
        #expect(visible("> [[a]] b") == "a b")
        #expect(visible("**[[a]]**") == "a")
        #expect(analyse("- [[a]] et [[b|c]]").spans.filter { if case .wikiLink = $0.style { true } else { false } }.count == 2)
    }
}

/// Un Space temporaire de pages (rien de personnel).
struct SpaceDeNotes {
    let racine: URL

    init() throws {
        racine = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-wiki-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: racine, withIntermediateDirectories: true)
    }

    @discardableResult
    func page(_ chemin: String, _ texte: String = "") throws -> URL {
        let url = racine.appendingPathComponent(chemin)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(texte.utf8).write(to: url)
        return url
    }
}

@Suite struct LiensWikiResolutionTests {
    @Test func parNomDeFichier() throws {
        let s = try SpaceDeNotes()
        let a = try s.page("Dossier/note-a.md", "# A")
        try s.page("autre.md")
        #expect(WikiLinks.find("note-a", page: nil, roots: [s.racine])?.standardizedFileURL == a.standardizedFileURL)
        #expect(WikiLinks.find("Note-A", page: nil, roots: [s.racine])?.standardizedFileURL == a.standardizedFileURL,
                "sans tenir compte de la casse")
        #expect(WikiLinks.find("note-a.md", page: nil, roots: [s.racine]) == nil, "le nom s'écrit sans l'extension")
    }

    @Test func parNameDeLEnTete() throws {
        let s = try SpaceDeNotes()
        let m = try s.page("memoire/2026-10-30-preferences.md", "---\nname: preferences-camille\ntype: user\n---\n\nTexte\n")
        let q = try s.page("q.md", "---\r\ndescription: x\r\nname: \"avec espace\" # commentaire\r\n---\r\n")
        #expect(WikiLinks.find("preferences-camille", page: nil, roots: [s.racine])?.standardizedFileURL == m.standardizedFileURL)
        #expect(WikiLinks.find("avec espace", page: nil, roots: [s.racine])?.standardizedFileURL == q.standardizedFileURL)
    }

    @Test func enTeteLongueLueJusquaSaCloture() throws {
        let s = try SpaceDeNotes()
        let long = String(repeating: "description: " + String(repeating: "x", count: 100) + "\n", count: 100)
        let p = try s.page("long.md", "---\n" + long + "name: tout-au-bout\n---\n")
        #expect(WikiLinks.find("tout-au-bout", page: nil, roots: [s.racine])?.standardizedFileURL == p.standardizedFileURL)
    }

    @Test func nomDeFichierAvantName() throws {
        let s = try SpaceDeNotes()
        try s.page("a.md", "---\nname: cible\n---\n")
        let cible = try s.page("z/cible.md")
        #expect(WikiLinks.find("cible", page: nil, roots: [s.racine])?.standardizedFileURL == cible.standardizedFileURL)
    }

    @Test func lienAbsent() throws {
        let s = try SpaceDeNotes()
        try s.page("rien.txt", "")
        try s.page("corps.md", "Pas d'en-tête\n\nname: rien\n")
        try s.page("faux.md", "texte\n---\nname: rien\n---\n")
        #expect(WikiLinks.find("rien", page: nil, roots: [s.racine]) == nil)
        #expect(WikiLinks.find("rien", page: nil, roots: []) == nil, "hors d'un Space : rien")
        #expect(WikiLinks.find("", page: nil, roots: [s.racine]) == nil)
    }

    @Test func memeSpaceSeulement() throws {
        let s = try SpaceDeNotes()
        let autre = try SpaceDeNotes()
        try autre.page("ailleurs.md", "---\nname: ailleurs2\n---\n")
        #expect(WikiLinks.find("ailleurs", page: nil, roots: [s.racine]) == nil)
        #expect(WikiLinks.find("ailleurs2", page: nil, roots: [s.racine]) == nil)
    }

    @Test func deuxPagesDeMemeNomLaPlusProche() throws {
        let s = try SpaceDeNotes()
        let haut = try s.page("dup.md")
        let bas = try s.page("sous/dossier/dup.md")
        let voisine = try s.page("sous/dossier/voisine.md")
        #expect(WikiLinks.find("dup", page: nil, roots: [s.racine])?.standardizedFileURL == haut.standardizedFileURL,
                "la moins profonde")
        #expect(WikiLinks.find("dup", page: voisine, roots: [s.racine])?.standardizedFileURL == bas.standardizedFileURL,
                "celle du dossier de la page d'abord")
    }

    @Test func plusieursNomsDUnCoup() throws {
        let s = try SpaceDeNotes()
        let a = try s.page("a.md")
        let b = try s.page("x/b-fichier.md", "---\nname: b\n---\n")
        let trouves = WikiLinks.find(["a", "b", "c"], page: nil, roots: [s.racine])
        #expect(trouves["a"]?.standardizedFileURL == a.standardizedFileURL)
        #expect(trouves["b"]?.standardizedFileURL == b.standardizedFileURL)
        #expect(trouves["c"] == nil)
    }

    @Test func resoudreNeModifieAucunFichier() throws {
        let s = try SpaceDeNotes()
        let textes = ["---\nname: n1\n---\n", "---\r\nname: n2\r\n...\r\nCorps", "Sans en-tête", "---\nname: n3"]
        var avant: [URL: (Data, Date)] = [:]
        for (i, t) in textes.enumerated() {
            let url = try s.page("p\(i).md", t)
            let date = Date(timeIntervalSince1970: 1_000_000 + Double(i))
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
            avant[url] = (try Data(contentsOf: url), date)
        }
        _ = WikiLinks.find(["n1", "n2", "n3", "p0", "absent"], page: nil, roots: [s.racine])
        for (url, (data, date)) in avant {
            #expect(try Data(contentsOf: url) == data)
            let d = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
            #expect(d == date)
        }
    }
}

@Suite struct EnTeteNameTests {
    @Test func lireNameSansRienModifier() {
        #expect(PageHeader.name(inHeader: "---\nname: memo\n---\n") == "memo")
        #expect(PageHeader.name(inHeader: "---\nnames: x\nname: 'a b'\n---") == "a b")
        #expect(PageHeader.name(inHeader: "---\nname:\n  - x\n---\n") == nil, "valeur pas simple : pas lue")
        #expect(PageHeader.name(inHeader: "name: x\n") == nil, "sans en-tête")
    }
}
