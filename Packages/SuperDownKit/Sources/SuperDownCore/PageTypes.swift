import Foundation

/// Le type d'une page (`type:`, ou `type:` en retrait sous `metadata:`) et sa description (`description:`), lus dans
/// son en-tête YAML (issue #15). Lecture seule : rien n'est jamais écrit. Mêmes règles de lecture que `icon` et
/// `cover` : une valeur qui n'est pas sur sa ligne (bloc, liste, dictionnaire en ligne) n'est pas lue.
extension PageHeader {
    /// Le type de la page : `type` au premier niveau, sinon `metadata.type`.
    public static func pageType(inHeader header: String) -> String? {
        scalar("type", inHeader: header) ?? scalar("type", under: "metadata", inHeader: header)
    }

    /// La description de la page, montrée en info-bulle dans la barre latérale : comme le type, `description` au
    /// premier niveau, sinon `metadata.description`.
    public static func pageDescription(inHeader header: String) -> String? {
        scalar("description", inHeader: header) ?? scalar("description", under: "metadata", inHeader: header)
    }

    /// La valeur simple de `key` au premier niveau de l'en-tête, ou, avec `parent`, parmi les clés en retrait juste
    /// sous `parent:` (pas plus profond). `nil` : absente, vide ou pas simple.
    static func scalar(_ key: String, under parent: String? = nil, inHeader text: String) -> String? {
        let lines = TextLines(text as NSString)
        guard let closing = closingLine(lines) else { return nil }
        guard let parent else { return scalar(key, indent: "", in: lines, lines: 1..<closing, closing: closing) }
        // `parent:` seul sur sa ligne (un commentaire permis), puis ses lignes en retrait.
        guard let p = (1..<closing).first(where: { rest(of: lines.content($0), key: parent, indent: "") != nil }),
              case let after = rest(of: lines.content(p), key: parent, indent: "")!.drop(while: { $0 == " " || $0 == "\t" }),
              after.isEmpty || after.first == "#" else { return nil }
        var end = p + 1
        var indent: String?
        while end < closing {
            let c = lines.content(end)
            let trimmed = c.drop(while: { $0 == " " || $0 == "\t" })
            if trimmed.isEmpty || trimmed.first == "#" { end += 1; continue }
            guard c.first == " " || c.first == "\t" else { break }
            if indent == nil { indent = String(c.prefix(c.count - trimmed.count)) }
            end += 1
        }
        guard let indent else { return nil }
        return scalar(key, indent: indent, in: lines, lines: (p + 1)..<end, closing: closing)
    }

    /// La première ligne `indent` + `key:` de `range` (exactement à ce retrait), et sa valeur si elle est simple.
    private static func scalar(_ key: String, indent: String, in lines: TextLines, lines range: Range<Int>, closing: Int) -> String? {
        for l in range {
            guard let rest = rest(of: lines.content(l), key: key, indent: indent) else { continue }
            let prefix = (indent + key + ":") as NSString
            let f = parse(rest: String(rest), line: l, lines: lines, closing: closing, restStart: lines.starts[l] + prefix.length)
            return f.complex ? nil : f.value
        }
        return nil
    }

    /// Ce qui suit `indent` + `key:` sur la ligne, ou `nil` si la ligne n'est pas cette clé à ce retrait.
    private static func rest(of line: String, key: String, indent: String) -> Substring? {
        let prefix = indent + key + ":"
        guard line.hasPrefix(prefix) else { return nil }
        let rest = line.dropFirst(prefix.count)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        return rest
    }

    /// Les premiers octets lus pour trouver l'en-tête, et le plus qu'on lise pour un en-tête long.
    static let headerFirstRead = 4096
    static let headerMaxRead = 65_536

    /// Le texte de l'en-tête d'un fichier (de `---` à la clôture et sa fin de ligne), lu dans ses premiers Ko sans
    /// lire le reste du fichier. `nil` : pas d'en-tête, pas de clôture dans les 64 premiers Ko, ou fichier illisible.
    public static func headerText(ofFileAt url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard var data = try? handle.read(upToCount: headerFirstRead), data.starts(with: Array("---".utf8)) else { return nil }
        if let h = header(in: data, complete: data.count < headerFirstRead) { return h }
        guard data.count == headerFirstRead, let more = try? handle.read(upToCount: headerMaxRead - headerFirstRead) else { return nil }
        data.append(more)
        return header(in: data, complete: data.count < headerMaxRead)
    }

