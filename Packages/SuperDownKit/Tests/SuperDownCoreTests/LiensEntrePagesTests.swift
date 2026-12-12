import Foundation
import Testing
@testable import SuperDownCore

/// Liens entre pages (audit MD-7, Q109) : liens markdown relatifs (`[texte](autre.md)`, `#titre`), et la liste de
/// choix qui s'ouvre à `[[`. Faux disque pour `LinkPolicy` ; vrai dossier temporaire pour la liste.
@Suite("LiensEntrePagesTests")
struct LiensEntrePagesTests {
    let space = URL(fileURLWithPath: "/Espace")
    var page: URL { space.appendingPathComponent("Notes/page.md") }

    func disque(_ fichiers: Set<String>) -> LinkFileSystem {
        LinkFileSystem { url in
            LinkFileFacts(resolved: url, exists: fichiers.contains(url.path), isDirectory: false, isExecutable: false)
        }
    }

    func decide(_ link: String, _ fichiers: Set<String>) -> LinkAction {
        LinkPolicy.action(for: link, page: page, spaceRoots: [space], fileSystem: disque(fichiers))
    }

    // MARK: Chemins relatifs

    @Test func cheminsRelatifsResolusDepuisLeDossierDeLaPage() {
        let f: Set = ["/Espace/Notes/autre.md", "/Espace/Notes/dossier/page.md", "/Espace/page.md",
                      "/Espace/Notes/nom avec espaces.md"]
        #expect(decide("autre.md", f) == .openPage(URL(fileURLWithPath: "/Espace/Notes/autre.md")))
        #expect(decide("./autre.md", f) == .openPage(URL(fileURLWithPath: "/Espace/Notes/autre.md")))
        #expect(decide("dossier/page.md", f) == .openPage(URL(fileURLWithPath: "/Espace/Notes/dossier/page.md")))
        #expect(decide("../page.md#titre", f) == .openPage(URL(fileURLWithPath: "/Espace/page.md")))
        // `<nom avec espaces.md>` : l'analyseur rend la destination sans les chevrons.
        #expect(decide("nom avec espaces.md", f) == .openPage(URL(fileURLWithPath: "/Espace/Notes/nom avec espaces.md")))
        #expect(decide("nom%20avec%20espaces.md", f) == .openPage(URL(fileURLWithPath: "/Espace/Notes/nom avec espaces.md")))
    }

    @Test func destinationEntreChevronsLueSansLesChevrons() {
        let a = analyse("[t](<nom avec espaces.md>) [u](a%20b.md \"Titre\")")
        let liens = a.spans.compactMap { if case .link(let d) = $0.style { d } else { nil } }
        #expect(liens == ["nom avec espaces.md", "a%20b.md"])
    }

    @Test func sortieDuSpaceJamaisOuverteCommePage() {
        let f: Set = ["/dehors.md", "/Espace2/page.md"]
        // Hors du Space : la règle existante (demander), jamais `openPage`.
        #expect(decide("../../dehors.md", f) == .confirm(URL(fileURLWithPath: "/dehors.md")))
        #expect(decide("..%2F..%2Fdehors.md", f) == .confirm(URL(fileURLWithPath: "/dehors.md")))
        #expect(decide("../../Espace2/page.md", f) == .confirm(URL(fileURLWithPath: "/Espace2/page.md")))
        #expect(PageLinks.spacePage(for: "../../dehors.md", page: page, spaceRoots: [space]) == nil)
        #expect(PageLinks.spacePage(for: "..%2F..%2Fdehors.md", page: page, spaceRoots: [space]) == nil)
    }

