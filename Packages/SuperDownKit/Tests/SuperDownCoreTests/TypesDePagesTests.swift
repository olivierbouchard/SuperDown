import Foundation
import Testing
@testable import SuperDownCore

/// Issue #15, fonction 3 : le type d'une page (`type`, ou `metadata.type`) et sa `description`, lus dans l'en-tête
/// YAML ; le parcours d'un Space qui donne la liste des types et les lignes cachées par le filtre.
@Suite struct TypesDePagesLireTests {
    @Test func typeDePremierNiveau() {
        #expect(PageHeader.pageType(inHeader: "---\ntitle: A\ntype: Projet\n---\n") == "Projet")
        #expect(PageHeader.pageType(inHeader: "---\ntype: \"Note de lecture\"  # commentaire\n---\n") == "Note de lecture")
        #expect(PageHeader.pageType(inHeader: "---\ntype: 'l''idée'\n---\n") == "l'idée")
    }

    @Test func typeDansMetadata() {
        #expect(PageHeader.pageType(inHeader: "---\nmetadata:\n  type: Personne\n  name: Ada\n---\n") == "Personne")
        #expect(PageHeader.pageType(inHeader: "---\nmetadata:\n\tauthor: X\n\ttype: Livre\n---\n") == "Livre")
        // Une ligne vide ou un commentaire dans le bloc ne le ferment pas.
        #expect(PageHeader.pageType(inHeader: "---\nmetadata:\n  a: 1\n\n  # note\n  type: Lieu\n---\n") == "Lieu")
    }

    @Test func typeDePremierNiveauPasseAvantMetadata() {
        #expect(PageHeader.pageType(inHeader: "---\nmetadata:\n  type: B\ntype: A\n---\n") == "A")
    }

    @Test func metadataTypeSeulementAuBonNiveau() {
        // Plus profond que les clés de `metadata` : ce n'est pas `metadata.type`.
        #expect(PageHeader.pageType(inHeader: "---\nmetadata:\n  extra:\n    type: X\n---\n") == nil)
        // Après la fin du bloc `metadata` (ligne non indentée) : une autre clé.
        #expect(PageHeader.pageType(inHeader: "---\nmetadata:\n  a: 1\nautre:\n  type: X\n---\n") == nil)
        // `type` d'un autre dictionnaire.
        #expect(PageHeader.pageType(inHeader: "---\nauteur:\n  type: humain\n---\n") == nil)
        // `metadata` en ligne : pas lu (pas simple).
        #expect(PageHeader.pageType(inHeader: "---\nmetadata: {type: X}\n---\n") == nil)
        // `metadata` vide puis une clé de premier niveau.
        #expect(PageHeader.pageType(inHeader: "---\nmetadata:\ntype2: X\n---\n") == nil)
    }

    @Test func typeAbsentVideOuPasSimple() {
        #expect(PageHeader.pageType(inHeader: "# Titre\ntype: X") == nil, "sans en-tête")
        #expect(PageHeader.pageType(inHeader: "---\ntype:\n---\n") == nil, "vide")
        #expect(PageHeader.pageType(inHeader: "---\ntype: \"\"\n---\n") == nil, "vide entre guillemets")
        #expect(PageHeader.pageType(inHeader: "---\ntype: [a, b]\n---\n") == nil, "liste")
        #expect(PageHeader.pageType(inHeader: "---\ntypes: X\n---\n") == nil, "autre clé")
        #expect(PageHeader.pageType(inHeader: "---\n  type: X\n---\n") == nil, "en retrait sans parent")
        #expect(PageHeader.pageType(inHeader: "---\ntitle: A\n---\ntype: X\n") == nil, "dans le corps")
    }

    @Test func description() {
        #expect(PageHeader.pageDescription(inHeader: "---\ndescription: Une page sur les chats\n---\n") == "Une page sur les chats")
        #expect(PageHeader.pageDescription(inHeader: "---\ndescription: \"Deux\\nlignes\"\n---\n") == "Deux\nlignes")
        #expect(PageHeader.pageDescription(inHeader: "---\ndescription: |\n  bloc\n---\n") == nil, "bloc : pas lu")
        // Comme `type` : sous `metadata:` aussi (forme du Space d'essai de l'issue #15, page Plan), le premier niveau d'abord.
        #expect(PageHeader.pageDescription(inHeader: "---\nname: Plan\nmetadata:\n  type: Projet\n  description: Suivi du projet.\n---\n") == "Suivi du projet.")
        #expect(PageHeader.pageDescription(inHeader: "---\ndescription: A\nmetadata:\n  description: B\n---\n") == "A")
        #expect(PageHeader.pageDescription(inHeader: "---\nmetadata:\n  extra:\n    description: X\n---\n") == nil, "plus profond : non")
    }

