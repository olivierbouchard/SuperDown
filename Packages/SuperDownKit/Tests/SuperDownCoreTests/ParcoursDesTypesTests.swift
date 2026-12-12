import Foundation
import Synchronization
import Testing
@testable import SuperDownCore

/// 0.8.0 : sur un Space très grand où des fichiers changent sans arrêt, chaque événement FSEvents lançait un parcours
/// complet sans arrêter le précédent (une dizaine en même temps, 889 % de CPU). Un seul parcours à la fois, les
/// demandes regroupées, un parcours arrêtable et borné.
@MainActor @Suite(.serialized) struct FileDeParcoursTests {
    /// Un faux parcours : il compte combien tournent en même temps et attend qu'on le libère (ou qu'on l'arrête).
    final class Faux: Sendable {
        let enCours = Atomic<Int>(0)
        let maximum = Atomic<Int>(0)
        let lances = Atomic<Int>(0)
        let arretsVus = Atomic<Int>(0)
        let libre = Atomic<Bool>(false)
        let duree: Duration

        init(duree: Duration = .zero) { self.duree = duree }

        func travail(_ n: Int) -> ScanQueue<Int>.Work {
            { stop in
                self.lances.add(1, ordering: .sequentiallyConsistent)
                let c = self.enCours.add(1, ordering: .sequentiallyConsistent).newValue
                var m = self.maximum.load(ordering: .sequentiallyConsistent)
                while c > m, !self.maximum.compareExchange(expected: m, desired: c, ordering: .sequentiallyConsistent).exchanged {
                    m = self.maximum.load(ordering: .sequentiallyConsistent)
                }
                defer { self.enCours.subtract(1, ordering: .sequentiallyConsistent) }
                let debut = ContinuousClock.now
                while !(self.libre.load(ordering: .sequentiallyConsistent) && debut.duration(to: .now) >= self.duree) {
                    if stop() { self.arretsVus.add(1, ordering: .sequentiallyConsistent); return nil }
                    // Garde-fou : un parcours jamais arrêté ne bloque pas les tests.
                    if debut.duration(to: .now) > .seconds(10) { return nil }
                    usleep(1000)
                }
                return n
            }
        }
    }

    /// Attend (au plus 5 s) qu'une condition soit vraie.
    func attendre(_ condition: () -> Bool) async {
        let fin = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < fin { try? await Task.sleep(for: .milliseconds(2)) }
    }

    @Test func rafalePendantUnParcoursUnSeulDePlus() async {
        let faux = Faux()
        var demandes = 0
        var appliques: [Int] = []
        let file = ScanQueue<Int>(delay: .milliseconds(5), make: { demandes += 1; return faux.travail(demandes) },
                                  apply: { appliques.append($0) })
        file.request()
        await attendre { faux.lances.load(ordering: .sequentiallyConsistent) == 1 }
        // 50 événements pendant le parcours : aucun nouveau parcours ne démarre.
        for _ in 0..<50 { file.request() }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(faux.lances.load(ordering: .sequentiallyConsistent) == 1)
        #expect(file.isBusy)
        faux.libre.store(true, ordering: .sequentiallyConsistent)
        await file.idle()
        // Un seul parcours de plus à la fin, fait avec l'état du moment (la deuxième demande à `make`).
        #expect(faux.lances.load(ordering: .sequentiallyConsistent) == 2)
        #expect(faux.maximum.load(ordering: .sequentiallyConsistent) == 1, "jamais deux parcours en même temps")
        #expect(appliques == [1, 2])
        #expect(!file.isBusy)
    }

    @Test func demandesRegroupees() async {
        let faux = Faux()
        faux.libre.store(true, ordering: .sequentiallyConsistent)
        var demandes = 0
        let file = ScanQueue<Int>(delay: .milliseconds(80), make: { demandes += 1; return faux.travail(demandes) }, apply: { _ in })
        // Dix événements, un toutes les 5 ms, pendant les 80 ms d'attente : un seul parcours.
        for _ in 0..<10 {
            file.request()
            try? await Task.sleep(for: .milliseconds(5))
        }
        await file.idle()
        #expect(faux.lances.load(ordering: .sequentiallyConsistent) == 1)
        #expect(demandes == 1)
    }

