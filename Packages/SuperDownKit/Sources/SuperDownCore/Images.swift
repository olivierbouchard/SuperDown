import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Ranger une image collée ou glissée (décision 0.3.0, point 2) : copiée dans le dossier de la page (`Page/`, celui
/// des sous-pages), jamais un lien vers l'original. Une image glissée garde son nom (`photo-2.png` s'il est pris) ;
/// une image collée sans nom s'appelle `image-20261018-030512.png`. Les octets de PNG, JPEG, GIF et WebP sont
/// gardés tels quels ; seuls TIFF (→ PNG) et HEIC (→ JPEG) sont convertis, sans jamais réduire l'image.
public enum ImageImport {
    public enum Source {
        /// Un fichier image (glissé du Finder, copié dans le Finder).
        case file(URL)
        /// Des octets sans nom (presse-papiers, glissé depuis une autre app).
        case data(Data, UTType)
    }

    public enum ImportError: Error {
        case notAnImage
        case conversionFailed
    }

    /// Le dossier des images (et des sous-pages) d'une page : `Page.md` → `Page/`.
    public static func folder(forPage page: URL) -> URL {
        page.deletingPathExtension()
    }

    /// Range l'image et rend son lien markdown, relatif au dossier de la page : `![](Page/photo.png)`.
    public static func store(_ source: Source, forPage page: URL, now: Date = Date()) throws -> String {
        "![](" + encodedPath(try storePath(source, forPage: page, now: now)) + ")"
    }

    /// La couverture d'une page (`cover:` de l'en-tête) : rangée exactement comme une image glissée (copie dans le
    /// dossier de la page, nom gardé, `photo-2.png` s'il est pris). Rend son chemin relatif au `.md` (`Page/photo.png`),
    /// tel qu'on l'écrit dans l'en-tête (une valeur YAML : ni `%20` ni autre encodage).
    public static func storeCover(_ file: URL, forPage page: URL) throws -> String {
        try storePath(.file(file), forPage: page, now: Date())
    }

    /// Range l'image dans le dossier de la page et rend son chemin relatif au `.md`, non encodé : `Page/photo.png`.
    static func storePath(_ source: Source, forPage page: URL, now: Date) throws -> String {
        let folder = folder(forPage: page)
        let type: UTType
        let base: String
        var ext: String
        switch source {
        case .file(let url):
            guard let t = UTType(filenameExtension: url.pathExtension) ?? detectedType(url), t.conforms(to: .image) else {
                throw ImportError.notAnImage
            }
            type = t
            base = url.deletingPathExtension().lastPathComponent
            ext = url.pathExtension
        case .data(_, let t):
            type = t
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyyMMdd-HHmmss"
            base = "image-" + f.string(from: now)
            ext = t.conforms(to: .jpeg) ? "jpg" : (t.preferredFilenameExtension ?? "png")
        }
        // Les seules conversions : TIFF → PNG, HEIC → JPEG (formats que ni GitHub ni Obsidian n'affichent).
        var convertTo: UTType?
        if type.conforms(to: .tiff) {
            convertTo = .png
            ext = "png"
        } else if type.conforms(to: .heic) || type.conforms(to: .heif) {
            convertTo = .jpeg
            ext = "jpg"
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = availableName(base, ext, in: folder)
        let target = folder.appendingPathComponent(name)
        try LibraryOperations.coordinateWriting(target) { dest in
            switch (source, convertTo) {
            case (.file(let url), nil):
                try LibraryOperations.coordinateReading(url) { try FileManager.default.copyItem(at: $0, to: dest) }
            case (.data(let data, _), nil):
                try data.write(to: dest, options: .withoutOverwriting)
            case (.file(let url), let type?):
                let src = try LibraryOperations.coordinateReading(url) { CGImageSourceCreateWithURL($0 as CFURL, nil) }
                try convert(src, to: type, at: dest)
            case (.data(let data, _), let type?):
                try convert(CGImageSourceCreateWithData(data as CFData, nil), to: type, at: dest)
            }
        }
        return folder.lastPathComponent + "/" + name
    }

    static func detectedType(_ url: URL) -> UTType? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let id = CGImageSourceGetType(src) else { return nil }
        return UTType(id as String)
    }

    /// `photo.png`, sinon `photo-2.png`, `photo-3.png`…
    static func availableName(_ base: String, _ ext: String, in folder: URL) -> String {
        let fm = FileManager.default
        func name(_ i: Int) -> String { (i == 1 ? base : "\(base)-\(i)") + (ext.isEmpty ? "" : "." + ext) }
        var i = 1
        while fm.fileExists(atPath: folder.appendingPathComponent(name(i)).path) { i += 1 }
        return name(i)
    }

    /// Réécrit l'image principale dans un autre format, en pleine taille, métadonnées (orientation) comprises.
    static func convert(_ src: CGImageSource?, to type: UTType, at url: URL) throws {
        guard let src, CGImageSourceGetCount(src) > 0,
              let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw ImportError.conversionFailed
        }
        let options: [CFString: Any] = type == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.9] : [:]
        CGImageDestinationAddImageFromSource(dest, src, CGImageSourceGetPrimaryImageIndex(src), options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ImportError.conversionFailed }
    }

    /// Un chemin écrit dans un lien markdown : espaces en `%20` (et `(`, `)`, `<`, `>`, `#`, `%`), accents gardés
    /// tels quels, en forme composée (NFC).
    public static func encodedPath(_ path: String) -> String {
        var out = ""
        for ch in path.precomposedStringWithCanonicalMapping {
            switch ch {
            case "%": out += "%25"
            case " ": out += "%20"
            case "(": out += "%28"
            case ")": out += "%29"
            case "<": out += "%3C"
            case ">": out += "%3E"
            case "#": out += "%23"
            default: out.append(ch)
            }
        }
        return out
    }
}

