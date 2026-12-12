import Foundation

/// Trouve la page d'un lien `[[nom]]` dans un Space (issue #15) : la page dont le fichier s'appelle `nom.md`, sinon
/// celle dont l'en-tête YAML a `name: nom` ; sans tenir compte de la casse. `[[dossier/nom]]` (Q152, 2/11) : la page dont le
/// chemin, depuis son dossier du Space, finit par `dossier/nom` (comme Obsidian). Plusieurs pages possibles : celle du
/// dossier de la page d'où part le lien, sinon la moins profonde, sinon la première par ordre alphabétique.
///
/// Rien n'est gardé en mémoire (pas d'index) : chaque recherche relit le Space. Les en-têtes ne sont lus que si un
/// nom n'a pas de fichier à son nom, et seulement jusqu'à leur clôture. Aucun fichier n'est jamais écrit. Lit le
/// disque : à appeler hors du fil principal pour un grand Space.
public enum WikiLinks {
    /// Taille au-delà de laquelle un en-tête n'est plus lu (une page sans clôture n'est pas lue en entier).
    static let headerLimit = 64 * 1024

    /// La syntaxe : `[[nom]]`, `[[nom#titre]]`, `[[nom|libellé]]` (pas `![[…]]`, une image) ; le nom est le premier groupe.
    static let syntax = try! NSRegularExpression(pattern: #"(?<!!)\[\[([^\[\]\n|#]+)(#[^\[\]\n|]*)?(?:\|([^\[\]\n]*))?\]\]"#)

    public static func find(_ name: String, page: URL?, roots: [URL]) -> URL? {
        find([name], page: page, roots: roots)[name]
    }

    /// Plusieurs noms en une seule lecture du Space : le résultat n'a que les noms trouvés.
    public static func find(_ names: Set<String>, page: URL?, roots: [URL]) -> [String: URL] {
        find(names, page: page, roots: roots, shouldStop: { false }) ?? [:]
    }

    /// La même recherche, bornée comme le parcours des types (au plus `limit` éléments vus dans le Space ; une page plus
    /// loin n'est pas trouvée) et arrêtée (`nil`) dès que `shouldStop` répond oui.
    public static func find(_ names: Set<String>, page: URL?, roots: [URL], limit: Int = PageTypeIndex.scanLimit,
                            shouldStop: () -> Bool) -> [String: URL]? {
        var wanted: [String: [String]] = [:]
        for name in names {
            let key = normalized(name)
            if !key.isEmpty { wanted[key, default: []].append(name) }
        }
        guard !wanted.isEmpty, !roots.isEmpty else { return [:] }
        guard let pages = Library.allPages(under: roots, limit: limit, shouldStop: shouldStop) else { return nil }
        // `[[dossier/nom]]` : la fin du chemin de la page (depuis son dossier du Space).
        let paths = wanted.keys.filter { $0.contains("/") }.map { ($0, components($0)) }.filter { $0.1.count > 1 }
        var candidates: [String: [URL]] = [:]
        for url in pages {
            let key = normalized(url.deletingPathExtension().lastPathComponent)
            if wanted[key] != nil { candidates[key, default: []].append(url) }
            if !paths.isEmpty, case let rel = relativeComponents(url, roots: roots) {
                for (k, c) in paths where matches(c, rel) { candidates[k, default: []].append(url) }
            }
        }
        let missing = Set(wanted.keys).subtracting(candidates.keys)
        if !missing.isEmpty {
            for (i, url) in pages.enumerated() {
                if i % 64 == 0, shouldStop() { return nil }
                guard let name = autoreleasepool(invoking: { headerName(of: url).map(normalized) }), missing.contains(name) else { continue }
                candidates[name, default: []].append(url)
            }
        }
        var out: [String: URL] = [:]
        for (key, urls) in candidates {
            let url = closest(urls, to: page)
            for name in wanted[key] ?? [] { out[name] = url }
        }
        return out
    }

    static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping.lowercased()
    }

    /// Les parties d'un nom écrit avec un chemin (`dossier/nom` → `["dossier", "nom"]`), normalisées ; une seule pour
    /// un simple nom.
    static func components(_ name: String) -> [String] {
        name.split(separator: "/").map { normalized(String($0)) }.filter { !$0.isEmpty }
    }

    /// Le chemin d'une page depuis son dossier du Space, sans l'extension, normalisé (`["dossier", "nom"]`) ; le
    /// chemin entier si elle n'est sous aucun.
    static func relativeComponents(_ url: URL, roots: [URL]) -> [String] {
        let parts = url.standardizedFileURL.deletingPathExtension().pathComponents
        var start = 0
        for root in roots {
            let r = root.standardizedFileURL.pathComponents
            if parts.count > r.count, Array(parts.prefix(r.count)) == r { start = max(start, r.count) }
        }
        return parts[start...].map(normalized)
    }

    /// Le nom écrit avec un chemin (`components`) est la fin du chemin de la page (`relativeComponents`).
    static func matches(_ name: [String], _ page: [String]) -> Bool {
        name.count <= page.count && Array(page.suffix(name.count)) == name
    }

    static func closest(_ urls: [URL], to page: URL?) -> URL {
        let folder = page?.deletingLastPathComponent().standardizedFileURL.path
        func rank(_ url: URL) -> (Int, Int, String) {
            let u = url.standardizedFileURL
            return (u.deletingLastPathComponent().path == folder ? 0 : 1, u.pathComponents.count, u.path)
        }
        return urls.min { rank($0) < rank($1) }!
    }

    /// Le `name:` de l'en-tête d'une page, en ne lisant le fichier que jusqu'à la clôture de son en-tête.
    static func headerName(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var data = Data()
        while data.count < headerLimit {
            let chunk = (try? handle.read(upToCount: 4096)) ?? Data()
            let atEnd = chunk.isEmpty
            data += chunk
            let lines = TextLines(String(decoding: data, as: UTF8.self) as NSString)
            // Première ligne complète et autre chose que `---` : pas d'en-tête.
            if lines.count >= 2 || atEnd, lines.content(0) != "---" { return nil }
            if let closing = PageHeader.closingLine(lines), lines.hasTerminator(closing) || atEnd {
                return PageHeader.name(inHeader: lines.string.substring(to: lines.nextStarts[closing]))
            }
            if atEnd { return nil }
        }
        return nil
    }
}
