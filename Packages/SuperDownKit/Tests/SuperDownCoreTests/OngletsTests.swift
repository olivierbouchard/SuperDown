import CoreGraphics
import Testing
@testable import SuperDownCore

/// Les onglets maison de la barre du haut (issue #26, Q190) : la liste, ses commandes (comme Safari), la largeur des
/// onglets (ils rapetissent jusqu'à une largeur minimale, puis la rangée défile) et les raccourcis.
@Suite struct OngletsListeTests {
    private func liste(_ n: Int, actif: Int = 0) -> TabList<String> {
        var l = TabList("A")
        for i in 1..<max(1, n) { l.append(String(UnicodeScalar(UInt8(65 + i)))) }
        l.active = actif
        return l
    }

    @Test func unSeulOngletAuDepart() {
        let l = TabList("A")
        #expect(l.items == ["A"] && l.active == 0 && l.current == "A")
    }

    /// Un nouvel onglet se place juste après l'onglet actif et devient actif (Safari, Chrome).
    @Test func nouvelOngletApresLActif() {
        var l = liste(3, actif: 0)
        l.insertAfterActive("X")
        #expect(l.items == ["A", "X", "B", "C"])
        #expect(l.active == 1)
        l.active = 3
        l.insertAfterActive("Y")
        #expect(l.items == ["A", "X", "B", "C", "Y"] && l.active == 4)
    }

    /// Fermer l'onglet actif : l'onglet à sa droite devient actif, à défaut celui de gauche (Safari).
    @Test func fermerLActif() {
        var l = liste(3, actif: 1)
        let ok1_l = l.remove(at: 1); #expect(ok1_l)
        #expect(l.items == ["A", "C"] && l.active == 1, "l'onglet de droite prend la place")
        let encore = l.remove(at: 1); #expect(encore)
        #expect(l.items == ["A"] && l.active == 0, "le dernier fermé : celui de gauche")
    }

    /// Fermer un autre onglet garde le même onglet actif.
    @Test func fermerUnAutre() {
        var l = liste(4, actif: 2)
        let ok0_l = l.remove(at: 0); #expect(ok0_l)
        #expect(l.items == ["B", "C", "D"] && l.current == "C")
        let ok2_l = l.remove(at: 2); #expect(ok2_l)
        #expect(l.items == ["B", "C"] && l.current == "C")
    }

    /// Le dernier onglet ne se retire pas de la liste : c'est la fenêtre qui se ferme.
    @Test func dernierOngletRefuse() {
        var l = TabList("A")
        let ok0_l = l.remove(at: 0); #expect(!ok0_l)
        #expect(l.items == ["A"])
        var m = liste(2)
        let ok5_m = m.remove(at: 5); #expect(!ok5_m, "hors de la liste")
        #expect(m.items.count == 2)
    }

    /// ⌃Tab et ⌃⇧Tab (et ⇧⌘] ⇧⌘[) font le tour.
    @Test func suivantPrecedentFontLeTour() {
        var l = liste(3, actif: 2)
        #expect(l.index(after: true) == 0)
        #expect(l.index(after: false) == 1)
        l.active = 0
        #expect(l.index(after: false) == 2)
        #expect(TabList("A").index(after: true) == 0)
    }

    /// ⌘1 à ⌘8 : le n-ième onglet s'il existe ; ⌘9 : le dernier (Safari, Chrome).
    @Test func numeros() {
        let l = liste(5)
        #expect(l.index(forNumber: 1) == 0)
        #expect(l.index(forNumber: 5) == 4)
        #expect(l.index(forNumber: 6) == nil)
        #expect(l.index(forNumber: 8) == nil)
        #expect(l.index(forNumber: 9) == 4, "⌘9 : le dernier")
        #expect(liste(12).index(forNumber: 9) == 11)
        #expect(liste(12).index(forNumber: 8) == 7)
        #expect(l.index(forNumber: 0) == nil)
    }

    /// Changer chaque élément (le nom d'une page renommée, par exemple).
    @Test func changerTous() {
        var l = liste(3, actif: 1)
        l.update { $0 = $0.lowercased() }
        #expect(l.items == ["a", "b", "c"] && l.active == 1)
    }
}

@Suite struct LargeursOngletsTests {
    /// La place suffit : chaque onglet inactif a sa largeur naturelle, plafonnée.
    @Test func placeSuffisante() {
        let r = TabWidths.layout(active: 120, inactive: [80, 300], room: 1000)
        #expect(r.active == 120)
        #expect(r.inactive == [80, TabWidths.maxInactive])
        #expect(!r.scrolls)
        #expect(r.total == 120 + 80 + TabWidths.maxInactive + 2 * TabWidths.gap)
    }