/// Les liens d'une page vers ses propres images (`Page/photo.png`), à réécrire quand la page est renommée ou
/// dupliquée : sinon ses images disparaîtraient (décision 0.3.0, point 2).
public enum ImageLinks {
    /// Le texte avec les liens d'images qui commencent par `folder/` réécrits vers `newFolder/`, ou `nil` s'il n'y a
    /// rien à changer. Seuls ces chemins changent ; `![[nom]]` (un nom, pas un chemin) n'est pas concerné.
    public static func rewritten(_ text: String, folder: String, to newFolder: String) -> String? {
        let ns = text as NSString
        let a = Analyzer.analyze(ns)
        let old = folder.precomposedStringWithCanonicalMapping
        var changes: [Edit.Change] = []
        for image in a.images where image.syntax != .wiki {
            guard let r = image.sourceRange else { continue }
            let raw = ns.substring(with: r)
            let slash = (raw as NSString).range(of: "/")
            guard slash.location != NSNotFound else { continue }
            let first = (raw as NSString).substring(to: slash.location)
            guard (first.removingPercentEncoding ?? first).precomposedStringWithCanonicalMapping == old else { continue }
            let bracketed = image.syntax == .markdown && r.location > 0 && ns.character(at: r.location - 1) == 0x3C // <
            let written = bracketed ? newFolder : ImageImport.encodedPath(newFolder)
            changes.append(Edit.Change(NSRange(location: r.location, length: slash.location), written))
        }
        guard !changes.isEmpty else { return nil }
        return Edit(changes, caret: 0).applied(to: text)
    }

