import Foundation
import Testing
@testable import SuperDownCore

/// Les liens mis à jour quand une page ou un dossier est renommé ou déplacé dans un Space (Q152, 2/11) : seuls les
/// liens qui menaient vraiment à la page déplacée changent, dans leur forme d'origine ; le reste du texte reste
/// identique octet pour octet.
@Suite struct MiseAJourLiensTests {
    /// Fait le renommage (ou le déplacement) pour de vrai, puis rend le texte de chaque page tel que la mise à jour
    /// l'écrirait (seulement les pages changées, par chemin relatif à la racine).
    func apres(_ s: SpaceDeNotes, _ action: () throws -> (LibraryNode, LibraryNode)) throws -> [String: String] {
        let (avant, apres) = try action()
        let moves = PageMoves(from: avant, to: apres)
        let maj = try #require(LinkUpdates.prepare(roots: [s.racine], moves: moves))
        var out: [String: String] = [:]
        for page in maj.pages {
            let texte = try String(contentsOf: page, encoding: .utf8)
            guard maj.mightConcern(texte, page: page) else { continue }
            let changes = maj.changes(in: texte, page: page)
            guard !changes.isEmpty else { continue }
            let rel = String(page.standardizedFileURL.path.dropFirst(s.racine.standardizedFileURL.path.count + 1))
            out[rel] = LinkUpdates.applying(changes, to: texte)
        }
        return out
    }

    func renommer(_ s: SpaceDeNotes, _ chemin: String, _ titre: String) throws -> [String: String] {
        try apres(s) {
            let node = try #require(Library.node(for: s.racine.appendingPathComponent(chemin)))
            return (node, try LibraryOperations.rename(node, to: titre))
        }
    }

    func deplacer(_ s: SpaceDeNotes, _ chemin: String, dans dossier: String) throws -> [String: String] {
        try apres(s) {
            let node = try #require(Library.node(for: s.racine.appendingPathComponent(chemin)))
            let dest = dossier.isEmpty ? s.racine : s.racine.appendingPathComponent(dossier, isDirectory: true)
            return (node, try LibraryOperations.move(node, into: dest))
        }
    }