    @Test func finsDeLigneWindows() {
        #expect(PageHeader.pageType(inHeader: "---\r\nmetadata:\r\n  type: P\r\n---\r\n") == "P")
        #expect(PageHeader.pageDescription(inHeader: "---\r\ndescription: D\r\n---\r\n") == "D")
    }
}

/// L'en-tête est lu dans les premiers octets du fichier, sans lire tout le fichier.
@Suite struct TypesDePagesFichierTests {
    func fichier(_ texte: String) throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("sd-entete-\(UUID().uuidString).md")
        try Data(texte.utf8).write(to: u)
        return u
    }

    @Test func enTeteSeulDuFichier() throws {
        let u = try fichier("---\ntype: A\ndescription: D\n---\n\n# Titre\n" + String(repeating: "texte ", count: 100_000))
        defer { try? FileManager.default.removeItem(at: u) }
        let h = try #require(PageHeader.headerText(ofFileAt: u))
        #expect(h == "---\ntype: A\ndescription: D\n---\n")
        #expect(PageHeader.pageType(inHeader: h) == "A")
        #expect(PageHeader.pageDescription(inHeader: h) == "D")
    }

    @Test func sansEnTeteOuFichierAbsent() throws {
        let u = try fichier("# Titre\n---\ntype: A\n---\n")
        defer { try? FileManager.default.removeItem(at: u) }
        #expect(PageHeader.headerText(ofFileAt: u) == nil)
        #expect(PageHeader.headerText(ofFileAt: u.appendingPathExtension("absent")) == nil)
    }

    @Test func enTeteLongAuDelaDesPremiersKo() throws {
        let long = (0..<300).map { "champ\($0): une valeur assez longue pour dépasser quatre Ko" }.joined(separator: "\n")
        let u = try fichier("---\n\(long)\ntype: Loin\n---\ncorps")
        defer { try? FileManager.default.removeItem(at: u) }
        let h = try #require(PageHeader.headerText(ofFileAt: u))
        #expect(PageHeader.pageType(inHeader: h) == "Loin")
    }

    @Test func clotureCoupeeParLaLimiteDeLecture() throws {
        // Les 4 096 premiers octets finissent par « --- », début d'une ligne « ------ » : ce n'est pas la clôture.
        let debut = "---\na: " + String(repeating: "x", count: 4085) + "\n"
        #expect(debut.utf8.count == 4093)
        let u = try fichier(debut + "------\ntype: Loin\n---\ncorps")
        defer { try? FileManager.default.removeItem(at: u) }
        #expect(PageHeader.headerText(ofFileAt: u).flatMap { PageHeader.pageType(inHeader: $0) } == "Loin")
    }

    @Test func enTeteNonFermeOuTropLong() throws {
        let u = try fichier("---\ntype: A\npas de clôture\n")
        defer { try? FileManager.default.removeItem(at: u) }
        #expect(PageHeader.headerText(ofFileAt: u) == nil)
        let tropLong = try fichier("---\ntype: A\n" + String(repeating: "x: y\n", count: 20_000) + "---\n")
        defer { try? FileManager.default.removeItem(at: tropLong) }
        #expect(PageHeader.headerText(ofFileAt: tropLong) == nil, "au-delà de 64 Ko : abandon")
    }

    @Test func caractereCoupeALaLimite() throws {
        // Un caractère de plusieurs octets coupé par la limite de lecture ne casse pas la lecture.
        let u = try fichier("---\ntype: é\n---\n" + String(repeating: "é", count: 5000))
        defer { try? FileManager.default.removeItem(at: u) }
        #expect(PageHeader.headerText(ofFileAt: u).flatMap { PageHeader.pageType(inHeader: $0) } == "é")
    }
}

