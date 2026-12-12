import Foundation

/// Le contenu du menu « / » et sa recherche (comportement de Notion, `markdowneditor/docs/menu-slash.md`).
public enum SlashMenu {
    public enum Action: Equatable, Sendable {
        case block(BlockType)
        case turnInto(BlockType)
        case duplicate
        case delete
        /// Un sélecteur de fichier (images seulement), puis l'image ajoutée comme un glisser.
        case image
        /// Un tableau de 3 colonnes × 2 lignes (`EditRules.insertTable`).
        case table
        /// Un bloc d'équation LaTeX (`$$…$$`).
        case equation
        /// Une équation LaTeX dans le texte (`$…$`).
        case inlineEquation
        /// Un encadré `> [!NOTE]` (`EditRules.insertCallout`).
        case callout
        /// Une note de bas de page : `[^n]` au curseur, `[^n]: ` en fin de texte (`Footnotes.insertion`).
        case footnote
    }

    public struct Item: Equatable, Sendable, Identifiable {
        public let id: String
        /// Nom anglais (clé de traduction) et description courte.
        public let title: String
        public let subtitle: String
        /// Groupe affiché quand rien n'est encore tapé.
        public let group: String
        /// Raccourci markdown affiché à droite.
        public let hint: String
        /// Noms de recherche : alias de Notion et équivalents français.
        public let aliases: [String]
        public let action: Action
        /// N'apparaît que dans les résultats d'une recherche.
        public let searchOnly: Bool
    }

    static func block(_ id: String, _ title: String, _ subtitle: String, _ group: String, _ hint: String,
                      _ aliases: [String], _ type: BlockType, searchOnly: Bool = false) -> Item {
        Item(id: id, title: title, subtitle: subtitle, group: group, hint: hint, aliases: aliases,
             action: .block(type), searchOnly: searchOnly)
    }

    public static let blocks: [Item] = [
        block("text", "Text", "Just start writing with plain text", "Basic blocks", "", ["text", "plain", "texte", "paragraphe"], .text),
        block("h1", "Heading 1", "Big section heading", "Basic blocks", "#", ["h1", "#", "heading1", "titre1", "titre 1"], .heading1),
        block("h2", "Heading 2", "Medium section heading", "Basic blocks", "##", ["h2", "##", "heading2", "titre2", "titre 2"], .heading2),
        block("h3", "Heading 3", "Small section heading", "Basic blocks", "###", ["h3", "###", "heading3", "titre3", "titre 3"], .heading3),
        block("h4", "Heading 4", "Smaller heading", "Basic blocks", "####", ["h4", "####", "titre4", "titre 4"], .heading4, searchOnly: true),
        block("h5", "Heading 5", "Smaller heading", "Basic blocks", "#####", ["h5", "#####", "titre5", "titre 5"], .heading5, searchOnly: true),
        block("h6", "Heading 6", "Smallest heading", "Basic blocks", "######", ["h6", "######", "titre6", "titre 6"], .heading6, searchOnly: true),
        block("bulleted", "Bulleted list", "Create a simple bulleted list", "Basic blocks", "-", ["bullet", "bulleted", "list", "puces", "liste"], .bulleted),
        block("numbered", "Numbered list", "Create a list with numbering", "Basic blocks", "1.", ["num", "numbered", "ordered", "numerotee", "liste numerotee"], .numbered),
        block("todo", "To-do list", "Track tasks with a to-do list", "Basic blocks", "[]", ["todo", "to-do", "task", "check", "tache", "taches", "tâche", "tâches", "case"], .todo),
        block("toggle", "Toggle List", "Toggles can hide and show content inside", "Basic blocks", ">", ["toggle", "toggle list", "repliable", "bloc repliable", ">"], .toggle),
        block("quote", "Quote", "Capture a quote", "Basic blocks", "\"", ["quote", "citation", "\""], .quote),
        block("divider", "Divider", "Visually divide blocks", "Basic blocks", "---", ["div", "divider", "hr", "line", "separateur", "ligne"], .divider),
        block("code", "Code", "Capture a code snippet", "Basic blocks", "```", ["code", "snippet"], .code),
    ]

    /// Le tableau, avec les blocs de base (comme le « Simple table » de Notion), mais pas un type de bloc à
    /// « transformer en ».
    public static let table = Item(id: "table", title: "Table", subtitle: "Add a simple table", group: "Basic blocks", hint: "",
                                   aliases: ["table", "tableau", "simple table", "grid", "grille"], action: .table, searchOnly: false)

    /// L'encadré (« Callout » de Notion), avec les blocs de base : `> [!NOTE]` de GitHub.
    public static let callout = Item(id: "callout", title: "Callout", subtitle: "Make writing stand out", group: "Basic blocks",
                                     hint: "", aliases: ["callout", "encadre", "alert", "admonition", "note", "avertissement"],
                                     action: .callout, searchOnly: false)

