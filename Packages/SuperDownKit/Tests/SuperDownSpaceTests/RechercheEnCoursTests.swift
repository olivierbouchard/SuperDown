import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Q198 (« Oui, les deux ») : « Searching… » tant qu'une recherche tourne, et la recherche lancée 0,2 s après la
/// dernière lettre tapée (Entrée : tout de suite ; champ vidé : effacé tout de suite).
@MainActor @Suite(.serialized) struct RechercheEnCoursTests {
    /// Une horloge à la main : les attentes demandées sont retenues, le test les déclenche lui-même.
    @MainActor final class Horloge {
        var attentes: [(delai: TimeInterval, action: @MainActor () -> Void, annulee: Bool)] = []
        func installer(sur s: SidebarSearch) {
            s.schedule = { [unowned self] delai, action in
                let i = attentes.count
                attentes.append((delai, action, false))
                return { [unowned self] in attentes[i].annulee = true }
            }
        }
        /// Déclenche la dernière attente si elle n'a pas été annulée.
        func ecouler() {
            guard let a = attentes.last, !a.annulee else { return }
            a.action()
        }
        var enCours: Int { attentes.filter { !$0.annulee }.count }
    }

    func taper(_ s: SidebarSearch, _ texte: String) {
        s.field.stringValue = texte
        s.fieldChanged(s.field)
    }

    func touche(_ s: SidebarSearch, _ selecteur: Selector) -> Bool {
        s.control(s.field, textView: NSTextView(), doCommandBy: selecteur)
    }

    func attendreFin(_ t: SpaceTemp) {
        let s = t.fenetre.sidebar.search
        let fin = Date().addingTimeInterval(5)
        while !s.finished, Date() < fin { t.attendre(0.02) }
    }

    /// Le texte affiché par une ligne de la liste.
    func texte(_ s: SidebarSearch, ligne: Int) -> String? {
        let vue = s.tableView(s.table, viewFor: nil, row: ligne)
        return vue?.subviews.compactMap { ($0 as? NSTextField)?.stringValue }.first
    }

    @Test func laRechercheAttendLaDerniereLettre() throws {
        let t = try SpaceTemp(["A.md": "alpha\n"])
        let s = t.fenetre.sidebar.search
        let h = Horloge()
        h.installer(sur: s)
        taper(s, "a")
        taper(s, "al")
        taper(s, "alp")
        #expect(s.query == "", "la recherche est partie avant la pause")
        #expect(s.resultsView.isHidden)
        #expect(h.attentes.count == 3)
        #expect(h.attentes.allSatisfy { $0.delai == 0.2 })
        #expect(h.enCours == 1, "une lettre tapée n'annule pas l'attente d'avant")
        h.ecouler()
        #expect(s.query == "alp")
        #expect(!s.resultsView.isHidden)
        attendreFin(t)
        #expect(s.rows.count == 2)
    }

    @Test func entreeLanceToutDeSuite() throws {
        let t = try SpaceTemp(["A.md": "alpha\n"])
        let s = t.fenetre.sidebar.search
        let h = Horloge()
        h.installer(sur: s)
        taper(s, "alp")
        #expect(touche(s, #selector(NSResponder.insertNewline(_:))))
        #expect(s.query == "alp")
        #expect(h.enCours == 0, "l'attente reste après Entrée")
        attendreFin(t)
        // L'attente annulée ne relance rien.
        let gen = s.generation
        h.ecouler()
        #expect(s.generation == gen)
    }

    @Test func viderLeChampEffaceToutDeSuite() throws {
        let t = try SpaceTemp(["A.md": "alpha\n"])
        let s = t.fenetre.sidebar.search
        let h = Horloge()
        h.installer(sur: s)
        taper(s, "alp")
        h.ecouler()
        attendreFin(t)
        taper(s, "alph")
        taper(s, "")
        #expect(s.query == "")
        #expect(s.resultsView.isHidden)
        #expect(h.enCours == 0, "le champ vidé laisse une recherche en attente")
        h.ecouler()
        #expect(s.query == "")
    }

