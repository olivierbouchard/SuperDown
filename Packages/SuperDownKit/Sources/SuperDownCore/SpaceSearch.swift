import Darwin
import Foundation

/// Chercher un texte dans toutes les pages d'un Space (issue #15) : chaque ligne qui le contient, avec son numéro et un
/// extrait, et les pages dont le nom le contient. Aucun index n'est gardé (décision du 2026-10-17) : les pages sont lues une à une au moment de chercher, et
/// chaque texte est oublié dès qu'il a été parcouru. Spotlight ne sert pas à choisir les pages à lire : il ne trouve pas
/// une suite de mots (« une tablette »), ne voit pas une page enregistrée à l'instant, ni un dossier qu'il n'indexe pas.
///
/// Règles :
/// - sans tenir compte de la casse ni des accents (« eleve » trouve « Élève ») ;
/// - une seule correspondance par ligne (la première), lignes numérotées à partir de 1 ; les fins de ligne sont `\n`,
///   `\r\n` et `\r`, comme dans `TextLines` ;
/// - l'en-tête YAML de la page n'est pas cherché : il n'est jamais affiché ;
/// - une page dont seul le nom (celui du fichier, sans extension) correspond est rendue sans ligne ; elle compte pour
///   un résultat dans la limite ;
/// - l'extrait commence après les marques de début de ligne (titre, puce, numéro, case à cocher, citation) ;
/// - les positions sont celles du texte de l'éditeur (UTF-16, sans la marque BOM du début du fichier) ;
/// - les fichiers cachés, les fichiers qui ne sont pas des pages, illisibles ou pas en UTF-8 sont ignorés, de même
///   que ceux qui ne sont pas sur le disque (iCloud, Nextcloud : le lire le téléchargerait).
public enum SpaceSearch {
    /// Une ligne trouvée.
    public struct Hit: Equatable, Sendable {
        /// Numéro de la ligne, à partir de 1.
        public let line: Int
        /// La ligne sans ses espaces ni ses marques de début, raccourcie autour du mot trouvé (« … » aux coupures).
        public let excerpt: String
        /// Le mot trouvé dans `excerpt`.
        public let highlight: NSRange
        /// Le mot trouvé dans le texte de la page.
        public let range: NSRange
    }

    /// Au plus tant de lignes trouvées pour une recherche : la liste reste lisible et la mémoire bornée.
    public static let limit = 500
    /// Longueur de l'extrait (en UTF-16, sans les « … »).
    static let excerptLength = 120
    /// Ce qu'on garde au plus avant le mot trouvé quand la ligne est longue.
    static let contextBefore = 30