    @Test func cibleDUnLienDePageSansLireLeDisque() {
        func cible(_ l: String) -> String? { PageLinks.spacePage(for: l, page: page, spaceRoots: [space])?.path }
        #expect(cible("autre.md") == "/Espace/Notes/autre.md")
        #expect(cible("../page.markdown#x") == "/Espace/page.markdown")
        #expect(cible("nom%20avec%20espaces.md") == "/Espace/Notes/nom avec espaces.md")
        #expect(cible("file:///Espace/a.md") == "/Espace/a.md")
        // Pas une page du Space : web, autre fichier, ancre seule, page hors Space, document jamais enregistré.
        #expect(cible("https://example.com/a.md") == nil)
        #expect(cible("rapport.pdf") == nil)
        #expect(cible("#titre") == nil)
        #expect(cible("/Ailleurs/a.md") == nil)
        #expect(PageLinks.spacePage(for: "autre.md", page: nil, spaceRoots: [space]) == nil)
        #expect(PageLinks.spacePage(for: "autre.md", page: page, spaceRoots: []) == nil)
    }

    // MARK: #titre

    @Test func ancreLueEtDecodee() {
        #expect(PageLinks.anchor(of: "../page.md#titre") == "titre")
        #expect(PageLinks.anchor(of: "page.md#Mon%20titre") == "Mon titre")
        #expect(PageLinks.anchor(of: "#plus-bas") == "plus-bas")
        #expect(PageLinks.anchor(of: "page.md") == nil)
        #expect(PageLinks.anchor(of: "page.md#") == nil)
        #expect(PageLinks.anchor(of: "https://example.com/#x") == nil, "le web garde son ancre")
    }

    @Test func titreTrouveParSonAncreGitHubOuSonTexte() {
        let texte = "# Intro\n\nTexte\n\n## Mon **beau** titre\n\n## Été 2026 !\n\n## Intro\n"
        let a = analyse(texte)
        let ns = texte as NSString
        func ligne(_ f: String) -> String? {
            HeadingAnchors.location(of: f, in: a).map { ns.substring(with: ns.lineRange(for: NSRange(location: $0, length: 0))) }
        }
        #expect(ligne("intro") == "# Intro\n")
        #expect(ligne("mon-beau-titre") == "## Mon **beau** titre\n")
        #expect(ligne("Mon beau titre") == "## Mon **beau** titre\n", "à la façon d'Obsidian : le texte du titre")
        #expect(ligne("été-2026-") == "## Été 2026 !\n")
        #expect(ligne("intro-1") == "## Intro\n", "deuxième titre du même nom, comme GitHub")
        #expect(ligne("absent") == nil)
        // La place rendue est le début du texte du titre (après `## `).
        #expect(HeadingAnchors.location(of: "intro", in: a) == 2)
    }

    @Test func titresDeLaPageSeulementPasLeCode() {
        let a = analyse("```\n# pas un titre\n```\n\n# Vrai\n")
        #expect(HeadingAnchors.location(of: "pas-un-titre", in: a) == nil)
        #expect(HeadingAnchors.location(of: "vrai", in: a) != nil)
    }

    // MARK: Liste de choix `[[`

    /// Un Space temporaire : `A.md`, `Projet.md`, `notes/Projet.md`, `notes/Réunion du lundi.md`, `notes/C#.md`,
    /// `.cache/cache.md` (caché) et `image.png`.
    struct Dossier {
        let racine: URL
        init() throws {
            racine = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-choix-\(UUID().uuidString)")
            let fm = FileManager.default
            try fm.createDirectory(at: racine.appendingPathComponent("notes"), withIntermediateDirectories: true)
            try fm.createDirectory(at: racine.appendingPathComponent(".cache"), withIntermediateDirectories: true)
            for f in ["A.md", "Projet.md", "notes/Projet.md", "notes/Réunion du lundi.md", "notes/C#.md", ".cache/cache.md", "image.png"] {
                try Data("x\n".utf8).write(to: racine.appendingPathComponent(f))
            }
        }
    }

