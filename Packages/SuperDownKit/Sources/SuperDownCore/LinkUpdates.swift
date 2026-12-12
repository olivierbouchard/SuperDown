import Foundation

/// Ce qu'un renommage ou un déplacement dans un Space a déplacé (Q152, 2/11) : le fichier d'une page et le dossier de
/// ses sous-pages, ou un dossier entier ; tout ce qui est dessous suit.
public struct PageMoves: Sendable {
    public var file: (old: URL, new: URL)?
    public var folder: (old: URL, new: URL)?

    public init(file: (old: URL, new: URL)? = nil, folder: (old: URL, new: URL)? = nil) {
        self.file = file
        self.folder = folder
    }

    /// Ce que `LibraryOperations.rename` ou `move` a fait de `old` (rendu `new`). Un autre fichier (ni page ni dossier)
    /// ne déplace aucune page.
    public init(from old: LibraryNode, to new: LibraryNode) {
        switch old.kind {
        case .page:
            if let a = old.file, let b = new.file { file = (a, b) }
            folder = (old.folder, new.folder)
        case .group:
            folder = (old.folder, new.folder)
        case .file:
            break
        }
    }

    /// La clé d'un chemin : standardisé, en forme composée (NFC), pour comparer.
    public static func key(_ url: URL) -> String { url.standardizedFileURL.path.precomposedStringWithCanonicalMapping }

    /// Où est maintenant ce qui était à `url` ; `nil` s'il n'a pas bougé.
    public func newURL(forOld url: URL) -> URL? { map(url, forward: true) }

    /// Où était ce qui est maintenant à `url` ; `nil` s'il n'a pas bougé.
    public func oldURL(forNew url: URL) -> URL? { map(url, forward: false) }

    private func map(_ url: URL, forward: Bool) -> URL? {
        let k = Self.key(url)
        if let f = file, Self.key(forward ? f.old : f.new) == k { return forward ? f.new : f.old }
        if let d = folder {
            let from = Self.key(forward ? d.old : d.new)
            let to = (forward ? d.new : d.old).standardizedFileURL.path
            if from != "/", k.hasPrefix(from + "/") { return URL(fileURLWithPath: to + String(k.dropFirst(from.count))) }
        }
        return nil
    }
}

/// Les liens à mettre à jour après un renommage ou un déplacement dans un Space (Q152, 2/11), comme Obsidian : les
/// `[[nom]]` (alias `|`, `#titre`, `[[dossier/nom]]`) et les liens markdown relatifs (`[t](page.md)`, `../page.md`,
/// `<avec espaces.md>`, `%20`, `#ancre`) qui menaient **vraiment** à une page déplacée (même règle que le ⌘-clic et les
/// liens entrants : `WikiLinks`, `PageLinks`), et les liens sortants d'une page déplacée. Chaque lien garde sa forme
/// (wiki ou relatif, chevrons ou `%20`, `./`, alias, ancre) ; seul le nom ou le chemin écrit change, le reste du texte
/// reste identique octet pour octet. Le code, les images et les pages hors du Space ne sont jamais touchés. Un
/// `[[nom]]` qui mène toujours à la page (par le `name:` de son en-tête, ou parce que seul son dossier a changé) reste
/// tel quel.
///
/// `prepare` lit la liste des pages du Space (hors du fil principal, borné comme les autres parcours) une fois le
/// déplacement fait ; `changes(in:page:)` calcule ensuite, sans écrire, les changements d'un texte (celui du disque, ou
/// celui de l'éditeur pour une page ouverte). Rien n'est jamais écrit ici.
public final class LinkUpdates: @unchecked Sendable {
    public let roots: [URL]
    public let moves: PageMoves
    /// Les pages du Space maintenant (après le déplacement).
    public let pages: [URL]
    /// Les mêmes pages, à leur place d'avant (même ordre).
    let before: [URL]
    let beforeStems: [String: [URL]]
    let afterStems: [String: [URL]]
    let beforeByKey: [String: URL]
    let beforeByLowerKey: [String: [URL]]
    let movedKeys: Set<String>
    let movedOldStems: Set<String>
    let movedHeaderKeys: Set<String>
    /// Ce que le texte d'une page doit contenir (sans casse) pour qu'elle ait peut-être un lien à changer.
    let needles: [String]
    /// Les dossiers du Space sur un volume insensible à la casse (`nom.md` y mène à `Nom.md`).
    let caseInsensitiveRoots: [URL]