    @Test func annulerArreteLeParcoursEtOublieLaSuite() async {
        let faux = Faux()
        var appliques: [Int] = []
        let file = ScanQueue<Int>(delay: .milliseconds(5), make: { faux.travail(1) }, apply: { appliques.append($0) })
        file.request()
        await attendre { faux.lances.load(ordering: .sequentiallyConsistent) == 1 }
        file.request()  // en attente
        file.cancel()
        await file.idle()
        #expect(faux.arretsVus.load(ordering: .sequentiallyConsistent) == 1, "le parcours en cours voit l'arrêt")
        #expect(faux.lances.load(ordering: .sequentiallyConsistent) == 1, "la demande en attente est oubliée")
        #expect(appliques.isEmpty, "rien n'est appliqué après l'annulation")
        // Une demande après l'annulation repart normalement.
        faux.libre.store(true, ordering: .sequentiallyConsistent)
        file.request()
        await file.idle()
        #expect(appliques == [1])
    }

    @Test func annulerAvantLeDepartNeLanceRien() async {
        let faux = Faux()
        let file = ScanQueue<Int>(delay: .milliseconds(50), make: { faux.travail(1) }, apply: { _ in })
        file.request()
        file.cancel()
        await file.idle()
        try? await Task.sleep(for: .milliseconds(80))
        #expect(faux.lances.load(ordering: .sequentiallyConsistent) == 0)
    }

    @Test func fileLibereeArreteLeParcours() async {
        let faux = Faux()
        var file: ScanQueue<Int>? = ScanQueue<Int>(delay: .milliseconds(5), make: { faux.travail(1) }, apply: { _ in })
        file?.request()
        await attendre { faux.lances.load(ordering: .sequentiallyConsistent) == 1 }
        file = nil  // la fenêtre est fermée
        await attendre { faux.enCours.load(ordering: .sequentiallyConsistent) == 0 }
        #expect(faux.arretsVus.load(ordering: .sequentiallyConsistent) == 1)
    }

    @Test func pauseApresUnLongParcours() async {
        // Un parcours de 100 ms : le suivant attend au moins deux fois sa durée après sa fin.
        let faux = Faux(duree: .milliseconds(100))
        faux.libre.store(true, ordering: .sequentiallyConsistent)
        var debuts: [ContinuousClock.Instant] = []
        var fins: [ContinuousClock.Instant] = []
        let file = ScanQueue<Int>(delay: .milliseconds(5), make: { debuts.append(.now); return faux.travail(1) },
                                  apply: { _ in fins.append(.now) })
        file.request()
        await attendre { faux.lances.load(ordering: .sequentiallyConsistent) == 1 }
        file.request()
        await file.idle()
        #expect(debuts.count == 2 && fins.count == 2)
        if debuts.count == 2, let fin = fins.first { #expect(fin.duration(to: debuts[1]) >= .milliseconds(180)) }
    }
}

extension FileDeParcoursTests {
    @Test func demandeImmediateSansRepos() async {
        // Un geste de l'utilisateur (choisir un type) pendant un parcours : le suivant part dès la fin, sans repos.
        let faux = Faux(duree: .milliseconds(100))
        faux.libre.store(true, ordering: .sequentiallyConsistent)
        var debuts: [ContinuousClock.Instant] = []
        var fins: [ContinuousClock.Instant] = []
        let file = ScanQueue<Int>(delay: .milliseconds(5), make: { debuts.append(.now); return faux.travail(1) },
                                  apply: { _ in fins.append(.now) })
        file.request()
        await attendre { faux.lances.load(ordering: .sequentiallyConsistent) == 1 }
        file.request(immediately: true)
        #expect(faux.lances.load(ordering: .sequentiallyConsistent) == 1, "jamais deux à la fois")
        await file.idle()
        #expect(debuts.count == 2 && fins.count == 2)
        if debuts.count == 2, let fin = fins.first { #expect(fin.duration(to: debuts[1]) < .milliseconds(100)) }
    }
}

/// Le parcours des types : arrêtable, borné, et seulement quand un changement sur le disque peut changer les types.
@Suite struct ParcoursDesTypesTests {
    typealias Dossier = TypesDePagesIndexTests.Dossier

    @Test func parcoursArrete() throws {
        let d = try Dossier(["A.md": "---\ntype: X\n---\n", "B/C.md": "x"])
        #expect(PageTypeIndex.scan([d.url], filter: LibraryFilter(), type: nil, shouldStop: { true }) == nil)
        #expect(PageTypeIndex.scan([d.url], filter: LibraryFilter(), type: nil, shouldStop: { false })?.types == ["X"])
    }