    /// L'en-tête trouvé dans les octets lus. `complete` : tout le fichier est là (sinon une clôture sans fin de
    /// ligne, à la limite de lecture, peut être le début d'une ligne plus longue).
    /// Cherchée dans les octets (mêmes lignes que `TextLines` : `\n`, `\r\n` ou `\r`) : seul l'en-tête est décodé.
    private static func header(in data: Data, complete: Bool) -> String? {
        data.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> String? in
            let n = b.count
            /// La fin du texte de la ligne qui commence à `start`, et le début de la suivante.
            func line(from start: Int) -> (end: Int, next: Int)? {
                var i = start
                while i < n, b[i] != 0x0A, b[i] != 0x0D { i += 1 }
                guard i < n else { return complete ? (n, n) : nil }
                return (i, b[i] == 0x0D && i + 1 < n && b[i + 1] == 0x0A ? i + 2 : i + 1)
            }
            func isFence(_ s: Int, _ c: UInt8) -> Bool { b[s] == c && b[s + 1] == c && b[s + 2] == c }
            guard let first = line(from: 0), first.end == 3, isFence(0, 0x2D) else { return nil }
            var start = first.next
            while start < n, let l = line(from: start) {
                if l.end - start == 3, isFence(start, 0x2D) || isFence(start, 0x2E) {
                    return String(decoding: UnsafeRawBufferPointer(rebasing: b[0..<l.next]), as: UTF8.self)
                }
                start = l.next
            }
            return nil
        }
    }
}

/// Les types des pages d'un Space, pour le filtre par type de la barre latérale (issue #15) : la liste des types
/// trouvés, et, pour un type choisi, les lignes qu'il cache. Rien d'autre n'est gardé.
///
/// Règles du filtre (type `T` choisi) :
/// - une page d'un autre type est cachée, sauf si une de ses sous-pages reste visible (son chemin y mène) ;
/// - une page sans type, ou de type `T`, reste ; un autre fichier montré par la barre (texte, code, ou tous avec
///   « Show Other Files ») n'a pas de type : il reste ;
/// - un dossier dont tout le contenu montré est caché par le filtre est caché ; un dossier sans contenu montré (vide)
///   reste, comme sans filtre ;
/// - une page qui reste mais dont toutes les sous-pages sont cachées perd son triangle.
public struct PageTypeIndex: Equatable, Sendable {
    /// Les types trouvés, triés comme le Finder.
    public let types: [String]
    /// Les chemins (standardisés) des pages et dossiers cachés par le filtre ; vide sans filtre.
    public let hidden: Set<String>
    /// Le parcours s'est arrêté à `scanLimit` : les types ne sont que ceux des éléments vus, et rien n'est caché (un
    /// dossier pas vu jusqu'au bout pourrait garder une page du type choisi).
    public let truncated: Bool

    public init(types: [String] = [], hidden: Set<String> = [], truncated: Bool = false) {
        self.types = types
        self.hidden = hidden
        self.truncated = truncated
    }

    /// Au plus tant d'éléments (fichiers et dossiers) vus par un parcours : un Space énorme (dossier personnel, disque
    /// entier) n'est pas lu en entier. Mesure (M5, compilation Debug) : un dossier de code de 150 000 éléments et
    /// 2 400 pages est lu en 3,9 s ; coupé à 100 000, il n'y voyait aucun de ses 10 types.
    public static let scanLimit = 200_000
    /// Au plus tant d'éléments vus dans les dossiers arrivés (`needsFullScan`) ; au-delà, parcours complet.
    public static let checkLimit = 2_000

    /// Parcourt les dossiers du Space comme la barre latérale les montre (`filter` : fichiers cachés, autres
    /// fichiers ; jamais l'intérieur d'un paquet) et lit l'en-tête de chaque page. `type` : le type choisi (`nil` :
    /// tous, seule la liste des types est faite).
    public static func scan(_ roots: [URL], filter: LibraryFilter, type: String?) -> PageTypeIndex {
        scan(roots, filter: filter, type: type, shouldStop: { false })!
    }

    /// Le même parcours, arrêté après `limit` éléments vus (`truncated`), ou abandonné (`nil`) dès que `shouldStop`
    /// répond oui (regardé au premier élément, puis tous les 64).
    public static func scan(_ roots: [URL], filter: LibraryFilter, type: String?, limit: Int = scanLimit,
                            shouldStop: () -> Bool) -> PageTypeIndex? {
        var types = Set<String>()
        // Avec un type choisi : les dossiers qui contiennent quelque chose de montré, et ceux qui en gardent.
        var withContent = Set<String>()
        var kept = Set<String>()
        var otherTypes: [(page: String, folder: String)] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .isHiddenKey, .isPackageKey]
        let keySet = Set(keys)
        var seen = 0
        var stopped = false
        var truncated = false