    private let lock = NSLock()
    /// Le `name:` des en-têtes, lus seulement si un lien en a besoin (clé du nom → pages maintenant).
    private var headerOwners: [String: [URL]]?

    init(roots: [URL], moves: PageMoves, pages: [URL]) {
        self.roots = roots
        self.moves = moves
        self.pages = pages
        before = pages.map { moves.oldURL(forNew: $0) ?? $0 }
        func stems(_ list: [URL]) -> [String: [URL]] {
            var out: [String: [URL]] = [:]
            for u in list { out[WikiLinks.normalized(u.deletingPathExtension().lastPathComponent), default: []].append(u) }
            return out
        }
        beforeStems = stems(before)
        afterStems = stems(pages)
        var byKey: [String: URL] = [:]
        var byLower: [String: [URL]] = [:]
        for u in before {
            let k = PageMoves.key(u)
            byKey[k] = u
            byLower[k.lowercased(), default: []].append(u)
        }
        beforeByKey = byKey
        beforeByLowerKey = byLower
        var moved = Set<String>()
        var oldStems = Set<String>()
        var headerKeys = Set<String>()
        var needles: [String] = []
        for (now, old) in zip(pages, before) where PageMoves.key(now) != PageMoves.key(old) {
            moved.insert(PageMoves.key(now))
            let stem = old.deletingPathExtension().lastPathComponent
            if oldStems.insert(WikiLinks.normalized(stem)).inserted {
                needles.append(stem)
                let encoded = ImageImport.encodedPath(stem)
                if encoded != stem { needles.append(encoded) }
            }
            if let name = autoreleasepool(invoking: { WikiLinks.headerName(of: now) }), case let k = WikiLinks.normalized(name), !k.isEmpty,
               headerKeys.insert(k).inserted {
                needles.append(name.trimmingCharacters(in: .whitespaces))
            }
        }
        movedKeys = moved
        movedOldStems = oldStems
        movedHeaderKeys = headerKeys
        self.needles = needles
        caseInsensitiveRoots = roots.filter {
            (try? $0.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) == false
        }
    }

    /// Lit la liste des pages du Space (une fois le déplacement fait) : au plus `limit` éléments vus, comme les autres
    /// parcours ; `nil` si `shouldStop` a répondu oui. Hors d'un Space (`roots` vide) : aucune page.
    public static func prepare(roots: [URL], moves: PageMoves, limit: Int = PageTypeIndex.scanLimit,
                               shouldStop: () -> Bool = { false }) -> LinkUpdates? {
        guard !roots.isEmpty else { return LinkUpdates(roots: roots, moves: moves, pages: []) }
        guard let pages = Library.allPages(under: roots, limit: limit, shouldStop: shouldStop) else { return nil }
        return LinkUpdates(roots: roots, moves: moves, pages: pages.map { rebased($0, roots: roots) })
    }

    /// Le chemin d'une page écrit depuis son dossier du Space tel qu'on nous l'a donné : le parcours rend le chemin réel
    /// (`/private/var/…` pour `/var/…`), les nœuds de la barre latérale et les liens gardent celui du Space.
    static func rebased(_ url: URL, roots: [URL]) -> URL {
        // Les chemins bruts : `standardizedFileURL` enlève parfois `/private`, parfois non.
        let path = url.path
        for root in roots {
            let given = root.path
            // `realpath` et non `resolvingSymlinksInPath`, qui enlève justement `/private` devant le résultat.
            guard let c = realpath(root.path, nil) else { continue }
            let real = String(cString: c)
            free(c)
            if given != real, path.hasPrefix(real + "/") { return URL(fileURLWithPath: given + path.dropFirst(real.count)) }
        }
        return url
    }