    @Test func liensWikiFormeGardee() throws {
        let s = try SpaceDeNotes()
        try s.page("Cible.md", "# Cible\n\n## Titre\n")
        try s.page("A.md", "# A\r\n\r\nVoir [[Cible]], [[cible|un alias]] et [[CIBLE#Titre]].\r\nPuis [[ Cible ]] fin.\r\n")
        let r = try renommer(s, "Cible.md", "Nouvelle")
        #expect(r["A.md"] == "# A\r\n\r\nVoir [[Nouvelle]], [[Nouvelle|un alias]] et [[Nouvelle#Titre]].\r\nPuis [[ Nouvelle ]] fin.\r\n",
                "alias, titre, espaces et fins de ligne gardés")
        #expect(r.count == 1)
    }

    @Test func liensRelatifsFormeGardee() throws {
        let s = try SpaceDeNotes()
        try s.page("Cible.md", "# Cible\n")
        try s.page("A.md", "[a](Cible.md) [b](./Cible.md#titre \"Un titre\") [c](<Cible.md>)\n")
        try s.page("dossier/B.md", "Voir [d](../Cible.md#mon-titre).\n")
        let r = try renommer(s, "Cible.md", "Nouvelle page")
        #expect(r["A.md"] == "[a](Nouvelle%20page.md) [b](./Nouvelle%20page.md#titre \"Un titre\") [c](<Nouvelle page.md>)\n",
                "un espace : %20 hors des chevrons, tel quel dedans ; ./, ancre et titre gardés")
        #expect(r["dossier/B.md"] == "Voir [d](../Nouvelle%20page.md#mon-titre).\n")
    }

    @Test func pourcentEtChevronsGardes() throws {
        let s = try SpaceDeNotes()
        try s.page("Ma cible.md")
        try s.page("A.md", "[a](Ma%20cible.md) et [b](<Ma cible.md>)\n")
        let r = try renommer(s, "Ma cible.md", "Ta cible (2)")
        #expect(r["A.md"] == "[a](Ta%20cible%20%282%29.md) et [b](<Ta cible (2).md>)\n")
    }

    @Test func codeEtImagesJamaisReecrits() throws {
        let s = try SpaceDeNotes()
        try s.page("Cible.md")
        let texte = "Du code `[[Cible]]` et `[x](Cible.md)`.\n\n```\n[[Cible]] [y](Cible.md)\n```\n\n![image](Cible.md)\n\n    [[Cible]] indenté\n"
        try s.page("A.md", texte)
        let r = try renommer(s, "Cible.md", "Autre")
        #expect(r["A.md"] == nil, "rien à changer : code, bloc de code et image")
    }

    @Test func liensSansRapportPasTouches() throws {
        let s = try SpaceDeNotes()
        try s.page("Cible.md")
        try s.page("Autre.md")
        try s.page("A.md", "[[Inconnue]] [[Autre]] [w](https://example.com/Cible.md) [m](mailto:a@b.c) [x](Autre.md) [y](#cible)\n")
        let r = try renommer(s, "Cible.md", "Nouvelle")
        #expect(r.isEmpty)
    }

    @Test func memeNomDansDeuxDossiers() throws {
        let s = try SpaceDeNotes()
        try s.page("a/Note.md")
        try s.page("b/Note.md")
        try s.page("a/P.md", "[[Note]] [n](Note.md)\n")
        try s.page("b/Q.md", "[[Note]] [n](Note.md) [m](../a/Note.md)\n")
        let r = try renommer(s, "a/Note.md", "Idee")
        #expect(r["a/P.md"] == "[[Idee]] [n](Idee.md)\n", "la page la plus proche était a/Note")
        #expect(r["b/Q.md"] == "[[Note]] [n](Note.md) [m](../a/Idee.md)\n", "[[Note]] menait à b/Note : pas touché")
    }

    @Test func nomPrisPlusPresDonneUnChemin() throws {
        let s = try SpaceDeNotes()
        try s.page("a/X.md")
        try s.page("b/Note.md")
        try s.page("b/Q.md", "Voir [[X]].\n")
        let r = try renommer(s, "a/X.md", "Note")
        #expect(r["b/Q.md"] == "Voir [[a/Note]].\n", "[[Note]] mènerait à b/Note : le chemin le plus court qui mène à la page")
        #expect(WikiLinks.find("a/Note", page: s.racine.appendingPathComponent("b/Q.md"), roots: [s.racine])?.lastPathComponent == "Note.md")
    }

    @Test func nameDEnTeteToujoursValidePasTouche() throws {
        let s = try SpaceDeNotes()
        try s.page("Cible.md", "---\nname: alias-cible\n---\n\nTexte\n")
        try s.page("A.md", "[[alias-cible]] et [[Cible]]\n")
        let r = try renommer(s, "Cible.md", "Autre")
        #expect(r["A.md"] == "[[alias-cible]] et [[Autre]]\n", "le name: mène toujours à la page : pas touché")
    }

    @Test func pageDeplaceeLiensSortantsRecalcules() throws {
        let s = try SpaceDeNotes()
        try s.page("A.md", "[x](dossier/B.md) [y](C.md#t) [[B]] [z](https://example.com/C.md)\n")
        try s.page("dossier/B.md", "[a](../A.md) [[A]]\n")
        try s.page("C.md", "[a](A.md)\n")
        let r = try deplacer(s, "A.md", dans: "dossier")
        #expect(r["dossier/A.md"] == "[x](B.md) [y](../C.md#t) [[B]] [z](https://example.com/C.md)\n")
        #expect(r["dossier/B.md"] == "[a](A.md) [[A]]\n")
        #expect(r["C.md"] == "[a](dossier/A.md)\n")
        #expect(r.count == 3)
    }

    @Test func pageDeplaceeGardeLaCibleDeSesLiensWiki() throws {
        let s = try SpaceDeNotes()
        try s.page("a/Note.md")
        try s.page("b/Note.md")
        try s.page("a/P.md", "Voir [[Note]] et [[Autre]].\n")
        try s.page("Autre.md")
        let r = try deplacer(s, "a/P.md", dans: "b")
        #expect(r["b/P.md"] == "Voir [[a/Note]] et [[Autre]].\n", "[[Note]] menait à a/Note ; depuis b, il mènerait à b/Note")
    }

    @Test func dossierRenomme() throws {
        let s = try SpaceDeNotes()
        try s.page("Projets/P.md", "[r](../R.md) [q](Q.md)\n")
        try s.page("Projets/Q.md")
        try s.page("R.md", "[p](Projets/P.md) [[Projets/P]] [[P]] [[projets/p|alias]]\n")
        let r = try renommer(s, "Projets", "Travaux")
        #expect(r["R.md"] == "[p](Travaux/P.md) [[Travaux/P]] [[P]] [[Travaux/P|alias]]\n")
        #expect(r["Travaux/P.md"] == nil, "ses liens relatifs mènent toujours au même endroit")
    }

    @Test func dossierDeplace() throws {
        let s = try SpaceDeNotes()
        try s.page("Projets/P.md", "[r](../R.md)\n")
        try FileManager.default.createDirectory(at: s.racine.appendingPathComponent("Archives"), withIntermediateDirectories: true)
        try s.page("R.md", "[p](Projets/P.md)\n")
        let r = try deplacer(s, "Projets", dans: "Archives")
        #expect(r["R.md"] == "[p](Archives/Projets/P.md)\n")
        #expect(r["Archives/Projets/P.md"] == "[r](../../R.md)\n")
    }

    @Test func pageAvecSousPages() throws {
        let s = try SpaceDeNotes()
        try s.page("A.md", "[s](A/S.md) [[S]]\n")
        try s.page("A/S.md", "[parent](../A.md)\n")
        try s.page("R.md", "[s](A/S.md) [a](A.md)\n")
        let r = try renommer(s, "A.md", "B")
        #expect(r["B.md"] == "[s](B/S.md) [[S]]\n")
        #expect(r["B/S.md"] == "[parent](../B.md)\n")
        #expect(r["R.md"] == "[s](B/S.md) [a](B.md)\n")
    }

    @Test func casseSeule() throws {
        let s = try SpaceDeNotes()
        try s.page("cible.md")
        try s.page("A.md", "[[cible]] [t](cible.md)\n")
        let r = try renommer(s, "cible.md", "Cible")
        #expect(r["A.md"] == "[[Cible]] [t](Cible.md)\n")
    }

    @Test func lienEcritDansUneAutreCasse() throws {
        let s = try SpaceDeNotes()
        let sensible = try s.racine.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames
        try #require(sensible == false, "le dossier temporaire est sur un volume insensible à la casse (APFS d'office)")
        try s.page("Cible.md")
        try s.page("A.md", "[t](cible.md)\n")
        let r = try deplacer(s, "A.md", dans: "d")
        #expect(r["d/A.md"] == "[t](../Cible.md)\n", "cible.md menait à Cible.md sur ce volume")
    }

    @Test func renommerPuisRevenirRendLeTexteDOrigine() throws {
        let s = try SpaceDeNotes()
        try s.page("Cible.md")
        let origine = "# A\r\n\r\n[[Cible|alias]] [a](<Cible.md#x>) [b](./Cible.md) [c](Cible.md)\r\n"
        let a = try s.page("A.md", origine)
        let aller = try renommer(s, "Cible.md", "Nouvelle page")
        try Data(try #require(aller["A.md"]).utf8).write(to: a)
        #expect(try String(contentsOf: a, encoding: .utf8) == "# A\r\n\r\n[[Nouvelle page|alias]] [a](<Nouvelle page.md#x>) [b](./Nouvelle%20page.md) [c](Nouvelle%20page.md)\r\n")
        let retour = try renommer(s, "Nouvelle page.md", "Cible")
        #expect(retour["A.md"] == origine, "identique octet pour octet")
    }

    @Test func horsDuSpaceRien() throws {
        let s = try SpaceDeNotes()
        let ailleurs = try SpaceDeNotes()
        try s.page("Cible.md")
        let dehors = try ailleurs.page("Dehors.md", "[[Cible]]\n")
        let node = try #require(Library.node(for: s.racine.appendingPathComponent("Cible.md")))
        let new = try LibraryOperations.rename(node, to: "Autre")
        let maj = try #require(LinkUpdates.prepare(roots: [s.racine], moves: PageMoves(from: node, to: new)))
        #expect(maj.changes(in: "[[Cible]]\n", page: dehors).isEmpty, "une page hors du Space n'est jamais touchée")
        #expect(!maj.pages.contains { $0.lastPathComponent == "Dehors.md" })
    }

    @Test func filtreRapide() throws {
        let s = try SpaceDeNotes()
        try s.page("Cible.md")
        let node = try #require(Library.node(for: s.racine.appendingPathComponent("Cible.md")))
        let new = try LibraryOperations.rename(node, to: "Autre")
        let maj = try #require(LinkUpdates.prepare(roots: [s.racine], moves: PageMoves(from: node, to: new)))
        let page = s.racine.appendingPathComponent("A.md")
        #expect(!maj.mightConcern("Rien à voir.\n", page: page))
        #expect(maj.mightConcern("Voir [[cible]].\n", page: page))
        #expect(maj.mightConcern("Peu importe", page: new.file!), "la page déplacée est toujours lue")
    }

    @Test func borneEtArret() throws {
        let s = try SpaceDeNotes()
        for i in 0..<20 { try s.page("p\(i).md") }
        let node = try #require(Library.node(for: s.racine.appendingPathComponent("p0.md")))
        let new = try LibraryOperations.rename(node, to: "q0")
        #expect(LinkUpdates.prepare(roots: [s.racine], moves: PageMoves(from: node, to: new), shouldStop: { true }) == nil)
        let borne = try #require(LinkUpdates.prepare(roots: [s.racine], moves: PageMoves(from: node, to: new), limit: 5))
        #expect(borne.pages.count <= 5)
    }

    @Test func correspondanceDesChemins() throws {
        let racine = URL(fileURLWithPath: "/espace")
        let m = PageMoves(file: (racine.appendingPathComponent("A.md"), racine.appendingPathComponent("d/B.md")),
                          folder: (racine.appendingPathComponent("A"), racine.appendingPathComponent("d/B")))
        #expect(m.newURL(forOld: racine.appendingPathComponent("A.md"))?.path == "/espace/d/B.md")
        #expect(m.newURL(forOld: racine.appendingPathComponent("A/x/S.md"))?.path == "/espace/d/B/x/S.md")
        #expect(m.newURL(forOld: racine.appendingPathComponent("AB/S.md")) == nil, "un autre dossier qui commence pareil")
        #expect(m.oldURL(forNew: racine.appendingPathComponent("d/B/S.md"))?.path == "/espace/A/S.md")
        #expect(m.oldURL(forNew: racine.appendingPathComponent("C.md")) == nil)
    }
}