    /// Trop d'onglets : les plus larges rapetissent d'abord, à une même largeur, juste assez pour tenir.
    @Test func lesPlusLargesRapetissentDabord() {
        let r = TabWidths.layout(active: 100, inactive: [80, 150, 150], room: 100 + 80 + 100 + 100 + 3 * TabWidths.gap)
        #expect(r.inactive == [80, 100, 100])
        #expect(!r.scrolls)
        #expect(abs(r.total - (380 + 3 * TabWidths.gap)) < 0.01)
    }

    /// Jamais sous la largeur minimale : au-delà, la rangée défile.
    @Test func largeurMinimalePuisDefilement() {
        let inactifs = Array(repeating: CGFloat(150), count: 11)
        let r = TabWidths.layout(active: 140, inactive: inactifs, room: 600)
        #expect(r.inactive.allSatisfy { $0 == TabWidths.minInactive })
        #expect(r.scrolls)
        #expect(r.total > 600)
        #expect(r.active == 140, "l'onglet actif garde sa largeur")
    }

    /// Un onglet plus étroit que la largeur minimale (nom court) le reste.
    @Test func nomCourtResteEtroit() {
        let r = TabWidths.layout(active: 100, inactive: [40, 300, 300], room: 100 + 40 + 2 * TabWidths.minInactive + 3 * TabWidths.gap)
        #expect(r.inactive[0] == 40)
        #expect(!r.scrolls)
    }

    /// L'onglet actif ne dépasse pas la place (seul, il finit par « … » comme aujourd'hui).
    @Test func actifPlafonneParLaPlace() {
        let r = TabWidths.layout(active: 900, inactive: [], room: 500)
        #expect(r.active == 500 && !r.scrolls)
        let s = TabWidths.layout(active: 900, inactive: [100], room: 2000)
        #expect(s.active == TabWidths.maxActiveWithOthers, "avec d'autres onglets, l'actif est plafonné")
    }

    /// Le décalage qui montre l'onglet actif en entier, sans bouger s'il l'est déjà.
    @Test func decalagePourMontrerLActif() {
        #expect(TabWidths.offset(showing: 100...200, current: 0, room: 300, total: 1000) == 0)
        #expect(TabWidths.offset(showing: 500...650, current: 0, room: 300, total: 1000) == 350)
        #expect(TabWidths.offset(showing: 100...200, current: 350, room: 300, total: 1000) == 100)
        #expect(TabWidths.offset(showing: 0...10, current: 900, room: 300, total: 1000) == 0)
        #expect(TabWidths.clamp(900, room: 300, total: 1000) == 700)
        #expect(TabWidths.clamp(-5, room: 300, total: 1000) == 0)
        #expect(TabWidths.clamp(40, room: 300, total: 200) == 0)
    }
}

@Suite struct RaccourcisOngletsTests {
    private func c(_ s: String, _ m: TabShortcut.Modifiers) -> TabShortcut.Command? { TabShortcut.command(characters: s, modifiers: m) }

    @Test func controleTab() {
        #expect(c("\t", [.control]) == .next)
        #expect(c("\u{19}", [.control, .shift]) == .previous, "⌃⇧Tab donne le caractère « backtab »")
        #expect(c("\t", [.control, .shift]) == .previous)
        #expect(c("\t", []) == nil, "Tab seul : l'éditeur")
        #expect(c("\t", [.control, .option]) == nil)
    }

    @Test func commandeCrochets() {
        #expect(c("}", [.command, .shift]) == .next)
        #expect(c("{", [.command, .shift]) == .previous)
        #expect(c("]", [.command, .shift]) == .next)
        #expect(c("[", [.command, .shift]) == .previous)
        #expect(c("]", [.command]) == nil, "⌘] : Forward (historique)")
        #expect(c("[", [.command]) == nil, "⌘[ : Back")
    }

    @Test func commandeChiffres() {
        #expect(c("1", [.command]) == .number(1))
        #expect(c("9", [.command]) == .number(9))
        #expect(c("0", [.command]) == nil)
        #expect(c("1", [.command, .control]) == nil, "⌃⌘1 : changer de Space")
        #expect(c("1", [.command, .option]) == nil)
        #expect(c("1", []) == nil)
    }
}