    @Test func parcoursBorne() throws {
        var fichiers: [String: String] = [:]
        for i in 0..<30 { fichiers["D\(i / 10)/P\(i).md"] = "---\ntype: T\(i)\n---\n" }
        fichiers["Q.md"] = "---\ntype: Autre\n---\n"
        let d = try Dossier(fichiers)
        let complet = try #require(PageTypeIndex.scan([d.url], filter: LibraryFilter(), type: "Autre", limit: 1000, shouldStop: { false }))
        #expect(!complet.truncated)
        #expect(complet.types.count == 31)
        #expect(complet.hidden.contains(d.chemin("D0")))
        // 34 éléments (3 dossiers, 31 pages) ; limite à 12 : arrêté, une partie des types seulement.
        let coupe = try #require(PageTypeIndex.scan([d.url], filter: LibraryFilter(), type: "Autre", limit: 12, shouldStop: { false }))
        #expect(coupe.truncated)
        #expect(coupe.types.count < 31)
        // Parcours incomplet : rien n'est caché (un dossier pas vu jusqu'au bout pourrait garder une page).
        #expect(coupe.hidden.isEmpty)
    }

    @Test func pasDansLesPaquetsNiLesDossiersCaches() throws {
        let d = try Dossier(["Outil.app/text.md": "---\ntype: Paquet\n---\n", ".cache/C.md": "---\ntype: Caché\n---\n",
                             "A.md": "---\ntype: Vu\n---\n"])
        #expect(PageTypeIndex.scan([d.url], filter: LibraryFilter(), type: nil).types == ["Vu"])
    }

    @Test func listeDesPagesDeLaRechercheArretee() throws {
        var f: [String: String] = [:]
        for i in 0..<200 { f["D\(i % 3)/P\(i).md"] = "x" }
        let d = try Dossier(f)
        #expect(Library.allPages(under: d.url).count == 200)
        #expect(Library.allPages(under: d.url, shouldStop: { true }).isEmpty)
        #expect(SpaceSearch.pages(in: [d.url], shouldStop: { true }).isEmpty)
    }

    @Test func rechercheDesLiensBorneeEtArretable() throws {
        var f: [String: String] = ["Z/zz.md": "x"]
        for i in 0..<20 { f["A\(i).md"] = "x" }
        let d = try Dossier(f)
        #expect(WikiLinks.find(["zz"], page: nil, roots: [d.url], limit: 1000, shouldStop: { false })?["zz"] != nil)
        #expect(WikiLinks.find(["zz"], page: nil, roots: [d.url], limit: 5, shouldStop: { false })?["zz"] == nil, "au-delà de la limite")
        #expect(WikiLinks.find(["zz"], page: nil, roots: [d.url], limit: 1000, shouldStop: { true }) == nil)
    }

    // MARK: Quels changements demandent un parcours

    func changement(_ d: Dossier, _ c: String, dossier: Bool = false, ajoute: Bool = false, renomme: Bool = false) -> DiskChange {
        DiskChange(path: d.chemin(c), isDirectory: dossier, addedOrRemoved: ajoute || renomme, renamed: renomme)
    }

    @Test func sansListeDeChangementsToutRelire() throws {
        let d = try Dossier(["A.md": "x"])
        #expect(PageTypeIndex.rescan(after: nil, roots: [d.url], filter: LibraryFilter(), typeChosen: false) == .full)
        let perdu = DiskChange(path: d.chemin("A.md"), isDirectory: false, addedOrRemoved: false, rescanAll: true)
        #expect(PageTypeIndex.rescan(after: [perdu], roots: [d.url], filter: LibraryFilter(), typeChosen: false) == .full)
    }