    /// Réécrit les liens d'images du fichier d'une page, s'il y en a (lecture et écriture coordonnées ; marque BOM
    /// gardée). Un fichier sans lien à changer n'est pas touché.
    static func rewriteFile(_ file: URL, folder: String, to newFolder: String) throws {
        let data = try LibraryOperations.coordinateReading(file) { try Data(contentsOf: $0) }
        let bom = data.starts(with: [0xEF, 0xBB, 0xBF])
        guard let text = String(data: bom ? data.dropFirst(3) : data, encoding: .utf8),
              let new = rewritten(text, folder: folder, to: newFolder) else { return }
        var out = Data(bom ? [0xEF, 0xBB, 0xBF] : [])
        out.append(Data(new.utf8))
        // Une modification du texte (pas un remplacement) : la page ouverte la reprend au lieu de se croire effacée.
        try LibraryOperations.coordinateWriting(file, options: []) { try out.write(to: $0, options: .atomic) }
    }
}

/// Où se trouve une image.
public enum ImageLocation: Hashable, Sendable {
    case file(URL)
    /// Une image du web : téléchargée quand elle devient visible, gardée en mémoire le temps de la session, jamais
    /// enregistrée dans le Space (décision 0.3.0, point 4).
    case remote(URL)
}

/// Trouve le fichier d'une image à partir de son chemin écrit (décision 0.3.0, point 4).
public enum ImageResolver {
    /// Un chemin relatif se lit depuis le dossier du `.md` (jamais depuis le Space) ; `%20` est décodé ; un chemin
    /// absolu (hors du Space) est permis tant que l'app n'a pas de bac à sable. `![[nom]]` : dossier de la page,
    /// puis dossier du `.md` (sinon `findWiki` cherche dans tout le Space). `nil` : rien à chercher (document jamais
    /// enregistré, chemin vide).
    public static func resolve(_ source: String, syntax: ImageItem.Syntax, page: URL?) -> ImageLocation? {
        let trimmed = source.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if syntax == .wiki {
            guard let page else { return nil }
            return localWiki(trimmed, page: page).map(ImageLocation.file)
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            let url = URL(string: trimmed) ?? trimmed.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:))
            return url.map(ImageLocation.remote)
        }
        if lower.hasPrefix("file://") { return URL(string: trimmed).map(ImageLocation.file) }
        if lower.contains(":"), !lower.hasPrefix("/") , lower.range(of: #"^[a-z][a-z0-9+.-]*:"#, options: .regularExpression) != nil {
            return nil // data:, mailto:… : pas une image à lire.
        }
        let decoded = trimmed.removingPercentEncoding ?? trimmed
        if decoded.hasPrefix("/") { return .file(URL(fileURLWithPath: decoded)) }
        if decoded.hasPrefix("~/") { return .file(URL(fileURLWithPath: (decoded as NSString).expandingTildeInPath)) }
        guard let page else { return nil }
        let base = page.deletingLastPathComponent()
        let url = base.appendingPathComponent(decoded)
        if decoded != trimmed, !FileManager.default.fileExists(atPath: url.path) {
            let literal = base.appendingPathComponent(trimmed)
            if FileManager.default.fileExists(atPath: literal.path) { return .file(literal) }
        }
        return .file(url)
    }

    static func localWiki(_ name: String, page: URL) -> URL? {
        let fm = FileManager.default
        for dir in [ImageImport.folder(forPage: page), page.deletingLastPathComponent()] {
            let url = dir.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    /// `![[nom]]` : le dossier de la page d'abord, puis tout le Space (le premier fichier de ce nom, sans tenir
    /// compte de la casse, comme Obsidian). Lit le disque : à appeler hors du fil principal pour un grand Space.
    public static func findWiki(_ name: String, page: URL?, roots: [URL]) -> URL? {
        if let page, let url = localWiki(name, page: page) { return url }
        let wanted = name.precomposedStringWithCanonicalMapping.lowercased()
        let hasPath = wanted.contains("/")
        for root in roots {
            guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                         options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in e {
                if Library.skipsFolder(url) { e.skipDescendants(); continue }
                let candidate = (hasPath ? url.path : url.lastPathComponent).precomposedStringWithCanonicalMapping.lowercased()
                if hasPath ? candidate.hasSuffix("/" + wanted) : candidate == wanted { return url }
            }
        }
        return nil
    }
}
