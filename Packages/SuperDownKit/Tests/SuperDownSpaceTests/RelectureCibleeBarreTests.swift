import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore

/// 0.8.1 : à chaque lot de FSEvents, la barre relisait tous les dossiers affichés (un tiers d'un cœur sur un Space où
/// des fichiers changent sans arrêt). Seuls les dossiers affichés dont la liste peut avoir changé sont relus.
@MainActor @Suite(.serialized) struct RelectureCibleeBarreTests {
    static let fichiers = ["A.md": "x", "Ouvert/P.md": "x", "Ferme/Q.md": "x", "Vide/": ""]

    func changement(_ t: SpaceTemp, _ c: String, dossier: Bool = false, ajoute: Bool = true) -> DiskChange {
        DiskChange(path: t.url.appendingPathComponent(c).path, isDirectory: dossier, addedOrRemoved: ajoute)
    }

    func ecrire(_ t: SpaceTemp, _ c: String) throws {
        let u = t.url.appendingPathComponent(c)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: u)
    }

    @Test func seulsLesDossiersAffichesTouchesSontRelus() throws {
        let t = try SpaceTemp(Self.fichiers)
        let b = t.fenetre.sidebar
        b.outline.expandItem(try #require(t.element("Ouvert")))
        let racine = "[\(t.url.lastPathComponent)]"
        #expect(t.lignes == [racine, "A", "Ferme", "Ouvert", "  P", "Vide"])
        let avant = b.listingsBuilt
        // Un fichier seulement modifié : aucune liste ne change.
        b.diskChanged([changement(t, "A.md", ajoute: false)])
        #expect(b.listingsBuilt == avant)
        // Un fichier ajouté dans un dossier replié qui avait déjà du contenu : rien n'est relu.
        try ecrire(t, "Ferme/Nouveau.md")
        b.diskChanged([changement(t, "Ferme/Nouveau.md")])
        #expect(b.listingsBuilt == avant)
        // Un dossier caché (.git) : rien.
        b.diskChanged([changement(t, ".git/index")])
        #expect(b.listingsBuilt == avant)
        // Dans un dossier affiché : lui seul est relu, la ligne apparaît.
        try ecrire(t, "Ouvert/Neuf.md")
        b.diskChanged([changement(t, "Ouvert/Neuf.md")])
        #expect(b.listingsBuilt == avant + 1)
        #expect(t.lignes == [racine, "A", "Ferme", "Ouvert", "  Neuf", "  P", "Vide"])
        // Un dossier vide reçoit sa première page : la racine est relue (la ligne « Vide » gagne son triangle).
        try ecrire(t, "Vide/X.md")
        b.diskChanged([changement(t, "Vide/X.md")])
        #expect(b.listingsBuilt == avant + 2)
        #expect(b.outline.isExpandable(try #require(t.element("Vide"))))
        // Une page ajoutée à la racine : la racine seule ; « Ouvert » reste déplié.
        try ecrire(t, "B.md")
        b.diskChanged([changement(t, "B.md")])
        #expect(b.listingsBuilt == avant + 3)
        #expect(t.lignes == [racine, "A", "B", "Ferme", "Ouvert", "  Neuf", "  P", "Vide"])
    }

    @Test func changementsInconnusOuReglagesDuSpaceToutRelire() throws {
        let t = try SpaceTemp(Self.fichiers)
        let b = t.fenetre.sidebar
        var avant = b.listingsBuilt
        b.diskChanged(nil)
        #expect(b.listingsBuilt > avant)
        avant = b.listingsBuilt
        // Les réglages du Space (favoris, nom) : tout est relu.
        b.diskChanged([changement(t, ".superdown/space.json", ajoute: false)])
        #expect(b.listingsBuilt > avant)
        avant = b.listingsBuilt
        b.diskChanged([DiskChange(path: t.url.path, isDirectory: true, addedOrRemoved: false, rescanAll: true)])
        #expect(b.listingsBuilt > avant)
    }

    @Test func dossierEfface() throws {
        let t = try SpaceTemp(Self.fichiers)
        let b = t.fenetre.sidebar
        try FileManager.default.removeItem(at: t.url.appendingPathComponent("Ferme"))
        b.diskChanged([changement(t, "Ferme", dossier: true)])
        #expect(!t.lignes.contains("Ferme"))
    }
}
