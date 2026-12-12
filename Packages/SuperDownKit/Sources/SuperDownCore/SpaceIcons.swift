/// Les icônes proposées pour un Space (issue #11) : des symboles SF Symbols courants, monochromes.
public enum SpaceIcons {
    /// L'icône d'un Space qui n'en a pas choisi (clé `icon` absente de `space.json`).
    public static let defaultName = "folder"

    /// Le catalogue du sélecteur d'icône, dans l'ordre de la grille.
    public static let all: [String] = [
        "folder", "house", "briefcase", "book", "books.vertical", "bookmark", "doc.text", "note.text",
        "pencil", "paintbrush", "paintpalette", "graduationcap", "lightbulb", "star", "heart", "flag",
        "bell", "calendar", "clock", "globe", "map", "airplane", "car",
        "person", "person.2", "figure.walk", "leaf", "tree", "flame",
        "bolt", "sun.max", "moon", "cloud", "snowflake", "music.note", "headphones",
        "camera", "photo", "film", "gamecontroller", "gift", "cart", "creditcard",
        "chart.bar", "hammer", "wrench.and.screwdriver", "gearshape", "terminal", "chevron.left.forwardslash.chevron.right",
        "desktopcomputer", "envelope", "bubble.left", "newspaper", "fork.knife", "pawprint", "atom",
        "brain", "sparkles", "trophy", "mountain.2", "building.2", "archivebox", "lock", "magnifyingglass",
    ]

    /// Les symboles dont le nom contient tous les mots cherchés (sans tenir compte des majuscules ; les points du nom
    /// valent des espaces). Une recherche vide rend tout le catalogue.
    public static func search(_ query: String) -> [String] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return all }
        return all.filter { name in
            let n = name.replacingOccurrences(of: ".", with: " ")
            return words.allSatisfy { n.contains($0) }
        }
    }
}