    /// Un premier tri, sans analyse : la page a peut-être un lien à changer (elle a été déplacée, ou son texte contient
    /// le nom d'une page déplacée).
    public func mightConcern(_ text: String, page: URL) -> Bool {
        guard isInside(page) else { return false }
        if movedKeys.contains(PageMoves.key(page)) { return true }
        let ns = text as NSString
        return needles.contains { ns.range(of: $0, options: .caseInsensitive).location != NSNotFound }
    }

    /// Les changements à faire dans `text`, le texte de la page qui est maintenant à `page` (plages dans `text`,
    /// rangées) ; vide s'il n'y a rien à changer ou si la page n'est pas dans le Space.
    public func changes(in text: String, page: URL) -> [Edit.Change] {
        guard isInside(page) else { return [] }
        let pageMoved = movedKeys.contains(PageMoves.key(page))
        let oldPage = moves.oldURL(forNew: page) ?? page
        let ns = text as NSString
        let a = Analyzer.analyze(ns)
        var elements: [NSRange: InlineElement] = [:]
        for e in a.elements where elements[e.content] == nil { elements[e.content] = e }
        var out: [Edit.Change] = []
        for span in a.spans {
            guard let element = elements[span.range] else { continue }
            let change: Edit.Change?
            switch span.style {
            case .wikiLink(let name):
                change = wikiChange(name, element: element, in: ns, page: page, oldPage: oldPage, pageMoved: pageMoved)
            case .link(let destination):
                change = linkChange(destination, element: element, in: ns, page: page, oldPage: oldPage, pageMoved: pageMoved)
            default:
                change = nil
            }
            if let change { out.append(change) }
        }
        return out.sorted { $0.range.location < $1.range.location }
    }

    /// Le texte avec ces changements.
    public static func applying(_ changes: [Edit.Change], to text: String) -> String {
        Edit(changes, caret: 0).applied(to: text)
    }

    // MARK: [[nom]]

    func wikiChange(_ name: String, element: InlineElement, in ns: NSString, page: URL, oldPage: URL, pageMoved: Bool) -> Edit.Change? {
        let parts = WikiLinks.components(name)
        guard let last = parts.last else { return nil }
        guard pageMoved || movedOldStems.contains(last) || movedHeaderKeys.contains(WikiLinks.normalized(name)) else { return nil }
        // Le nom écrit (sans les espaces autour) : le premier groupe de la syntaxe, dans `[[…]]`.
        let whole = ns.substring(with: element.whole) as NSString
        guard let m = WikiLinks.syntax.firstMatch(in: whole as String, range: NSRange(location: 0, length: whole.length)),
              m.range(at: 1).location != NSNotFound else { return nil }
        var r = m.range(at: 1)
        while r.length > 0, whole.character(at: r.location) == 0x20 || whole.character(at: r.location) == 0x09 {
            r.location += 1
            r.length -= 1
        }
        while r.length > 0, whole.character(at: r.upperBound - 1) == 0x20 || whole.character(at: r.upperBound - 1) == 0x09 { r.length -= 1 }
        guard r.length > 0 else { return nil }
        let written = whole.substring(with: r)

        guard let (oldTarget, byHeader) = resolveWiki(written, from: oldPage, after: false) else { return nil }
        let moved = moves.newURL(forOld: oldTarget)
        guard moved != nil || pageMoved else { return nil }
        let target = moved ?? oldTarget
        guard isInside(target) else { return nil }
        let stillLeads = resolveWiki(written, from: page, after: true).map { PageMoves.key($0.0) == PageMoves.key(target) } ?? false
        let sameStem = oldTarget.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
            == target.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
        if stillLeads, byHeader || sameStem { return nil }
        guard let newName = wikiName(for: target, from: page, atLeast: parts.count), newName != written else { return nil }
        return Edit.Change(NSRange(location: element.whole.location + r.location, length: r.length), newName)
    }