/// `[[dossier/nom]]` : le nom de la page précédé d'une partie de son chemin (comme Obsidian), même règle de la page la
/// plus proche.
@Suite struct LiensWikiCheminTests {
    @Test func cheminPartiel() throws {
        let s = try SpaceDeNotes()
        let a = try s.page("a/Note.md")
        let b = try s.page("x/b/Note.md")
        let depuis = s.racine.appendingPathComponent("x/b/P.md")
        #expect(WikiLinks.find("a/Note", page: depuis, roots: [s.racine])?.standardizedFileURL == a.standardizedFileURL)
        #expect(WikiLinks.find("B/note", page: nil, roots: [s.racine])?.standardizedFileURL == b.standardizedFileURL, "sans casse")
        #expect(WikiLinks.find("x/b/Note", page: nil, roots: [s.racine])?.standardizedFileURL == b.standardizedFileURL)
        #expect(WikiLinks.find("c/Note", page: nil, roots: [s.racine]) == nil)
        #expect(WikiLinks.find("Note", page: depuis, roots: [s.racine])?.standardizedFileURL == b.standardizedFileURL)
    }

    @Test func liensEntrantsParChemin() throws {
        let s = try SpaceDeNotes()
        let a = try s.page("a/Note.md")
        try s.page("x/b/Note.md")
        try s.page("x/b/P.md", "Voir [[a/Note]].\n")
        try s.page("x/b/Q.md", "Voir [[Note]].\n")
        #expect(Backlinks.find(to: a, roots: [s.racine])?.map(\.page.lastPathComponent) == ["P.md"],
                "[[a/Note]] mène à a/Note même depuis x/b ; [[Note]] mène à x/b/Note")
    }
}
