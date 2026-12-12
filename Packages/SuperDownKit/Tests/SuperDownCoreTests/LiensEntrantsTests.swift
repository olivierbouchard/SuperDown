import Foundation
import Testing
@testable import SuperDownCore

/// Les liens entrants (backlinks, Q143) : les pages du Space qui pointent vers une page, par `[[nom]]` (règle de
/// `WikiLinks`, alias et `#titre` compris) ou par un lien markdown relatif ; calculés à la demande, sans index.
@Suite struct LiensEntrantsTests {
    func noms(_ liens: [Backlink]?) -> [String] {
        (liens ?? []).map { $0.page.deletingPathExtension().lastPathComponent }
    }

    @Test func lesDeuxSyntaxesAliasTitreEtCasse() throws {
        let s = try SpaceDeNotes()
        let cible = try s.page("Cible.md", "# Cible\n\n## Titre\n")
        try s.page("A.md", "Voir [[Cible]].\n")
        try s.page("dossier/B.md", "Voir [la cible](../Cible.md).\n")
        try s.page("C.md", "Voir [titre](Cible.md#titre).\n")
        try s.page("D.md", "Voir [[cible|autre nom]].\n")
        try s.page("E.md", "Voir [[CIBLE#Titre]].\n")
        try s.page("F.md", "Rien ici, ni [web](https://example.com/Cible.md), ni [[Autre]].\n")
        try s.page("G.md", "Une image ![Cible](Cible.md) n'est pas un lien.\n")
        #expect(noms(Backlinks.find(to: cible, roots: [s.racine])) == ["A", "B", "C", "D", "E"])
    }

    @Test func extraitLigneEtEmplacement() throws {
        let s = try SpaceDeNotes()
        let cible = try s.page("Cible.md")
        let texte = "# A\n\n- Voir [[Cible|la cible]] **ici**\n- puis [[Cible]]\n"
        try s.page("A.md", texte)
        let liens = try #require(Backlinks.find(to: cible, roots: [s.racine]))
        #expect(liens.count == 1, "une ligne par page, le premier lien")
        let l = try #require(liens.first)
        #expect(l.excerpt == "Voir la cible ici", "symboles markdown cachés, comme dans l'éditeur")
        #expect(l.line == 2)
        #expect(l.range == (texte as NSString).range(of: "la cible"), "le texte visible du lien")
    }

    @Test func extraitTronqueAutourDuLien() throws {
        let s = try SpaceDeNotes()
        let cible = try s.page("Cible.md")
        let long = String(repeating: "mot ", count: 80)
        try s.page("A.md", long + "[[Cible]] fin " + long + "\n")
        let l = try #require(Backlinks.find(to: cible, roots: [s.racine])?.first)
        #expect(l.excerpt.hasPrefix("…"), "début coupé : le lien est loin")
        #expect(l.excerpt.contains("Cible fin"))
        #expect((l.excerpt as NSString).length <= Backlinks.excerptLength + 2)
    }

    @Test func pageDeMemeNomAilleurs() throws {
        let s = try SpaceDeNotes()
        let cible = try s.page("a/Nom.md")
        try s.page("b/Nom.md")
        try s.page("b/X.md", "[[Nom]]\n")              // va vers b/Nom.md (même dossier)
        try s.page("c/Y.md", "[[nom]]\n")              // ni l'un ni l'autre dans son dossier : a/Nom.md (ordre)
        try s.page("b/Z.md", "[ici](../a/Nom.md)\n")   // chemin explicite : a/Nom.md
        try s.page("a/W.md", "[ici](Nom.md)\n")        // relatif au dossier de la page : a/Nom.md
        try s.page("c/V.md", "[ici](Nom.md)\n")        // c/Nom.md n'existe pas
        #expect(noms(Backlinks.find(to: cible, roots: [s.racine])) == ["W", "Y", "Z"])
    }

    @Test func lienVersSoiMemeIgnore() throws {
        let s = try SpaceDeNotes()
        let cible = try s.page("Cible.md", "Moi : [[Cible]] et [moi](Cible.md) et [titre](#titre)\n")
        #expect(Backlinks.find(to: cible, roots: [s.racine]) == [])
    }

    @Test func codeIgnore() throws {
        let s = try SpaceDeNotes()
        let cible = try s.page("Cible.md")
        try s.page("A.md", "Du code `[[Cible]]` et `[x](Cible.md)`.\n\n```\n[[Cible]]\n[x](Cible.md)\n```\n")
        #expect(Backlinks.find(to: cible, roots: [s.racine]) == [])
    }

    @Test func nameDEnTete() throws {
        let s = try SpaceDeNotes()
        let cible = try s.page("notes/2026-un-long-nom.md", "---\nname: court\n---\n\nTexte\n")
        try s.page("A.md", "Voir [[Court]]\n")
        #expect(noms(Backlinks.find(to: cible, roots: [s.racine])) == ["A"])
        // Un fichier qui porte ce nom l'emporte sur le `name:` (règle de `WikiLinks`).
        try s.page("court.md")
        #expect(Backlinks.find(to: cible, roots: [s.racine]) == [])
    }

    @Test func espacesEtPourcentVingt() throws {
        let s = try SpaceDeNotes()
        let cible = try s.page("Ma cible.md")
        try s.page("A.md", "[x](<Ma cible.md>)\n")
        try s.page("B.md", "[x](Ma%20cible.md#un-titre)\n")
        try s.page("C.md", "[[Ma cible]]\n")
        #expect(noms(Backlinks.find(to: cible, roots: [s.racine])) == ["A", "B", "C"])
    }

    @Test func bornesEtArret() throws {
        let s = try SpaceDeNotes()
        let cible = try s.page("Cible.md")
        for i in 0..<5 { try s.page("p\(i).md", "[[Cible]]\n") }
        #expect(noms(Backlinks.find(to: cible, roots: [s.racine])).count == 5)
        #expect(noms(Backlinks.find(to: cible, roots: [s.racine], limit: 3)).count < 5, "borne du parcours du Space")
        #expect(Backlinks.find(to: cible, roots: [s.racine], shouldStop: { true }) == nil, "arrêté")
        // Arrêt demandé pendant la lecture des pages (après leur liste) : arrêté aussi.
        var appels = 0
        #expect(Backlinks.find(to: cible, roots: [s.racine], shouldStop: { appels += 1; return appels > 1 }) == nil,
                "arrêté pendant la lecture des pages")
        #expect(Backlinks.find(to: cible, roots: []) == [], "hors d'un Space : rien")
    }

    @Test func rienNEstEcrit() throws {
        let s = try SpaceDeNotes()
        let cible = try s.page("Cible.md", "x\n")
        let a = try s.page("A.md", "[[Cible]]\r\n")
        let avant = try Data(contentsOf: a)
        let date = try FileManager.default.attributesOfItem(atPath: a.path)[.modificationDate] as? Date
        _ = Backlinks.find(to: cible, roots: [s.racine])
        #expect(try Data(contentsOf: a) == avant)
        #expect(try FileManager.default.attributesOfItem(atPath: a.path)[.modificationDate] as? Date == date)
    }
}