/// Le parcours d'un Space : la liste des types, et les lignes que le filtre cache.
@Suite struct TypesDePagesIndexTests {
    final class Dossier {
        let url: URL
        init(_ fichiers: [String: String]) throws {
            url = FileManager.default.temporaryDirectory.appendingPathComponent("sd-types-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            for (chemin, texte) in fichiers {
                let u = url.appendingPathComponent(chemin)
                try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                if chemin.hasSuffix("/") { try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) }
                else { try Data(texte.utf8).write(to: u) }
            }
        }
        deinit { try? FileManager.default.removeItem(at: url) }
        func chemin(_ c: String) -> String { url.appendingPathComponent(c).standardizedFileURL.path }
    }



    static let fichiers: [String: String] = [
        "A.md": enTeteType("Projet"),
        "B.md": "---\nmetadata:\n  type: Personne\n---\n",
        "Libre.md": "sans en-tête",
        "Personnes/Ada.md": enTeteType("Personne"),
        "Personnes/Alan.md": enTeteType("Personne"),
        "Mixte/P.md": enTeteType("Projet"),
        "Mixte/N.md": "rien",
        "A/Sous.md": enTeteType("Personne"),
        "Vide/": "",
        "Images/photo.png": "x",
        ".cache/Cache.md": enTeteType("Caché"),
    ]

    @Test func listeDesTypesTriee() throws {
        let d = try Dossier(Self.fichiers)
        let i = PageTypeIndex.scan([d.url], filter: LibraryFilter(), type: nil)
        #expect(i.types == ["Personne", "Projet"], "les dossiers cachés ne comptent pas")
        #expect(i.hidden.isEmpty, "sans filtre, rien n'est caché ni gardé")
        let avecCaches = PageTypeIndex.scan([d.url], filter: LibraryFilter(showHiddenFiles: true), type: nil)
        #expect(avecCaches.types == ["Caché", "Personne", "Projet"])
    }

    @Test func aucunType() throws {
        let d = try Dossier(["Libre.md": "x", "Dossier/Page.md": "---\ntitle: T\n---\n"])
        #expect(PageTypeIndex.scan([d.url], filter: LibraryFilter(), type: nil).types == [])
    }

    @Test func filtreProjet() throws {
        let d = try Dossier(Self.fichiers)
        let i = PageTypeIndex.scan([d.url], filter: LibraryFilter(), type: "Projet")
        // B (Personne) ; le dossier Personnes, vidé par le filtre, et ses pages ; le dossier A/ (sous-pages toutes
        // cachées) mais pas la page A elle-même (Projet).
        #expect(i.hidden == [d.chemin("B.md"), d.chemin("Personnes"), d.chemin("Personnes/Ada.md"), d.chemin("Personnes/Alan.md"),
                             d.chemin("A"), d.chemin("A/Sous.md")])
    }

    @Test func filtrePersonne() throws {
        let d = try Dossier(Self.fichiers)
        let i = PageTypeIndex.scan([d.url], filter: LibraryFilter(), type: "Personne")
        // A (Projet) reste : sa sous-page est une Personne. Mixte reste : N n'a pas de type.
        #expect(i.hidden == [d.chemin("Mixte/P.md")])
    }

    @Test func autresFichiersSelonLeFiltreDeLaBibliotheque() throws {
        let d = try Dossier(["Images/photo.png": "x", "Images/P.md": enTeteType("Projet"), "Q.md": enTeteType("Autre")])
        // Les images ne sont pas montrées : le dossier n'a que des pages d'un autre type, il est caché.
        #expect(PageTypeIndex.scan([d.url], filter: LibraryFilter(), type: "Autre").hidden == [d.chemin("Images/P.md"), d.chemin("Images")])
        // Montrées : elles n'ont pas de type, le dossier reste.
        #expect(PageTypeIndex.scan([d.url], filter: LibraryFilter(showOtherFiles: true), type: "Autre").hidden == [d.chemin("Images/P.md")])
        // Les fichiers texte et de code sont toujours montrés.
        let c = try Dossier(["Code/a.swift": "x", "Code/P.md": enTeteType("Projet"), "Q.md": enTeteType("Autre")])
        #expect(PageTypeIndex.scan([c.url], filter: LibraryFilter(), type: "Autre").hidden == [c.chemin("Code/P.md")])
    }

    @Test func dossierVideResteVisible() throws {
        let d = try Dossier(["Vide/": "", "Q.md": enTeteType("Autre")])
        #expect(PageTypeIndex.scan([d.url], filter: LibraryFilter(), type: "Autre").hidden.isEmpty)
    }

    @Test func plusieursEmplacements() throws {
        let a = try Dossier(["X.md": enTeteType("Un")])
        let b = try Dossier(["Y.md": enTeteType("Deux")])
        let i = PageTypeIndex.scan([a.url, b.url], filter: LibraryFilter(), type: "Un")
        #expect(i.types == ["Deux", "Un"])
        #expect(i.hidden == [b.chemin("Y.md")])
    }

    @Test func lignesFiltrees() throws {
        let d = try Dossier(Self.fichiers)
        let i = PageTypeIndex.scan([d.url], filter: LibraryFilter(), type: "Projet")
        let racine = i.filtered(Library.children(of: d.url))
        #expect(racine.map(\.title) == ["A", "Images", "Libre", "Mixte", "Vide"])
        // A garde sa ligne mais n'a plus d'enfant visible : pas de triangle.
        #expect(racine.first { $0.title == "A" }?.hasChildren == false)
        #expect(i.filtered(Library.children(of: d.url.appendingPathComponent("Mixte"))).map(\.title) == ["N", "P"])
        // Sans filtre, les lignes ne changent pas.
        let tous = PageTypeIndex.scan([d.url], filter: LibraryFilter(), type: nil)
        #expect(tous.filtered(Library.children(of: d.url)) == Library.children(of: d.url))
    }
}

/// Un en-tête qui ne contient que `type`.
private func enTeteType(_ type: String) -> String { "---\ntype: \(type)\n---\n" }