    /// Les médias : une image choisie dans un fichier.
    public static let media: [Item] = [
        Item(id: "image", title: "Image", subtitle: "Upload an image from a file", group: "Media", hint: "",
             aliases: ["image", "img", "picture", "photo", "illustration"], action: .image, searchOnly: false),
    ]

    /// Les blocs avancés : équations mathématiques LaTeX (bloc et dans le texte).
    public static let advanced: [Item] = [
        Item(id: "equation", title: "Block equation", subtitle: "Display a standalone math equation", group: "Advanced", hint: "$$",
             aliases: ["equation", "math", "latex", "block equation", "bloc equation", "formule", "formule math", "$$"], action: .equation, searchOnly: false),
        Item(id: "inline-equation", title: "Inline equation", subtitle: "Insert a math equation in text", group: "Advanced", hint: "$",
             aliases: ["inline-equation", "inline equation", "inline math", "inline latex", "inline", "equation dans le texte", "math en ligne", "$"], action: .inlineEquation, searchOnly: false),
        Item(id: "footnote", title: "Footnote", subtitle: "Add a numbered note at the end of the page", group: "Advanced", hint: "[^1]",
             aliases: ["footnote", "note de bas de page", "bas de page", "reference", "référence", "citation source", "[^"],
             action: .footnote, searchOnly: false),
    ]

    public static let actions: [Item] = [
        Item(id: "duplicate", title: "Duplicate", subtitle: "Copy this block below", group: "Actions", hint: "⌘D",
             aliases: ["duplicate", "copy", "dupliquer", "copier"], action: .duplicate, searchOnly: true),
        Item(id: "delete", title: "Delete", subtitle: "Remove this block", group: "Actions", hint: "",
             aliases: ["delete", "remove", "supprimer", "effacer"], action: .delete, searchOnly: true),
    ]

    /// « Turn into » : les types de bloc, cherchés par `/turn…` (ou `/transformer…`).
    public static let turnInto: [Item] = blocks.filter { $0.action != .block(.divider) }.map {
        guard case .block(let t) = $0.action else { return $0 }
        return Item(id: "turn-" + $0.id, title: "Turn into " + $0.title, subtitle: $0.subtitle, group: "Turn into",
                    hint: $0.hint, aliases: $0.aliases, action: .turnInto(t), searchOnly: true)
    }

    /// Le menu pour le texte tapé après « / ». `title` traduit le nom d'un élément. `recent` : identifiants des
    /// derniers éléments choisis (présentés d'abord, en « Suggestions », quand rien n'est tapé).
    public static func filter(_ query: String, title: (String) -> String = { $0 }, recent: [String] = []) -> [Item] {
        let q = normalize(query)
        if q.isEmpty {
            let suggestions = recent.compactMap { id in blocks.first { $0.id == id } }.prefix(3).map {
                Item(id: $0.id, title: $0.title, subtitle: $0.subtitle, group: "Suggestions", hint: $0.hint,
                     aliases: $0.aliases, action: $0.action, searchOnly: false)
            }
            return suggestions + blocks.filter { !$0.searchOnly } + [table, callout] + media + advanced
        }
        for prefix in ["turn into", "turninto", "turn", "transformer en", "transformer"] where q.hasPrefix(prefix) {
            let rest = String(q.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            return rank(turnInto, rest, title: title, stripPrefix: true)
        }
        return rank(blocks + [table, callout] + media + advanced + actions, q, title: title, stripPrefix: false, accented: accented(query))
    }

    /// La recherche telle que tapée, si elle a des accents (« tâ ») : un alias écrit avec ces accents passe devant.
    static func accented(_ query: String) -> String? {
        let raw = query.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/").union(.whitespaces))
        return raw == normalize(query) ? nil : raw
    }

    private static func rank(_ items: [Item], _ q: String, title: (String) -> String, stripPrefix: Bool, accented: String? = nil) -> [Item] {
        if q.isEmpty { return items }
        var scored: [(Int, Int, Item)] = []
        for (i, item) in items.enumerated() {
            let base = stripPrefix ? item.title.replacingOccurrences(of: "Turn into ", with: "") : item.title
            let names = [normalize(title(base)), normalize(base)]
            let aliases = item.aliases.map(normalize)
            var score: Int?
            if let accented, item.aliases.contains(where: { $0.hasPrefix(accented) }) { score = -1 }
            else if aliases.contains(q) { score = 0 }
            else if names.contains(where: { $0.hasPrefix(q) }) { score = 1 }
            else if names.contains(where: { $0.split(separator: " ").contains { $0.hasPrefix(q) } }) { score = 2 }
            else if aliases.contains(where: { $0.hasPrefix(q) }) { score = 3 }
            else if names.contains(where: { $0.contains(q) }) { score = 4 }
            if let score { scored.append((score, i, item)) }
        }
        return scored.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }

    /// Minuscules, sans accents, sans `/`.
    static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/").union(.whitespaces))
    }
}
