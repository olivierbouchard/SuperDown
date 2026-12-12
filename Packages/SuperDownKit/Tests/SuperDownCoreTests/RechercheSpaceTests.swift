import Foundation
import Testing
@testable import SuperDownCore

/// La recherche dans tout le Space (issue #15) : les lignes trouvées dans le texte d'une page, et le parcours des pages.
@Suite struct RechercheSpaceTests {
    func texte(_ r: NSRange, _ s: String) -> String { (s as NSString).substring(with: r) }

    @Test func uneLigneParCorrespondanceAvecSonNumeroEtSonExtrait() {
        let t = "Titre\r\nLe chocolat est bon.\nRien\rDu Chocolat et du chocolat\n"
        let r = SpaceSearch.hits(in: t as NSString, query: "chocolat")
        #expect(r.map(\.line) == [2, 4])
        #expect(r.map(\.excerpt) == ["Le chocolat est bon.", "Du Chocolat et du chocolat"])
        #expect(texte(r[0].highlight, r[0].excerpt) == "chocolat")
        #expect(texte(r[1].range, t) == "Chocolat")
        #expect(r[1].range.location == 36)
    }

    @Test func sansCasseNiAccents() {
        #expect(SpaceSearch.hits(in: "Une Élève attentive", query: "eleve").map(\.line) == [1])
        #expect(SpaceSearch.hits(in: "une eleve", query: "ÉLÈVE").map(\.line) == [1])
        #expect(SpaceSearch.hits(in: "rien", query: "eleve").isEmpty)
    }

    @Test func lEnTeteYamlNEstPasCherche() {
        let t = "---\ntype: projet\n---\nUn projet\n"
        #expect(SpaceSearch.hits(in: t as NSString, query: "projet").map(\.line) == [4])
        // Un `---` plus bas n'est pas un en-tête.
        #expect(SpaceSearch.hits(in: "Texte\n---\nprojet\n---\n", query: "projet").map(\.line) == [3])
        // En-tête jamais fermé : ce n'est pas un en-tête, tout est cherché.
        #expect(SpaceSearch.hits(in: "---\nprojet\n", query: "projet").map(\.line) == [2])
    }

    @Test func lExtraitCommenceAuTexteDeLaLigneEtSeCentreSurLeMot() {
        let r = SpaceSearch.hits(in: "\t   - une tâche", query: "tâche")
        #expect(r.first?.excerpt == "une tâche")
        #expect(texte(r[0].highlight, r[0].excerpt) == "tâche")

        let long = String(repeating: "mot ", count: 50) + "trouvé " + String(repeating: "suite ", count: 40)
        let l = SpaceSearch.hits(in: long as NSString, query: "trouvé")[0]
        #expect(l.excerpt.hasPrefix("…"))
        #expect(l.excerpt.hasSuffix("…"))
        #expect((l.excerpt as NSString).length <= SpaceSearch.excerptLength + 2)
        #expect(texte(l.highlight, l.excerpt) == "trouvé")
        #expect(l.highlight.location <= SpaceSearch.contextBefore + 1)
        #expect(texte(l.range, long) == "trouvé")
    }

    @Test func lExtraitNeCoupePasUnEmoji() {
        let t = String(repeating: "👍", count: 30) + " cible"
        let h = SpaceSearch.hits(in: t as NSString, query: "cible")[0]
        #expect(!h.excerpt.unicodeScalars.contains { $0.value == 0xFFFD })
        #expect(texte(h.highlight, h.excerpt) == "cible")
    }

    @Test func requeteVideOuBlancheNeTrouveRien() {
        #expect(SpaceSearch.hits(in: "abc", query: "").isEmpty)
        #expect(SpaceSearch.normalized("  chocolat \t") == "chocolat")
        #expect(SpaceSearch.normalized("   ").isEmpty)
    }

    // MARK: Les pages