    /// La page que mène `[[name]]` depuis `page`, avant ou après le déplacement (règle de `WikiLinks.find`) ; vrai si
    /// c'est par le `name:` de l'en-tête.
    func resolveWiki(_ name: String, from page: URL, after: Bool) -> (URL, Bool)? {
        let parts = WikiLinks.components(name)
        guard !parts.isEmpty else { return nil }
        let candidates: [URL]
        if parts.count > 1 {
            candidates = (after ? pages : before).filter { WikiLinks.matches(parts, WikiLinks.relativeComponents($0, roots: roots)) }
        } else {
            candidates = (after ? afterStems : beforeStems)[parts[0]] ?? []
        }
        if !candidates.isEmpty { return (WikiLinks.closest(candidates, to: page), false) }
        let owners = ownersOfHeaderName(WikiLinks.normalized(name))
        guard !owners.isEmpty else { return nil }
        return (WikiLinks.closest(after ? owners : owners.map { moves.oldURL(forNew: $0) ?? $0 }, to: page), true)
    }

    /// Le nom le plus court (au moins `atLeast` parties, comme le lien d'origine) qui mène à `target` depuis `page` :
    /// `nom`, sinon `dossier/nom`… ; `nil` si aucun (ou si le nom ne peut pas s'écrire dans `[[…]]`).
    func wikiName(for target: URL, from page: URL, atLeast: Int) -> String? {
        let parts = relativeParts(target)
        guard !parts.isEmpty else { return nil }
        for n in min(max(1, atLeast), parts.count)...parts.count {
            let candidate = parts.suffix(n).joined(separator: "/").precomposedStringWithCanonicalMapping
            if candidate.contains(where: { "[]|#\n\r".contains($0) }) { return nil }
            if let r = resolveWiki(candidate, from: page, after: true), PageMoves.key(r.0) == PageMoves.key(target) { return candidate }
        }
        return nil
    }

    /// Le chemin de la page depuis son dossier du Space, sans l'extension, tel qu'il est écrit sur le disque.
    func relativeParts(_ url: URL) -> [String] {
        let parts = url.standardizedFileURL.deletingPathExtension().pathComponents
        guard let root = root(of: url) else { return [] }
        return Array(parts.dropFirst(root.standardizedFileURL.pathComponents.count))
    }

    func ownersOfHeaderName(_ key: String) -> [URL] {
        guard !key.isEmpty else { return [] }
        lock.lock()
        defer { lock.unlock() }
        if headerOwners == nil {
            var index: [String: [URL]] = [:]
            for u in pages {
                if let name = autoreleasepool(invoking: { WikiLinks.headerName(of: u) }) {
                    index[WikiLinks.normalized(name), default: []].append(u)
                }
            }
            headerOwners = index
        }
        return headerOwners?[key] ?? []
    }

    // MARK: [texte](chemin.md)

    func linkChange(_ destination: String, element: InlineElement, in ns: NSString, page: URL, oldPage: URL, pageMoved: Bool) -> Edit.Change? {
        guard let (range, bracketed) = Self.destinationRange(in: ns, element: element) else { return nil }
        let raw = ns.substring(with: range)
        // Un chemin relatif seulement (pas d'adresse, pas de chemin absolu), sans barre oblique inversée.
        guard LinkPolicy.scheme(of: raw) == nil, !raw.hasPrefix("/"), !raw.hasPrefix("~"), !raw.contains("\\") else { return nil }
        let pathEnd = raw.firstIndex { $0 == "#" || $0 == "?" } ?? raw.endIndex
        let pathPart = String(raw[..<pathEnd])
        guard !pathPart.isEmpty,
              let written = PageLinks.spacePage(for: destination, page: oldPage, spaceRoots: roots),
              let oldTarget = existingBefore(written) else { return nil }
        let moved = moves.newURL(forOld: oldTarget)
        guard moved != nil || pageMoved else { return nil }
        let target = moved ?? oldTarget
        guard isInside(target) else { return nil }
        let newPath = Self.relativePath(from: page.deletingLastPathComponent(), to: target)
        var oldPath = (pathPart.removingPercentEncoding ?? pathPart).precomposedStringWithCanonicalMapping
        while oldPath.hasPrefix("./") { oldPath.removeFirst(2) }
        guard oldPath != newPath else { return nil }
        var out = bracketed ? Self.encodedInBrackets(newPath) : ImageImport.encodedPath(newPath).replacingOccurrences(of: "?", with: "%3F")
        if pathPart.hasPrefix("./"), !newPath.hasPrefix("../") { out = "./" + out }
        return Edit.Change(NSRange(location: range.location, length: (pathPart as NSString).length), out)
    }

