import Foundation

/// Les liens markdown `[texte](autre.md)` vers une autre page (audit MD-7, Q109). Ce qu'ouvre ⌘-clic reste décidé
/// par `LinkPolicy` ; ici : la page du Space visée (pour griser un lien vers une page absente) et l'ancre `#titre`.
public enum PageLinks {
    /// La page du Space que vise un lien écrit comme un chemin (`autre.md`, `../dossier/page.md#titre`,
    /// `nom%20avec%20espaces.md`, `file:///…`), sans lire le disque : `nil` si ce n'est pas un chemin vers une page
    /// (`.md`, `.markdown`…) **à l'intérieur** d'un dossier du Space (le web, un autre fichier, une page hors du Space,
    /// une ancre seule, un document jamais enregistré).
    public static func spacePage(for link: String, page: URL?, spaceRoots: [URL]) -> URL? {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("#"), !spaceRoots.isEmpty else { return nil }
        let url: URL
        if let scheme = LinkPolicy.scheme(of: text) {
            guard scheme == "file", let u = URL(string: text) ?? text.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed)
                .flatMap(URL.init(string:)) else { return nil }
            url = URL(fileURLWithPath: u.path).standardizedFileURL
        } else {
            if text.lowercased().hasPrefix("www.") { return nil }
            guard let u = LinkPolicy.pathURL(text, page: page) else { return nil }
            url = u
        }
        guard LinkPolicy.pageExtensions.contains(url.pathExtension.lowercased()) else { return nil }
        let parts = url.pathComponents
        let inside = spaceRoots.contains { root in
            let r = root.standardizedFileURL.pathComponents
            return parts.count > r.count && Array(parts.prefix(r.count)) == r
        }
        return inside ? url : nil
    }

    /// L'ancre `#titre` d'un lien vers une page (ou d'un lien `#titre` seul), `%20` décodé ; `nil` sans ancre, et pour
    /// une adresse du web (elle garde la sienne).
    public static func anchor(of link: String) -> String? {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if let scheme = LinkPolicy.scheme(of: text), scheme != "file" { return nil }
        guard let hash = text.firstIndex(of: "#") else { return nil }
        let raw = String(text[text.index(after: hash)...])
        let fragment = (raw.removingPercentEncoding ?? raw).trimmingCharacters(in: .whitespaces)
        return fragment.isEmpty ? nil : fragment
    }
}

/// Les ancres des titres d'une page, comme GitHub (`## Mon titre` → `#mon-titre`, deuxième « Mon titre » →
/// `#mon-titre-1`) ; un lien écrit à la façon d'Obsidian (`#Mon titre`) est trouvé aussi.
public enum HeadingAnchors {
    /// L'ancre GitHub d'un texte : minuscules, lettres, chiffres, `-` et `_` gardés, espaces changés en `-`, le reste
    /// enlevé.
    public static func slug(_ text: String) -> String {
        var out = ""
        for ch in text.lowercased() {
            if ch == " " { out.append("-") } else if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" { out.append(ch) }
        }
        return out
    }

    /// Le début du texte (après `## `) du titre que vise `fragment`, ou `nil`. Le texte du titre est son texte
    /// visible (sans `**`, sans l'adresse d'un lien).
    public static func location(of fragment: String, in a: Analysis) -> Int? {
        let wanted = slug(fragment.trimmingCharacters(in: .whitespaces)).precomposedStringWithCanonicalMapping
        guard !wanted.isEmpty else { return nil }
        var seen: [String: Int] = [:]
        let lines = a.lines
        for l in 0..<lines.count {
            guard case .heading = a.styles[l].kind else { continue }
            let start = lines.starts[l] + a.styles[l].prefix
            let end = lines.contentEnds[l] - a.styles[l].suffix
            guard end >= start else { continue }
            let chars = a.visibleCharacters(NSRange(location: start, length: end - start)).map(\.char)
            let base = slug(String(utf16CodeUnits: chars, count: chars.count).trimmingCharacters(in: .whitespaces))
                .precomposedStringWithCanonicalMapping
            let n = seen[base, default: 0]
            seen[base] = n + 1
            let unique = n == 0 ? base : "\(base)-\(n)"
            if unique == wanted { return start }
        }
        return nil
    }
}