    @Test func echapAnnuleUneRechercheEnAttente() throws {
        let t = try SpaceTemp(["A.md": "alpha\n"])
        let s = t.fenetre.sidebar.search
        let h = Horloge()
        h.installer(sur: s)
        taper(s, "alp")
        #expect(touche(s, #selector(NSResponder.cancelOperation(_:))))
        #expect(h.enCours == 0)
        #expect(s.field.stringValue.isEmpty)
    }

    /// La vraie horloge (minuteur de la boucle principale) lance bien la recherche après la pause.
    @Test func laVraieHorlogeLanceLaRecherche() throws {
        let t = try SpaceTemp(["A.md": "alpha\n"])
        let s = t.fenetre.sidebar.search
        taper(s, "alp")
        #expect(s.query == "")
        t.attendre(0.5)
        #expect(s.query == "alp")
        attendreFin(t)
    }

    @Test func searchingSAfficheTantQueLaRechercheTourne() throws {
        let t = try SpaceTemp(["A.md": "alpha\n", "B.md": "beta\n"])
        let s = t.fenetre.sidebar.search
        let h = Horloge()
        h.installer(sur: s)
        taper(s, "alpha")
        h.ecouler()
        // La boucle principale n'a pas encore tourné : rien n'est revenu, la recherche tourne.
        #expect(!s.finished)
        #expect(s.numberOfRows(in: s.table) == 1)
        #expect(texte(s, ligne: 0) == "Searching…")
        #expect(!s.tableView(s.table, shouldSelectRow: 0))
        attendreFin(t)
        // Fini : plus d'indicateur, les résultats seuls.
        #expect(s.numberOfRows(in: s.table) == s.rows.count)
        #expect(s.rows.count == 2)
        #expect(!(0..<s.numberOfRows(in: s.table)).contains { texte(s, ligne: $0) == "Searching…" })
    }

    @Test func searchingResteSousLesResultatsDejaTrouves() throws {
        let t = try SpaceTemp(["A.md": "alpha\n"])
        let s = t.fenetre.sidebar.search
        let h = Horloge()
        h.installer(sur: s)
        taper(s, "alpha")
        h.ecouler()
        s.add(generation: s.generation, url: t.url.appendingPathComponent("A.md"), hits: SpaceSearch.hits(in: "alpha", query: "alpha"))
        #expect(s.numberOfRows(in: s.table) == 3)
        #expect(texte(s, ligne: 2) == "Searching…")
        #expect(s.table.selectedRow == 1, "le premier résultat n'est plus choisi")
        s.move(1)
        #expect(s.table.selectedRow == 1, "les flèches vont sur l'indicateur")
        attendreFin(t)
    }

    @Test func sansResultatNoResultsRemplaceSearching() throws {
        let t = try SpaceTemp(["A.md": "abc\n"])
        let s = t.fenetre.sidebar.search
        let h = Horloge()
        h.installer(sur: s)
        taper(s, "introuvable")
        h.ecouler()
        #expect(texte(s, ligne: 0) == "Searching…")
        attendreFin(t)
        #expect(s.numberOfRows(in: s.table) == 1)
        #expect(texte(s, ligne: 0) == "No results")
    }

    /// ⇧⌘F : pendant la lecture des noms, la liste vide dit « Searching… » ; il disparaît à leur arrivée.
    @Test func quickFindDitSearchingPendantLaLectureDesNoms() throws {
        let t = try SpaceTemp(["Projet.md": "", "Autre.md": ""])
        let f = QuickFindController(space: t.space)
        f.loadTitles()
        #expect(f.isLoadingTitles)
        #expect(f.numberOfRows(in: f.table) == 1)
        let vue = f.tableView(f.table, viewFor: nil, row: 0)
        #expect(vue?.subviews.compactMap { ($0 as? NSTextField)?.stringValue }.first == "Searching…")
        #expect(!f.tableView(f.table, shouldSelectRow: 0))
        let fin = Date().addingTimeInterval(5)
        while f.isLoadingTitles, Date() < fin { t.attendre(0.02) }
        #expect(f.numberOfRows(in: f.table) == 2)
        #expect(f.results.count == 2)
    }
}