    /// La page d'avant que vise ce chemin : la même, ou sur un volume insensible à la casse, la seule qui s'écrit pareil
    /// à la casse près.
    func existingBefore(_ url: URL) -> URL? {
        let k = PageMoves.key(url)
        if let u = beforeByKey[k] { return u }
        guard caseInsensitiveRoots.contains(where: { Self.isUnder(url, $0) }),
              let same = beforeByLowerKey[k.lowercased()], same.count == 1 else { return nil }
        return same[0]
    }

    /// La destination d'un lien `[texte](destination "titre")` dans le texte : sa plage (sans les chevrons) et si elle
    /// est entre chevrons ; `nil` pour un lien d'une autre forme (`[texte][ref]`, adresse automatique).
    static func destinationRange(in ns: NSString, element: InlineElement) -> (NSRange, Bool)? {
        var i = element.content.upperBound
        let end = element.whole.upperBound
        guard i + 1 < end, ns.character(at: i) == 0x5D, ns.character(at: i + 1) == 0x28 else { return nil } // ](
        i += 2
        func isSpace(_ c: unichar) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D }
        while i < end, isSpace(ns.character(at: i)) { i += 1 }
        guard i < end else { return nil }
        if ns.character(at: i) == 0x3C { // <
            let start = i + 1
            var j = start
            while j < end, ns.character(at: j) != 0x3E {
                if ns.character(at: j) == 0x5C { j += 1 }
                j += 1
            }
            guard j < end, j > start else { return nil }
            return (NSRange(location: start, length: j - start), true)
        }
        let start = i
        var depth = 0
        var j = i
        while j < end {
            let c = ns.character(at: j)
            if c == 0x5C { j += 2; continue }
            if isSpace(c) { break }
            if c == 0x28 { depth += 1 } else if c == 0x29 {
                if depth == 0 { break }
                depth -= 1
            }
            j += 1
        }
        guard j > start, j <= end else { return nil }
        return (NSRange(location: start, length: j - start), false)
    }

    /// Le chemin relatif de `folder` à `target` (`page.md`, `dossier/page.md`, `../page.md`), en forme composée.
    static func relativePath(from folder: URL, to target: URL) -> String {
        let from = folder.standardizedFileURL.pathComponents
        let to = target.standardizedFileURL.pathComponents
        var common = 0
        while common < from.count, common < to.count - 1, from[common] == to[common] { common += 1 }
        let ups = Array(repeating: "..", count: from.count - common)
        return (ups + to[common...]).joined(separator: "/").precomposedStringWithCanonicalMapping
    }

    /// Un chemin écrit entre chevrons : espaces et parenthèses tels quels ; `%`, `#`, `?`, `<`, `>` encodés (le lien
    /// est lu en décodant `%` et coupé à `#` ou `?`).
    static func encodedInBrackets(_ path: String) -> String {
        var out = ""
        for ch in path {
            switch ch {
            case "%": out += "%25"
            case "#": out += "%23"
            case "?": out += "%3F"
            case "<": out += "%3C"
            case ">": out += "%3E"
            default: out.append(ch)
            }
        }
        return out
    }

    // MARK: Où

    func root(of url: URL) -> URL? {
        roots.filter { Self.isUnder(url, $0) }.max { $0.standardizedFileURL.pathComponents.count < $1.standardizedFileURL.pathComponents.count }
    }

    func isInside(_ url: URL) -> Bool { roots.contains { Self.isUnder(url, $0) } }

    static func isUnder(_ url: URL, _ root: URL) -> Bool {
        let parts = url.standardizedFileURL.pathComponents
        let r = root.standardizedFileURL.pathComponents
        return parts.count > r.count && Array(parts.prefix(r.count)) == r
    }
}
