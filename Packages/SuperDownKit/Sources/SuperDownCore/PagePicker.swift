import Foundation

/// Une page proposée par la liste de `[[` : son nom (le fichier sans extension), la page que `[[nom]]` ouvrira et son
/// dossier, relatif au Space (`""` à la racine), affiché à côté du nom.
public struct PageChoice: Equatable, Sendable {
    public let name: String
    public let url: URL
    public let folder: String

    public init(name: String, url: URL, folder: String) {
        self.name = name
        self.url = url
        self.folder = folder
    }
}

/// La liste de choix qui s'ouvre quand on tape `[[` (audit MD-7, Q109), comme dans Obsidian : les pages du Space,
/// filtrées par le texte tapé ensuite ; le choix écrit `[[nom]]`.
///
/// Rien n'est gardé entre deux ouvertures (pas d'index) : la liste est lue à l'ouverture, hors du fil principal,
/// bornée comme les autres parcours du Space.
public enum PagePicker {
    /// Le nombre de pages montrées au plus.
    public static let maxShown = 50
    /// Le texte tapé après `[[` au-delà duquel la liste se ferme.
    static let maxQuery = 120

    /// Les pages du Space, une par nom (sans tenir compte de la casse), triées par nom. Plusieurs pages du même nom :
    /// celle que `[[nom]]` ouvre (`WikiLinks` : le dossier de la page, sinon la moins profonde). Les noms qu'un
    /// `[[…]]` ne peut pas écrire (`[`, `]`, `|`, `#`) sont écartés. `nil` : arrêté par `shouldStop`.
    public static func list(roots: [URL], page: URL?, limit: Int = PageTypeIndex.scanLimit,
                            shouldStop: () -> Bool) -> [PageChoice]? {
        guard let pages = Library.allPages(under: roots, limit: limit, shouldStop: shouldStop) else { return nil }
        var byName: [String: [URL]] = [:]
        for url in pages {
            let name = url.deletingPathExtension().lastPathComponent
            guard !name.isEmpty, !name.contains(where: { "[]|#\n\r".contains($0) }) else { continue }
            let key = WikiLinks.normalized(name)
            byName[key, default: []].append(url)
        }
        let rootParts = roots.map { $0.standardizedFileURL.pathComponents }
        var out: [PageChoice] = []
        for urls in byName.values {
            let url = WikiLinks.closest(urls, to: page)
            let parts = url.standardizedFileURL.deletingLastPathComponent().pathComponents
            let root = rootParts.filter { parts.count >= $0.count && Array(parts.prefix($0.count)) == $0 }.max { $0.count < $1.count }
            let folder = root.map { parts.dropFirst($0.count).joined(separator: "/") } ?? ""
            out.append(PageChoice(name: url.deletingPathExtension().lastPathComponent, url: url, folder: folder))
        }
        return out.sorted { order($0.name, $1.name) }
    }

    static func order(_ a: String, _ b: String) -> Bool {
        a.localizedStandardCompare(b) == .orderedAscending
    }

    static func folded(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Les pages dont le nom contient `query` (sans tenir compte de la casse ni des accents) : d'abord celles dont le
    /// nom commence par le texte, puis celles où un mot commence par lui, puis les autres ; chaque groupe dans l'ordre
    /// reçu. Au plus `maxShown`.
    public static func filter(_ query: String, _ choices: [PageChoice]) -> [PageChoice] {
        let q = folded(query.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return Array(choices.prefix(maxShown)) }
        var groups: [[PageChoice]] = [[], [], []]
        for c in choices {
            let n = folded(c.name)
            guard let r = n.range(of: q) else { continue }
            if r.lowerBound == n.startIndex {
                groups[0].append(c)
            } else if let before = n[..<r.lowerBound].last, !before.isLetter, !before.isNumber {
                groups[1].append(c)
            } else {
                groups[2].append(c)
            }
        }
        return Array(groups.joined().prefix(maxShown))
    }

    /// Le texte tapé après le `[[` placé en `open`, jusqu'au curseur ; `nil` quand la liste doit se fermer : plus de
    /// `[[` à cette place, curseur avant sa fin, fin de ligne, ou `]`, `|`, `#`, `[` tapés (le lien est fini à la main,
    /// a un libellé ou vise un titre), ou texte trop long.
    public static func query(in text: NSString, open: Int, caret: Int) -> String? {
        guard open >= 0, open + 2 <= text.length, caret >= open + 2, caret <= text.length,
              text.character(at: open) == 0x5B, text.character(at: open + 1) == 0x5B else { return nil }
        let q = text.substring(with: NSRange(location: open + 2, length: caret - open - 2))
        guard q.count <= maxQuery, !q.contains(where: { "[]|#\n\r".contains($0) }) else { return nil }
        return q
    }

    /// Après une frappe, la place du `[[` qui ouvre la liste si les deux caractères avant le curseur sont `[[` et ne
    /// suivent ni un autre `[` ni `!` (une image `![[…]]`) ni `\` (crochet protégé).
    public static func opensList(in text: NSString, caret: Int) -> Int? {
        guard caret >= 2, caret <= text.length, text.character(at: caret - 1) == 0x5B, text.character(at: caret - 2) == 0x5B else { return nil }
        if caret >= 3, [0x5B, 0x21, 0x5C].contains(text.character(at: caret - 3)) { return nil }
        return caret - 2
    }

    /// Le texte écrit pour une page choisie.
    public static func insertion(_ name: String) -> String { "[[" + name + "]]" }
}