    @Test func listeDesPagesDuSpaceUneParNom() throws {
        let d = try Dossier()
        let depuis = d.racine.appendingPathComponent("notes/Ici.md")
        let choix = try #require(PagePicker.list(roots: [d.racine], page: depuis, shouldStop: { false }))
        #expect(choix.map(\.name) == ["A", "Projet", "Réunion du lundi"], "triés, cachés et `C#` (impossible en [[…]]) écartés")
        // Même nom dans deux dossiers : celle que `[[Projet]]` ouvrira (règle de WikiLinks : le dossier de la page).
        let projet = try #require(choix.first { $0.name == "Projet" })
        #expect(projet.url.standardizedFileURL == d.racine.appendingPathComponent("notes/Projet.md").standardizedFileURL)
        #expect(projet.url.standardizedFileURL == WikiLinks.find("Projet", page: depuis, roots: [d.racine])?.standardizedFileURL)
        #expect(projet.folder == "notes")
        #expect(choix.first { $0.name == "A" }?.folder == "")
    }

    @Test func listeBorneeEtArretable() throws {
        let d = try Dossier()
        #expect(PagePicker.list(roots: [d.racine], page: nil, limit: 1, shouldStop: { false })?.count ?? 0 <= 1)
        #expect(PagePicker.list(roots: [d.racine], page: nil, shouldStop: { true }) == nil)
    }

    func choix(_ noms: [String]) -> [PageChoice] {
        noms.map { PageChoice(name: $0, url: URL(fileURLWithPath: "/E/\($0).md"), folder: "") }
    }

    @Test func filtreSansCasseNiAccentsDebutDAbord() {
        let c = choix(["Budget", "Livre", "Projet réseau", "Réunion du lundi", "Rue"])
        #expect(PagePicker.filter("", c).map(\.name) == ["Budget", "Livre", "Projet réseau", "Réunion du lundi", "Rue"])
        #expect(PagePicker.filter("re", c).map(\.name) == ["Réunion du lundi", "Projet réseau", "Livre"],
                "début du nom, puis début d'un mot, puis ailleurs")
        #expect(PagePicker.filter("REU", c).map(\.name) == ["Réunion du lundi"])
        #expect(PagePicker.filter("lundi", c).map(\.name) == ["Réunion du lundi"])
        #expect(PagePicker.filter("zzz", c).isEmpty)
    }

    @Test func filtreBorne() {
        let c = choix((0..<500).map { "Page \($0)" })
        #expect(PagePicker.filter("page", c).count == PagePicker.maxShown)
    }

    @Test func texteTapeApresLesCrochets() {
        let t = "Voir [[Réu" as NSString
        #expect(PagePicker.query(in: t, open: 5, caret: t.length) == "Réu")
        #expect(PagePicker.query(in: t, open: 5, caret: 7) == "")
        #expect(PagePicker.query(in: t, open: 5, caret: 6) == nil, "curseur avant la fin de [[")
        #expect(PagePicker.query(in: "Voir [x" as NSString, open: 5, caret: 7) == nil, "plus de [[")
        for fin in ["]", "|", "#", "[", "\n"] {
            let s = ("[[a" + fin + "b") as NSString
            #expect(PagePicker.query(in: s, open: 0, caret: s.length) == nil, "\(fin.debugDescription) ferme la liste")
        }
    }

    @Test func ouvertureSeulementAprèsDeuxCrochets() {
        #expect(PagePicker.opensList(in: "Voir [[" as NSString, caret: 7) == 5)
        #expect(PagePicker.opensList(in: "[[" as NSString, caret: 2) == 0)
        #expect(PagePicker.opensList(in: "Voir [" as NSString, caret: 6) == nil)
        #expect(PagePicker.opensList(in: "[[[" as NSString, caret: 3) == nil, "trois crochets : pas un lien")
        #expect(PagePicker.opensList(in: "![[" as NSString, caret: 3) == nil, "image `![[…]]` : pas de liste")
        #expect(PagePicker.opensList(in: "\\[[" as NSString, caret: 3) == nil, "crochet protégé")
    }

    @Test func textInsere() {
        #expect(PagePicker.insertion("Réunion du lundi") == "[[Réunion du lundi]]")
    }
}