    func dossier(_ fichiers: [String: Data]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-recherche-\(UUID().uuidString)", isDirectory: true)
        for (chemin, data) in fichiers {
            let u = url.appendingPathComponent(chemin)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: u)
        }
        return url
    }

    @Test func lesPagesDuSpaceRangeesSansFichiersCachesNiAutresFichiers() throws {
        let d = try dossier(["b.md": Data(), "a/c.md": Data(), ".cache/x.md": Data(), "image.png": Data(), "z.markdown": Data(),
                             "a/.cachee.md": Data()])
        let e = try dossier(["e.md": Data()])
        defer { try? FileManager.default.removeItem(at: d); try? FileManager.default.removeItem(at: e) }
        #expect(SpaceSearch.pages(in: [d, e]).map(\.lastPathComponent) == ["c.md", "b.md", "z.markdown", "e.md"])
    }

    @Test func laRechercheParcourtLesPagesEtSArreteQuandOnLeDemande() throws {
        let d = try dossier(["1.md": Data("un mot\n".utf8), "2.md": Data("rien\n".utf8), "3.md": Data("deux mot\nmot\n".utf8)])
        defer { try? FileManager.default.removeItem(at: d) }
        let pages = SpaceSearch.pages(in: [d])
        var trouve: [(String, [Int])] = []
        let tronque = SpaceSearch.search("mot", in: pages, shouldStop: { false }) { url, hits in
            trouve.append((url.lastPathComponent, hits.map(\.line)))
        }
        #expect(!tronque)
        #expect(trouve.map(\.0) == ["1.md", "3.md"])
        #expect(trouve.map(\.1) == [[1], [1, 2]])

        // Arrêt demandé après la première page trouvée : la suite n'est ni lue ni rendue.
        var lues: [String] = []
        SpaceSearch.search("mot", in: pages, shouldStop: { !lues.isEmpty }) { url, _ in lues.append(url.lastPathComponent) }
        #expect(lues == ["1.md"])
    }

    @Test func leNombreDeResultatsEstLimite() throws {
        let d = try dossier(["1.md": Data("mot\nmot\n".utf8), "2.md": Data("mot\nmot\n".utf8), "3.md": Data("mot\n".utf8)])
        defer { try? FileManager.default.removeItem(at: d) }
        var total = 0
        var pages = 0
        let tronque = SpaceSearch.search("mot", in: SpaceSearch.pages(in: [d]), limit: 3, shouldStop: { false }) { _, hits in
            total += hits.count
            pages += 1
        }
        #expect(tronque)
        #expect(total == 3)
        #expect(pages == 2)
        // Juste assez : pas tronqué.
        let juste = SpaceSearch.search("mot", in: SpaceSearch.pages(in: [d]), limit: 5, shouldStop: { false }) { _, _ in }
        #expect(!juste)
    }

    /// Les positions sont celles du texte de l'éditeur : sans la marque d'ordre des octets (BOM) du début du fichier.
    @Test func laMarqueBOMNeDecalePasLesPositions() throws {
        let d = try dossier(["p.md": Data([0xEF, 0xBB, 0xBF]) + Data("ab mot\n".utf8), "x.md": Data([0xFF, 0xFE, 0x00, 0x6D])])
        defer { try? FileManager.default.removeItem(at: d) }
        var hits: [SpaceSearch.Hit] = []
        var lues: [String] = []
        SpaceSearch.search("mot", in: SpaceSearch.pages(in: [d]), shouldStop: { false }) { url, h in
            lues.append(url.lastPathComponent)
            hits += h
        }
        #expect(lues == ["p.md"])
        #expect(hits.first?.range == NSRange(location: 3, length: 3))
        #expect(SpaceSearch.readPage(d.appendingPathComponent("p.md")) == "ab mot\n")
        #expect(SpaceSearch.readPage(d.appendingPathComponent("x.md")) == nil)
    }

    /// Les marques markdown de début de ligne (titre, puce, numéro, case à cocher, citation) ne sont pas dans l'extrait ;
    /// le reste de la ligne, gras et liens compris, reste tel quel (décision Q5 à Q10 du 2026-10-31).
    @Test func lExtraitSansLesMarquesDeDebutDeLigne() {
        let cas: [(String, String)] = [
            ("# Titre chocolat", "Titre chocolat"), ("###   Sous chocolat", "Sous chocolat"), ("- chocolat", "chocolat"),
            ("* chocolat", "chocolat"), ("+ chocolat", "chocolat"), ("12. chocolat", "chocolat"), ("3) chocolat", "chocolat"),
            ("- [ ] chocolat", "chocolat"), ("- [x] chocolat", "chocolat"), ("* [X] chocolat", "chocolat"), ("> chocolat", "chocolat"),
            ("  > > - [ ] chocolat", "chocolat"), (">## chocolat", "chocolat"), ("1. [x] **chocolat**", "**chocolat**"),
            ("\t- [lien](chocolat)", "[lien](chocolat)"),
            // Pas des marques : gardées.
            ("#chocolat", "#chocolat"), ("-chocolat", "-chocolat"), ("**chocolat**", "**chocolat**"), ("1.5 chocolat", "1.5 chocolat"),
            ("[ ] chocolat", "[ ] chocolat"), ("####### chocolat", "####### chocolat"),
        ]
        for (ligne, extrait) in cas {
            let h = SpaceSearch.hits(in: ligne as NSString, query: "chocolat")
            #expect(h.first?.excerpt == extrait, "\(ligne)")
            if let h = h.first {
                #expect(texte(h.highlight, h.excerpt) == "chocolat", "\(ligne)")
                #expect(texte(h.range, ligne) == "chocolat", "\(ligne)")
            }
        }
        // Le mot cherché est dans la marque : elle reste.
        #expect(SpaceSearch.hits(in: "1. un", query: "1.").first?.excerpt == "1. un")
        #expect(SpaceSearch.hits(in: "- [x] fait", query: "[x]").first?.excerpt == "[x] fait")
    }

    /// Une page est trouvée aussi par son nom (nom du fichier sans extension, sans casse ni accents) : sans ligne si
    /// seul son nom correspond, une seule fois si son texte correspond aussi. Ordre : celui des chemins, comme le reste.
    @Test func lesPagesSontTrouveesAussiParLeurNom() throws {
        let d = try dossier(["Chocolat noir.md": Data("rien\n".utf8), "Recette.md": Data("du chocolat\n".utf8),
                             "Élève.md": Data("x\n".utf8), "Chocolat.md": Data("chocolat\nchocolat chaud\n".utf8),
                             "Dossier chocolat/Page.md": Data("y\n".utf8)])
        defer { try? FileManager.default.removeItem(at: d) }
        func chercher(_ q: String) -> [String] {
            var out: [String] = []
            SpaceSearch.search(q, in: SpaceSearch.pages(in: [d]), shouldStop: { false }) { url, hits in
                out.append(url.lastPathComponent + (hits.isEmpty ? "" : " " + hits.map { String($0.line) }.joined(separator: ",")))
            }
            return out
        }
        #expect(chercher("chocolat") == ["Chocolat noir.md", "Chocolat.md 1,2", "Recette.md 1"])
        #expect(chercher("ÉLEVE") == ["Élève.md"])
        #expect(chercher(".md").isEmpty)
        #expect(SpaceSearch.nameMatches(URL(fileURLWithPath: "/a/Élève.markdown"), query: "eleve"))
    }

    /// Une page trouvée seulement par son nom compte pour un résultat dans la limite.
    @Test func unePageTrouveeParSonNomCompteDansLaLimite() throws {
        let d = try dossier(["mot 1.md": Data(), "mot 2.md": Data(), "mot 3.md": Data()])
        defer { try? FileManager.default.removeItem(at: d) }
        var pages: [String] = []
        let tronque = SpaceSearch.search("mot", in: SpaceSearch.pages(in: [d]), limit: 2, shouldStop: { false }) { url, _ in
            pages.append(url.lastPathComponent)
        }
        #expect(tronque)
        #expect(pages == ["mot 1.md", "mot 2.md"])
    }
    // MARK: Gros Space (2026-12-08, « la recherche ne marche pas sur mon deuxième Space »)

    /// Un Space de code (≈ 1,5 million d'éléments) : la recherche listait toutes les pages avant d'en lire une, donc
    /// rien ne s'affichait pendant tout le parcours (23 s sur le Mac mini). Les pages sont désormais lues au fil du
    /// parcours : la première trouvée est rendue avant que les dossiers suivants soient lus. Preuve : une page écrite
    /// dans un dossier suivant au moment où la première est rendue est trouvée elle aussi.
    @Test func lesPagesSontLuesAuFilDuParcoursEtNonApresLui() throws {
        let d = try dossier(["a.md": Data("un mot\n".utf8), "b/autre.md": Data("rien\n".utf8)])
        defer { try? FileManager.default.removeItem(at: d) }
        var trouve: [String] = []
        SpaceSearch.search("mot", under: [d], shouldStop: { false }) { url, _ in
            trouve.append(SpaceConfigTestPath.relative(url, d))
            if trouve.count == 1 { try? Data("le mot\n".utf8).write(to: d.appendingPathComponent("b/nouvelle.md")) }
        }
        #expect(trouve == ["a.md", "b/nouvelle.md"])
    }

    /// Lues au fil du parcours, les pages gardent l'ordre de `pages(in:)` (rangées par leur chemin, dossier par dossier),
    /// sans fichiers cachés, dossiers cachés, paquets ni autres fichiers ; un lien vers un dossier n'est pas suivi.
    @Test func lOrdreDesPagesLuesAuFilDuParcoursEstCeluiDeLaListe() throws {
        let d = try dossier(["b.md": Data("mot".utf8), "a/c.md": Data("mot".utf8), ".cache/x.md": Data("mot".utf8),
                             "image.png": Data("mot".utf8), "z.markdown": Data("mot".utf8), "a/.cachee.md": Data("mot".utf8),
                             "Projet.md": Data("mot".utf8), "Projet/Tâche.md": Data("mot".utf8), "a/b/d 10.md": Data("mot".utf8),
                             "a/b/d 9.md": Data("mot".utf8), "Paquet.bundle/Contents/p.md": Data("mot".utf8)])
        let e = try dossier(["e.md": Data("mot".utf8)])
        defer { try? FileManager.default.removeItem(at: d); try? FileManager.default.removeItem(at: e) }
        try FileManager.default.createSymbolicLink(at: d.appendingPathComponent("lien"), withDestinationURL: d.appendingPathComponent("a"))
        var lues: [String] = []
        SpaceSearch.search("mot", under: [d, e], shouldStop: { false }) { url, _ in lues.append(url.path) }
        #expect(lues == SpaceSearch.pages(in: [d, e]).map(\.path))
        #expect(lues.count == 8)
    }

    /// `shouldStop` arrête aussi le parcours des dossiers, pas seulement la lecture des pages.
    @Test func lArretCoupeAussiLeParcours() throws {
        var fichiers: [String: Data] = ["a.md": Data("mot".utf8), "c.md": Data("mot".utf8)]
        for i in 0..<2000 { fichiers["b/\(i).txt"] = Data() }
        let d = try dossier(fichiers)
        defer { try? FileManager.default.removeItem(at: d) }
        var demandes = 0
        var trouve = 0
        SpaceSearch.search("mot", under: [d], shouldStop: { demandes += 1; return trouve > 0 }) { _, _ in trouve += 1 }
        #expect(trouve == 1)
        #expect(demandes < 10)
    }
}

extension RechercheSpaceTests {
    /// La limite de résultats vaut pour tout le parcours, pas page par page.
    @Test func laLimiteVautPourToutLeParcours() throws {
        let d = try dossier(["1.md": Data("mot\nmot\n".utf8), "2.md": Data("mot\n".utf8), "3.md": Data("mot\nmot\n".utf8),
                             "4.md": Data("mot\n".utf8)])
        defer { try? FileManager.default.removeItem(at: d) }
        var trouve: [(String, Int)] = []
        let tronque = SpaceSearch.search("mot", under: [d], limit: 4, shouldStop: { false }) { url, hits in
            trouve.append((url.lastPathComponent, hits.count))
        }
        #expect(tronque)
        #expect(trouve.map(\.0) == ["1.md", "2.md", "3.md"])
        #expect(trouve.map(\.1) == [2, 1, 1])
        // Exactement à la limite : rien de coupé.
        #expect(!SpaceSearch.search("mot", under: [d], limit: 6, shouldStop: { false }) { _, _ in })
    }
}

enum SpaceConfigTestPath {
    static func relative(_ url: URL, _ root: URL) -> String {
        String(url.resolvingSymlinksInPath().path.dropFirst(root.resolvingSymlinksInPath().path.count + 1))
    }
}