        func mark(_ folders: [String], kept isKept: Bool) {
            guard type != nil else { return }
            for f in folders.reversed() {
                // Les dossiers plus haut sont déjà marqués : on s'arrête.
                if isKept { guard kept.insert(f).inserted else { break } }
                withContent.insert(f)
            }
        }

        func walk(_ folder: URL, _ chain: [String]) {
            guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return }
            // Une réserve vidée à chaque élément : les objets de Foundation lus (URL, valeurs, octets) ne s'accumulent pas.
            for listed in urls {
                if stopped || truncated { return }
                seen += 1
                if seen > limit { truncated = true; return }
                if seen % 64 == 1, shouldStop() { stopped = true; return }
                autoreleasepool {
                    let name = listed.lastPathComponent
                    let url = folder.appendingPathComponent(name)
                    guard let v = try? listed.resourceValues(forKeys: keySet) else { return }
                    if !filter.showHiddenFiles, name.hasPrefix(".") || v.isHidden == true { return }
                    if v.isDirectory == true, v.isPackage != true {
                        // Sauté (Q192) : ni lu ni compté, comme un dossier vide (il reste affiché).
                        if SpaceWalk.skips(folderAt: url) { return }
                        walk(url, chain + [url.standardizedFileURL.path])
                    } else if v.isDirectory != true, Library.pageExtensions.contains(url.pathExtension.lowercased()) {
                        let t = PageHeader.headerText(ofFileAt: url).flatMap(PageHeader.pageType(inHeader:))
                        if let t { types.insert(t) }
                        if let t, let type, t != type {
                            mark(chain, kept: false)
                            let sub = folder.appendingPathComponent(url.deletingPathExtension().lastPathComponent, isDirectory: true)
                            otherTypes.append((url.standardizedFileURL.path, sub.standardizedFileURL.path))
                        } else {
                            mark(chain, kept: true)
                        }
                    } else if filter.showOtherFiles || v.isDirectory != true && DocumentKind(url: url).map({ !$0.isMarkdown }) == true {
                        // Un autre fichier montré par la barre : sans type, il reste.
                        mark(chain, kept: true)
                    }
                }
            }
        }

        for root in roots where !stopped && !truncated { walk(root, []) }
        if stopped { return nil }
        let sorted = types.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        guard type != nil, !truncated else { return PageTypeIndex(types: sorted, truncated: truncated) }
        var hidden = withContent.subtracting(kept)
        for p in otherTypes where !kept.contains(p.folder) { hidden.insert(p.page) }
        return PageTypeIndex(types: sorted, hidden: hidden)
    }

    /// Les lignes d'un dossier, sans celles que le filtre cache ; une page dont les sous-pages sont toutes cachées
    /// perd son triangle.
    public func filtered(_ nodes: [LibraryNode]) -> [LibraryNode] {
        guard !hidden.isEmpty else { return nodes }
        return nodes.compactMap { n in
            if hidden.contains(n.url.standardizedFileURL.path) { return nil }
            guard n.kind == .page, n.hasChildren, hidden.contains(n.folder.standardizedFileURL.path) else { return n }
            return LibraryNode(kind: n.kind, title: n.title, file: n.file, folder: n.folder, hasChildren: false, isHidden: n.isHidden)
        }
    }
}

/// Un changement sur le disque signalé par FSEvents (un événement par fichier).
public struct DiskChange: Equatable, Sendable {
    public var path: String
    public var isDirectory: Bool
    /// Créé, effacé ou renommé (sinon seulement modifié : contenu, attributs).
    public var addedOrRemoved: Bool
    /// Renommé ou déplacé (un dossier arrivé ainsi apporte son contenu sans événement pour chaque fichier).
    public var renamed: Bool
    /// FSEvents demande de tout relire (événements perdus, dossier surveillé déplacé…).
    public var rescanAll: Bool

    public init(path: String, isDirectory: Bool, addedOrRemoved: Bool, renamed: Bool = false, rescanAll: Bool = false) {
        self.path = path
        self.isDirectory = isDirectory
        self.addedOrRemoved = addedOrRemoved
        self.renamed = renamed
        self.rescanAll = rescanAll
    }
}