    @Test func sansFiltreSeulesLesPagesEtLesDossiersArrivesComptent() throws {
        let d = try Dossier(["A.md": "x", "Code/a.swift": "x", "Arrive/P.md": "x", ".git/index": "x", "build/x.o": "x"])
        let r = [d.url]
        // Le code, les objets compilés, les fichiers cachés : rien à relire.
        let bruit = [changement(d, "Code/a.swift"), changement(d, "build/x.o", ajoute: true), changement(d, ".git/index", ajoute: true),
                     changement(d, ".git/P.md"), changement(d, "build", dossier: true, ajoute: true)]
        #expect(PageTypeIndex.rescan(after: bruit, roots: r, filter: LibraryFilter(), typeChosen: false) == .none)
        // Une page : seulement elle est relue ; un dossier arrivé (déplacé ici) : seulement lui. Un dossier créé est vide :
        // ses pages arrivent avec leurs propres événements.
        let utiles = bruit + [changement(d, "A.md"), changement(d, "Arrive", dossier: true, renomme: true)]
        #expect(PageTypeIndex.rescan(after: utiles, roots: r, filter: LibraryFilter(), typeChosen: false)
                == .check(pages: [d.chemin("A.md")], folders: [d.chemin("Arrive")]))
        // Une page effacée ne peut pas apporter de type : rien à relire.
        #expect(PageTypeIndex.rescan(after: [changement(d, "Partie.md", ajoute: true)], roots: r, filter: LibraryFilter(), typeChosen: false) == .none)
        // Avec les fichiers cachés montrés, une page dans un dossier caché compte.
        #expect(PageTypeIndex.rescan(after: [changement(d, ".git/P.md")], roots: r, filter: LibraryFilter(showHiddenFiles: true), typeChosen: false)
                == .none, "page effacée (elle n'existe pas)")
    }

    @Test func pasDansUnPaquet() throws {
        let d = try Dossier(["Outil.app/text.md": "x"])
        #expect(PageTypeIndex.rescan(after: [changement(d, "Outil.app/text.md")], roots: [d.url], filter: LibraryFilter(), typeChosen: false) == .none)
    }

    @Test func horsDuSpaceIgnore() throws {
        let d = try Dossier(["A.md": "x"])
        let ailleurs = DiskChange(path: "/tmp/ailleurs-\(UUID().uuidString)/A.md", isDirectory: false, addedOrRemoved: false)
        #expect(PageTypeIndex.rescan(after: [ailleurs], roots: [d.url], filter: LibraryFilter(), typeChosen: false) == .none)
    }

    @Test func avecUnFiltreToutAjoutOuRetraitRelitTout() throws {
        let d = try Dossier(["A.md": "x", "Code/a.swift": "x"])
        let r = [d.url]
        // Modifier du code ne change ni les types ni ce qui est montré.
        #expect(PageTypeIndex.rescan(after: [changement(d, "Code/a.swift")], roots: r, filter: LibraryFilter(), typeChosen: true) == .none)
        // Un fichier ajouté peut faire revenir un dossier caché par le filtre.
        #expect(PageTypeIndex.rescan(after: [changement(d, "Code/b.swift", ajoute: true)], roots: r, filter: LibraryFilter(), typeChosen: true) == .full)
        #expect(PageTypeIndex.rescan(after: [changement(d, "A.md")], roots: r, filter: LibraryFilter(), typeChosen: true) == .full)
        #expect(PageTypeIndex.rescan(after: [changement(d, ".git/x", ajoute: true)], roots: r, filter: LibraryFilter(), typeChosen: true) == .none)
    }

    @Test func nouveauTypeSeulement() throws {
        let d = try Dossier(["A.md": "---\ntype: Connu\n---\n", "B.md": "rien", "C.md": "---\ntype: Neuf\n---\n",
                             "Arrive/D.md": "---\ntype: Neuf\n---\n", "Arrive2/E.md": "---\ntype: Connu\n---\n", "Arrive2/F.md": "x"])
        func besoin(_ pages: [String], _ dossiers: [String] = [], limite: Int = 2000) -> Bool? {
            PageTypeIndex.needsFullScan(pages: pages.map(d.chemin), folders: dossiers.map(d.chemin), known: ["Connu"],
                                        filter: LibraryFilter(), limit: limite, shouldStop: { false })
        }
        #expect(besoin(["A.md", "B.md"]) == false, "types déjà connus ou pas de type")
        #expect(besoin(["A.md", "C.md"]) == true, "un type nouveau")
        #expect(besoin([], ["Arrive2"]) == false)
        #expect(besoin([], ["Arrive"]) == true)
        #expect(besoin([], ["Arrive2"], limite: 1) == true, "dossier trop grand pour être lu ici : parcours complet")
        #expect(PageTypeIndex.needsFullScan(pages: [d.chemin("C.md")], folders: [], known: [], filter: LibraryFilter(),
                                            shouldStop: { true }) == nil)
    }
}
