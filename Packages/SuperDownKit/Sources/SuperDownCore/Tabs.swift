import CoreGraphics

/// Les onglets maison d'une fenêtre de Space (issue #26, Q190) : une liste ordonnée et l'onglet actif, avec les règles
/// de Safari. Il y a toujours au moins un onglet : fermer le dernier ferme la fenêtre (c'est à elle de le faire).
public struct TabList<Item> {
    public private(set) var items: [Item]
    /// L'onglet actif (toujours un indice de `items`).
    public var active: Int {
        didSet { active = min(max(0, active), items.count - 1) }
    }

    public init(_ first: Item) {
        items = [first]
        active = 0
    }

    public var count: Int { items.count }
    public var current: Item {
        get { items[active] }
        set { items[active] = newValue }
    }

    public subscript(i: Int) -> Item {
        get { items[i] }
        set { items[i] = newValue }
    }

    /// Ajoute un onglet à la fin, sans changer l'onglet actif (onglets rouverts au lancement).
    public mutating func append(_ item: Item) { items.append(item) }

    /// Un nouvel onglet (⌘T, ⌘-clic) : juste après l'onglet actif, et il devient actif.
    public mutating func insertAfterActive(_ item: Item) {
        items.insert(item, at: active + 1)
        active += 1
    }

    /// Retire l'onglet `i`. L'onglet actif fermé laisse la place à celui de droite, à défaut à celui de gauche ; un
    /// autre onglet fermé ne change pas l'onglet actif. Faux (rien ne change) pour le dernier onglet ou hors de la liste.
    @discardableResult
    public mutating func remove(at i: Int) -> Bool {
        guard items.count > 1, items.indices.contains(i) else { return false }
        items.remove(at: i)
        if i < active || active == items.count { active -= 1 }
        return true
    }

    /// L'onglet suivant (`forward`) ou précédent, en faisant le tour.
    public func index(after forward: Bool) -> Int {
        (active + (forward ? 1 : -1) + items.count) % items.count
    }

    /// ⌘1 à ⌘8 : le n-ième onglet s'il existe ; ⌘9 : le dernier (Safari, Chrome).
    public func index(forNumber n: Int) -> Int? {
        if n == 9 { return items.count - 1 }
        guard n >= 1, n <= items.count else { return nil }
        return n - 1
    }

    /// Change chaque onglet (une page renommée ou déplacée).
    public mutating func update(_ change: (inout Item) -> Void) {
        for i in items.indices { change(&items[i]) }
    }
}

extension TabList: Equatable where Item: Equatable {}
extension TabList: Sendable where Item: Sendable {}

/// La largeur des onglets dans la rangée de la barre du haut. L'onglet actif a la largeur de son nom (la pastille de
/// toujours) ; les autres aussi, jusqu'à `maxInactive`. Quand la place manque, les plus larges rapetissent d'abord, à
/// une même largeur, jamais sous `minInactive` ; au-delà, la rangée défile.
public enum TabWidths {
    public static let gap: CGFloat = 6
    public static let minInactive: CGFloat = 76
    public static let maxInactive: CGFloat = 180
    /// Avec d'autres onglets, l'onglet actif est plafonné (seul, il prend toute la place, comme avant les onglets).
    public static let maxActiveWithOthers: CGFloat = 320

    public struct Layout: Equatable, Sendable {
        public var active: CGFloat
        public var inactive: [CGFloat]
        /// La largeur de toute la rangée.
        public var total: CGFloat
        public var scrolls: Bool
    }

    /// `active`, `inactive` : les largeurs naturelles (le nom et ses marges) ; `room` : la place de la rangée.
    public static func layout(active: CGFloat, inactive: [CGFloat], room: CGFloat) -> Layout {
        let room = max(0, room)
        let gaps = CGFloat(inactive.count) * gap
        // L'onglet actif ne rapetisse pas pour les autres (la rangée défile) ; il ne dépasse jamais la place.
        let a = min(active, room, inactive.isEmpty ? .infinity : maxActiveWithOthers)
        let natural = inactive.map { min($0, maxInactive) }
        let free = room - a - gaps
        var widths = natural
        if natural.reduce(0, +) > free {
            // Le plafond commun `cap` tel que la somme des min(largeur, cap) tienne dans la place, pas sous le minimum.
            let sorted = natural.sorted()
            var cap = minInactive
            var below: CGFloat = 0
            for (k, w) in sorted.enumerated() {
                let remaining = CGFloat(sorted.count - k)
                let c = (free - below) / remaining
                if c <= w {
                    cap = c
                    break
                }
                below += w
            }
            cap = max(minInactive, cap)
            widths = natural.map { min($0, cap) }
        }
        let total = a + widths.reduce(0, +) + gaps
        return Layout(active: a, inactive: widths, total: total, scrolls: total > room + 0.5)
    }

    /// Le décalage de la rangée qui montre `range` (l'onglet actif) en entier, en bougeant le moins possible.
    public static func offset(showing range: ClosedRange<CGFloat>, current: CGFloat, room: CGFloat, total: CGFloat) -> CGFloat {
        var x = current
        if range.upperBound > x + room { x = range.upperBound - room }
        if range.lowerBound < x { x = range.lowerBound }
        return clamp(x, room: room, total: total)
    }

    /// Un décalage ramené entre le début et la fin de la rangée.
    public static func clamp(_ x: CGFloat, room: CGFloat, total: CGFloat) -> CGFloat {
        min(max(0, x), max(0, total - room))
    }
}

/// Les raccourcis des onglets, gardés de ceux de macOS et de Safari : ⌃Tab / ⌃⇧Tab, ⇧⌘] / ⇧⌘[, ⌘1 à ⌘9.
public enum TabShortcut {
    public struct Modifiers: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let command = Modifiers(rawValue: 1)
        public static let shift = Modifiers(rawValue: 2)
        public static let control = Modifiers(rawValue: 4)
        public static let option = Modifiers(rawValue: 8)
    }

    public enum Command: Equatable, Sendable {
        case next, previous, number(Int)
    }

    /// `characters` : les caractères de la touche sans les modificateurs (sauf ⇧, comme `charactersIgnoringModifiers`).
    public static func command(characters: String, modifiers: Modifiers) -> Command? {
        switch (characters, modifiers) {
        case ("\t", [.control]): return .next
        case ("\t", [.control, .shift]), ("\u{19}", [.control, .shift]): return .previous
        case ("}", [.command, .shift]), ("]", [.command, .shift]): return .next
        case ("{", [.command, .shift]), ("[", [.command, .shift]): return .previous
        default:
            guard modifiers == [.command], characters.count == 1, let n = Int(characters), (1...9).contains(n) else { return nil }
            return .number(n)
        }
    }
}
