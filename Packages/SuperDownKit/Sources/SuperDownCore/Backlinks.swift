import Foundation

/// Un lien entrant (Q143) : une page du Space qui pointe vers la page ouverte.
public struct Backlink: Equatable, Sendable {
    /// La page d'où part le lien.
    public var page: URL
    /// Le texte visible du premier lien de cette page vers la page ouverte (dans le texte de `page`).
    public var range: NSRange
    /// Sa ligne (0 = la première).
    public var line: Int
    /// La ligne du lien telle que l'éditeur l'affiche (symboles markdown cachés), sur une ligne, tronquée autour du
    /// lien.
    public var excerpt: String

    public init(page: URL, range: NSRange, line: Int, excerpt: String) {
        self.page = page
        self.range = range
        self.line = line
        self.excerpt = excerpt
    }
}

/// Les liens entrants d'une page (Q143) : les pages du Space qui pointent vers elle, par `[[nom]]` (même règle que
/// le ⌘-clic : `WikiLinks`, alias `|` et `#titre` compris, sans tenir compte de la casse) ou par un lien markdown
/// relatif (`[x](../page.md#titre)`, même règle que `PageLinks`). Le code, les images et les liens d'une page vers
/// elle-même ne comptent pas.
///
/// Calculé à la demande, sans index : chaque appel relit le Space, borné comme les autres parcours
/// (`PageTypeIndex.scanLimit` éléments vus). Une page n'est analysée que si son texte contient le nom de la page
/// visée. Rien n'est jamais écrit. Lit le disque : hors du fil principal.
public enum Backlinks {
    /// Longueur de l'extrait (en caractères UTF-16), sans les « … ».
    public static let excerptLength = 160
    /// Combien de caractères au plus avant le lien quand la ligne est coupée au début.
    static let excerptLead = 40

    /// Une entrée par page (son premier lien), rangées par nom de page puis par chemin ; `nil` si `shouldStop` a
    /// répondu oui. Hors d'un Space (`roots` vide) : rien.
    public static func find(to target: URL, roots: [URL], limit: Int = PageTypeIndex.scanLimit,
                            shouldStop: () -> Bool = { false }) -> [Backlink]? {
        guard !roots.isEmpty else { return [] }
        guard let pages = Library.allPages(under: roots, limit: limit, shouldStop: shouldStop) else { return nil }
        let targetID = fileID(target)
        func isTarget(_ url: URL) -> Bool {
            if url.standardizedFileURL.path == target.standardizedFileURL.path { return true }
            guard let targetID, url.lastPathComponent.caseInsensitiveCompare(target.lastPathComponent) == .orderedSame
            else { return false }
            return fileID(url).map { $0.isEqual(targetID) } ?? false
        }
        let stem = target.deletingPathExtension().lastPathComponent
        let stemKey = WikiLinks.normalized(stem)
        let sameStem = pages.filter { WikiLinks.normalized($0.deletingPathExtension().lastPathComponent) == stemKey }
        // Le `name:` de l'en-tête ne vaut que si aucun fichier ne porte ce nom (règle de `WikiLinks`).
        let headerName = WikiLinks.headerName(of: target)
        let headerKey = headerName.map(WikiLinks.normalized).flatMap { key in
            key.isEmpty || key == stemKey
                || pages.contains { WikiLinks.normalized($0.deletingPathExtension().lastPathComponent) == key } ? nil : key
        }
        var headerOwners: [URL]?
        func ownersOfHeaderName() -> [URL] {
            if let headerOwners { return headerOwners }
            let found = pages.filter { url in autoreleasepool { WikiLinks.headerName(of: url).map(WikiLinks.normalized) == headerKey } }
            headerOwners = found
            return found
        }
        // Ce que le texte d'une page doit contenir pour être analysé (sans casse ; `%20` pour un lien relatif).
        var needles = [stem]
        if let encoded = stem.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), encoded != stem { needles.append(encoded) }
        if let headerName, headerKey != nil { needles.append(headerName.trimmingCharacters(in: .whitespaces)) }

        var out: [Backlink] = []
        for (i, page) in pages.enumerated() {
            if i % 16 == 0, shouldStop() { return nil }
            if isTarget(page) { continue }
            let found: Backlink? = autoreleasepool {
                guard let text = SpaceSearch.readPage(page),
                      needles.contains(where: { text.range(of: $0, options: .caseInsensitive).location != NSNotFound })
                else { return nil }
                let a = Analyzer.analyze(text)
                for span in a.spans.sorted(by: { $0.range.location < $1.range.location }) {
                    let hit: Bool
                    switch span.style {
                    case .wikiLink(let name):
                        let key = WikiLinks.normalized(name)
                        let parts = WikiLinks.components(name)
                        // `[[dossier/nom]]` : la fin du chemin (règle de `WikiLinks`).
                        let byPath = parts.count > 1 && parts.last == stemKey
                            ? pages.filter { WikiLinks.matches(parts, WikiLinks.relativeComponents($0, roots: roots)) } : []
                        if !byPath.isEmpty {
                            hit = isTarget(WikiLinks.closest(byPath, to: page))
                        } else if key == stemKey, !sameStem.isEmpty {
                            hit = isTarget(WikiLinks.closest(sameStem, to: page))
                        } else if let headerKey, key == headerKey {
                            let owners = ownersOfHeaderName()
                            hit = !owners.isEmpty && isTarget(WikiLinks.closest(owners, to: page))
                        } else {
                            hit = false
                        }
                    case .link(let link):
                        hit = PageLinks.spacePage(for: link, page: page, spaceRoots: roots).map(isTarget) ?? false
                    default:
                        hit = false
                    }
                    if hit { return backlink(span.range, in: a, page: page) }
                }
                return nil
            }
            if let found { out.append(found) }
        }
        return out.sorted {
            let a = $0.page.deletingPathExtension().lastPathComponent, b = $1.page.deletingPathExtension().lastPathComponent
            let c = a.localizedStandardCompare(b)
            return c != .orderedSame ? c == .orderedAscending : $0.page.path < $1.page.path
        }
    }

    static func fileID(_ url: URL) -> NSObjectProtocol? {
        (try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObjectProtocol
    }

    /// L'entrée d'un lien : sa ligne, et l'extrait de cette ligne tel que l'éditeur l'affiche.
    static func backlink(_ range: NSRange, in a: Analysis, page: URL) -> Backlink {
        let lines = a.lines
        let l = lines.line(containing: range.location)
        let start = lines.starts[l] + a.styles[l].prefix
        let end = max(start, lines.contentEnds[l] - a.styles[l].suffix)
        let chars = a.visibleCharacters(NSRange(location: start, length: end - start))
        var units = chars.map(\.char)
        // Une tabulation ou un retour dans un tableau : un espace.
        for k in units.indices where units[k] == 0x09 || units[k] == 0x0D || units[k] == 0x0A { units[k] = 0x20 }
        let at = chars.firstIndex { $0.at >= range.location } ?? 0
        var from = 0
        var prefix = ""
        if at > excerptLead, units.count > excerptLength {
            from = at - excerptLead
            // Au début d'un mot si possible.
            if let space = units[from..<at].firstIndex(of: 0x20) { from = space + 1 }
            prefix = "…"
        }
        var to = units.count
        var suffix = ""
        if to - from > excerptLength {
            to = from + excerptLength
            suffix = "…"
        }
        let text = String(utf16CodeUnits: Array(units[from..<to]), count: to - from)
            .trimmingCharacters(in: .whitespaces)
        return Backlink(page: page, range: range, line: l, excerpt: prefix + text + suffix)
    }
}