/// Ce qu'un lot de changements demande au filtre par type.
public enum TypeRescan: Equatable, Sendable {
    /// Rien ne peut avoir changé les types ni les lignes cachées.
    case none
    /// Parcourir tout le Space.
    case full
    /// Sans type choisi : lire seulement ces pages et ces dossiers arrivés ; parcours complet s'ils apportent un type
    /// nouveau (`PageTypeIndex.needsFullScan`).
    case check(pages: [String], folders: [String])
}

extension PageTypeIndex {
    /// Ce que demandent ces changements (`nil` : inconnus, tout relire).
    ///
    /// - Ignorés : ce qui est hors du Space, dans un dossier caché (sauf « Show Hidden Files »), dans un paquet, dans un
    ///   dossier sauté par les parcours (`SpaceWalk`).
    /// - Sans type choisi, seule la liste des types compte : une page ajoutée ou modifiée (relue seule), un dossier
    ///   arrivé par déplacement (lu seul). Une page effacée peut laisser dans le menu un type qui n'a plus de page :
    ///   le choisir revient à « All » (comme avant), et le prochain parcours complet l'enlève.
    /// - Avec un type choisi, une page modifiée et tout fichier ajouté, effacé ou renommé peuvent changer les lignes
    ///   cachées : parcours complet. Un autre fichier seulement modifié (code compilé, journal…) ne change rien.
    public static func rescan(after changes: [DiskChange]?, roots: [URL], filter: LibraryFilter, typeChosen: Bool) -> TypeRescan {
        guard let changes else { return .full }
        let rootPaths = roots.flatMap { [$0.standardizedFileURL.path, $0.resolvingSymlinksInPath().path] }
        var pages: [String] = []
        var folders: [String] = []
        var seen = Set<String>()
        let fm = FileManager.default
        for c in changes {
            if c.rescanAll { return .full }
            guard let root = rootPaths.first(where: { c.path == $0 || c.path.hasPrefix($0 + "/") }) else { continue }
            let inner = c.path.dropFirst(root.count).split(separator: "/")
            if !filter.showHiddenFiles, inner.contains(where: { $0.hasPrefix(".") }) { continue }
            // Dans un dossier sauté par les parcours (Q192), ou ce dossier lui-même : il ne compte pas pour le filtre.
            if SpaceWalk.skips(relativePath: inner, lastIsFolder: c.isDirectory, root: URL(fileURLWithPath: root, isDirectory: true)) { continue }
            let isPage = !c.isDirectory && Library.pageExtensions.contains((c.path as NSString).pathExtension.lowercased())
            let movedFolder = c.isDirectory && c.renamed && !inner.isEmpty
            if typeChosen {
                guard isPage || c.addedOrRemoved else { continue }
            } else {
                guard isPage || movedFolder else { continue }
            }
            // Dans un paquet (`.textbundle`…) : la barre ne l'ouvre pas, le parcours non plus.
            var ancestor = root
            let insidePackage = inner.dropLast().contains { part in
                ancestor += "/" + part
                return Library.isPackage(URL(fileURLWithPath: ancestor, isDirectory: true))
            }
            if insidePackage { continue }
            if typeChosen { return .full }
            // Effacé (ou renommé ailleurs) : il ne peut pas apporter de type.
            guard fm.fileExists(atPath: c.path), seen.insert(c.path).inserted else { continue }
            if isPage { pages.append(c.path) } else { folders.append(c.path) }
        }
        return pages.isEmpty && folders.isEmpty ? .none : .check(pages: pages, folders: folders)
    }

    /// Ces pages, ou les pages de ces dossiers, ont-elles un type absent de `known` ? Oui aussi si un dossier est trop
    /// grand pour être lu ici (plus de `limit` éléments). `nil` : arrêté.
    public static func needsFullScan(pages: [String], folders: [String], known: Set<String>, filter: LibraryFilter,
                                     limit: Int = checkLimit, shouldStop: () -> Bool) -> Bool? {
        for p in pages {
            if shouldStop() { return nil }
            let t = autoreleasepool { PageHeader.headerText(ofFileAt: URL(fileURLWithPath: p)).flatMap(PageHeader.pageType(inHeader:)) }
            if let t, !known.contains(t) { return true }
        }
        for f in folders {
            guard let i = scan([URL(fileURLWithPath: f, isDirectory: true)], filter: filter, type: nil, limit: limit, shouldStop: shouldStop) else { return nil }
            if i.truncated || i.types.contains(where: { !known.contains($0) }) { return true }
        }
        return false
    }
}