    /// Le texte cherché, sans les espaces autour (vide : rien à chercher).
    public static func normalized(_ query: String) -> String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Les lignes de `text` qui contiennent `query`, au plus `max`.
    public static func hits(in text: NSString, query: String, max: Int = .max) -> [Hit] {
        let q = normalized(query)
        guard !q.isEmpty, max > 0 else { return [] }
        let length = text.length
        var lines: TextLines?
        var from = 0
        if text.hasPrefix("---") {
            let l = TextLines(text)
            lines = l
            if let closing = PageHeader.closingLine(l) { from = l.nextStarts[closing] }
        }
        var out: [Hit] = []
        while from < length {
            let r = text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive],
                               range: NSRange(location: from, length: length - from))
            guard r.location != NSNotFound else { break }
            // Les lignes ne sont calculées qu'à la première correspondance : une page sans le mot n'en paie pas le prix.
            let l = lines ?? TextLines(text)
            lines = l
            let line = l.line(containing: r.location)
            out.append(hit(r, line: line, lines: l))
            if out.count >= max { break }
            from = l.nextStarts[line]
            if from <= r.location { break }
        }
        return out
    }

    static func hit(_ r: NSRange, line: Int, lines: TextLines) -> Hit {
        let text = lines.string
        var start = lines.starts[line]
        let end = lines.contentEnds[line]
        while start < r.location, [0x20, 0x09].contains(text.character(at: start)) { start += 1 }
        start = afterBlockMarkers(text, from: start, limit: r.location)
        var prefix = ""
        if r.location - start > contextBefore {
            // Couper juste après une espace si possible, sinon au milieu d'un mot.
            var cut = r.location - contextBefore
            let space = text.range(of: " ", options: [], range: NSRange(location: cut, length: r.location - cut))
            if space.location != NSNotFound, space.location + 1 < r.location { cut = space.location + 1 }
            start = text.rangeOfComposedCharacterSequence(at: cut).location
            if start < cut { start = NSMaxRange(text.rangeOfComposedCharacterSequence(at: cut)) }
            prefix = "…"
        }
        var stop = end
        var suffix = ""
        if stop - start > excerptLength {
            stop = Swift.max(NSMaxRange(r), start + excerptLength)
            if stop < end {
                stop = text.rangeOfComposedCharacterSequence(at: stop).location
                suffix = "…"
            } else {
                stop = end
            }
        }
        let body = text.substring(with: NSRange(location: start, length: stop - start))
        let highlight = NSRange(location: (prefix as NSString).length + r.location - start,
                                length: Swift.min(r.length, stop - r.location))
        return Hit(line: line + 1, excerpt: prefix + body + suffix, highlight: highlight, range: r)
    }

    /// Le nom de la page (celui du fichier, sans extension) contient `query`, sans tenir compte de la casse ni des accents.
    public static func nameMatches(_ url: URL, query: String) -> Bool {
        let q = normalized(query)
        guard !q.isEmpty else { return false }
        let name = url.deletingPathExtension().lastPathComponent as NSString
        return name.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]).location != NSNotFound
    }

    /// La position après les marques markdown de début de ligne et leurs espaces : citations `>` (même imbriquées), puis
    /// un titre (`#` à `######`) ou une puce (`-`, `*`, `+`, `1.`, `1)`) suivie d'une case à cocher (`[ ]`, `[x]`).
    /// Une marque n'est enlevée que si elle finit avant `limit` (le mot trouvé) : celle qui contient le mot reste.
    static func afterBlockMarkers(_ text: NSString, from start: Int, limit: Int) -> Int {
        func char(_ k: Int) -> unichar? { k < limit ? text.character(at: k) : nil }
        func isSpace(_ k: Int) -> Bool { char(k) == 0x20 || char(k) == 0x09 }
        func skipSpaces(_ k: Int) -> Int {
            var k = k
            while isSpace(k) { k += 1 }
            return k
        }
        var i = start
        while char(i) == 0x3E { i = skipSpaces(i + 1) } // >
        var j = i
        while char(j) == 0x23 { j += 1 } // #
        if j > i { return j - i <= 6 && isSpace(j) ? skipSpaces(j) : i }
        if let c = char(i), [0x2D, 0x2A, 0x2B].contains(c), isSpace(i + 1) { // - * +
            j = i + 1
        } else {
            j = i
            while let c = char(j), c >= 0x30, c <= 0x39, j - i < 9 { j += 1 }
            guard j > i, let c = char(j), c == 0x2E || c == 0x29, isSpace(j + 1) else { return i } // . )
            j += 1
        }
        i = skipSpaces(j)
        if char(i) == 0x5B, let c = char(i + 1), [0x20, 0x78, 0x58].contains(c), char(i + 2) == 0x5D, isSpace(i + 3) { // [ ] [x]
            i = skipSpaces(i + 3)
        }
        return i
    }

    /// Les pages sous ces dossiers, dossier par dossier, chacune rangée par son chemin. `shouldStop` arrête la liste
    /// (rendue vide) : le texte cherché a changé.
    public static func pages(in roots: [URL], shouldStop: () -> Bool = { false }) -> [URL] {
        roots.flatMap { root in
            Library.allPages(under: root, shouldStop: shouldStop).sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
    }

    /// Le texte d'une page tel que l'éditeur le lit (sans la marque BOM), ou `nil` : illisible, pas en UTF-8, ou pas
    /// sur le disque (fichier d'iCloud ou de Nextcloud pas encore téléchargé).
    public static func readPage(_ url: URL) -> NSString? {
        var st = stat()
        if lstat(url.path, &st) == 0, st.st_flags & UInt32(SF_DATALESS) != 0 { return nil }
        guard let data = try? Data(contentsOf: url) else { return nil }
        // `NSString` retire lui-même la marque BOM du début, et refuse ce qui n'est pas de l'UTF-8.
        return NSString(data: data, encoding: NSUTF8StringEncoding)
    }

    /// Cherche `query` dans les pages sous `roots`, **lues au fil du parcours** (2026-12-08) : dans un Space de code
    /// (≈ 1,5 million d'éléments), lister toutes les pages avant d'en lire une laissait la liste des résultats vide
    /// pendant tout le parcours (23 s mesurées). Même ordre que `pages(in:)`, mêmes règles que `search(_:in:)` ;
    /// `shouldStop` arrête aussi le parcours des dossiers.
    @discardableResult
    public static func search(_ query: String, under roots: [URL], limit: Int = limit, shouldStop: () -> Bool,
                              found: (URL, [Hit]) -> Void) -> Bool {
        guard !normalized(query).isEmpty else { return false }
        var remaining = limit
        var truncated = false
        forEachPage(in: roots, shouldStop: shouldStop) { url in
            truncated = search(query, in: [url], limit: remaining, shouldStop: { false }) { u, hits in
                remaining -= Swift.max(hits.count, 1)
                found(u, hits)
            }
            return !truncated
        }
        return truncated
    }

    /// Chaque page sous ces dossiers, dans l'ordre de `pages(in:)`, sans liste complète : dossier par dossier, chaque
    /// dossier rangé par chemin, ses sous-dossiers parcourus à leur place. Comme `Library.allPages` : sans dossiers sautés
    /// (`SpaceWalk`), sans fichiers ni
    /// dossiers cachés, sans le contenu des paquets, sans suivre les liens. `body` rend `false` pour s'arrêter ;
    /// `shouldStop` est regardé à chaque dossier et tous les 64 éléments.
    static func forEachPage(in roots: [URL], shouldStop: () -> Bool, _ body: (URL) -> Bool) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        var seen = 0
        /// `false` : arrêté.
        func walk(_ folder: URL) -> Bool {
            if shouldStop() { return false }
            guard let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                            options: [.skipsHiddenFiles]) else { return true }
            // Rangés par nom (le reste du chemin est commun) ; un dossier est rangé comme le chemin de ce qu'il contient
            // (« Projet/… ») : `Projet.md` passe avant les pages de `Projet/`, comme dans la liste rangée par chemins
            // complets. Un lien n'est pas un dossier (`isDirectory` ne le suit pas) : il n'est pas suivi.
            let entries = items.compactMap { url -> (url: URL, folder: Bool, key: String)? in
                let v = try? url.resourceValues(forKeys: Set(keys))
                let folder = v?.isDirectory == true && v?.isPackage != true
                let name = url.lastPathComponent
                if folder, SpaceWalk.skips(folderAt: url) { return nil }
                return (url, folder, folder ? name + "/" : name)
            }.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            for e in entries {
                seen += 1
                if seen % 64 == 0, shouldStop() { return false }
                if e.folder {
                    if !walk(e.url) { return false }
                } else if Library.isPage(e.url), !body(e.url) {
                    return false
                }
            }
            return true
        }
        for root in roots where walk(root) == false { return }
    }

    /// Cherche `query` dans `pages`, dans l'ordre, et rend les lignes trouvées page par page (`found`). Avant chaque
    /// page, `shouldStop` peut arrêter la recherche (le texte cherché a changé). Rend `true` si la limite a coupé des
    /// résultats.
    @discardableResult
    public static func search(_ query: String, in pages: [URL], limit: Int = limit, shouldStop: () -> Bool,
                              found: (URL, [Hit]) -> Void) -> Bool {
        let q = normalized(query)
        guard !q.isEmpty else { return false }
        var remaining = limit
        for url in pages {
            if shouldStop() { return false }
            let byName = nameMatches(url, query: q)
            let page = autoreleasepool { () -> [Hit] in
                guard let text = readPage(url) else { return [] }
                return hits(in: text, query: q, max: remaining + 1)
            }
            guard byName || !page.isEmpty else { continue }
            // Une page trouvée seulement par son nom compte pour un résultat.
            let count = Swift.max(page.count, 1)
            if count > remaining {
                if remaining > 0 { found(url, Array(page.prefix(remaining))) }
                return true
            }
            remaining -= count
            found(url, page)
        }
        return false
    }
}
