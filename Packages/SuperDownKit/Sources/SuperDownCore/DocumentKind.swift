import Foundation
import UniformTypeIdentifiers

/// Le genre d'un document éditable dans SuperDown : markdown, texte brut, ou code source.
public enum DocumentKind: Hashable, Sendable {
    case markdown
    case plainText
    case code(CodeLanguage)

    /// Les langages de programmation ou de description supportés dans la liste courte fixée par le propriétaire :
    /// `swift py js ts json yml yaml sh zsh css html`
    public enum CodeLanguage: String, CaseIterable, Sendable {
        case swift
        case python = "py"
        case javascript = "js"
        case typescript = "ts"
        case json
        case yaml = "yml"
        case shell = "sh"
        case css
        case html

        /// Reconnaît le langage à partir de l'info string d'un bloc de code markdown : son premier mot, avec les alias
        /// du menu des langages (`CodeLanguages`, une seule liste pour le menu et la coloration).
        public init?(info: String) {
            let token = info.trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: .whitespaces).first ?? ""
            guard !token.isEmpty, let lang = CodeLanguages.choice(forWord: token)?.highlighting else { return nil }
            self = lang
        }
    }

    /// Les extensions de code reconnues (en minuscules).
    public static let codeExtensions: [String: CodeLanguage] = [
        "swift": .swift,
        "py": .python,
        "js": .javascript,
        "ts": .typescript,
        "json": .json,
        "yml": .yaml,
        "yaml": .yaml,
        "sh": .shell,
        "zsh": .shell,
        "css": .css,
        "html": .html,
    ]

    /// Déduit le genre du document d'après l'extension (insensible à la casse).
    /// Rend `nil` pour toute extension non gérée dans l'éditeur (ex. images, archives, code non supporté).
    public init?(pathExtension: String) {
        let ext = pathExtension.lowercased()
        if ext == "md" || ext == "markdown" {
            self = .markdown
        } else if ext == "txt" {
            self = .plainText
        } else if let lang = Self.codeExtensions[ext] {
            self = .code(lang)
        } else {
            return nil
        }
    }

    public init?(url: URL) {
        self.init(pathExtension: url.pathExtension)
    }

    /// Détermine le genre de document à l'ouverture d'un fichier (ex. Finder, Open With…) :
    /// - `nil` (nouveau document sans fichier sur le disque) -> `.markdown` ;
    /// - si l'extension correspond à un `DocumentKind` supporté -> ce `DocumentKind` ;
    /// - sinon (extension hors liste) : `.markdown` seulement si le type du fichier se conforme
    ///   à `net.daringfireball.markdown` (ou extension mdown / mkd), sinon `.plainText`.
    public static func forOpening(url: URL?) -> DocumentKind {
        guard let url else { return .markdown }
        if let kind = DocumentKind(url: url) {
            return kind
        }
        let ext = url.pathExtension.lowercased()
        if ext == "mdown" || ext == "mkd" {
            return .markdown
        }
        if let type = UTType(filenameExtension: ext),
           let mdType = UTType("net.daringfireball.markdown"),
           type.conforms(to: mdType) {
            return .markdown
        }
        return .plainText
    }

    public var isMarkdown: Bool {
        if case .markdown = self { return true }
        return false
    }

    public var isCode: Bool {
        if case .code = self { return true }
        return false
    }

    public var isPlainText: Bool {
        if case .plainText = self { return true }
        return false
    }

    /// Le nom affiché d'un fichier (sans extension pour markdown, avec extension pour texte brut et code).
    public static func displayName(for url: URL) -> String {
        if DocumentKind(url: url)?.isMarkdown == true {
            return url.deletingPathExtension().lastPathComponent
        }
        return url.lastPathComponent
    }
}

/// L'indentation détectée dans un fichier de code.
public enum Indentation: Equatable, Sendable {
    case tabs
    case spaces(Int)

    /// Le texte à insérer lors de l'appui sur la touche Tab.
    public var string: String {
        switch self {
        case .tabs:
            return "\t"
        case .spaces(let count):
            return String(repeating: " ", count: max(1, count))
        }
    }

    /// Détection pure de l'indentation d'un texte :
    /// - ignore les lignes dont le texte commence par `*` après l'indentation ;
    /// - prend l'écart d'indentation le plus fréquent entre deux lignes non vides consécutives
    ///   (seulement les écarts positifs, ≥ 2 et ≤ 8) ; à égalité le plus petit ; aucun → tabulation ;
    /// - une ligne indentée par tabulation compte pour la tabulation seulement si les lignes en tabulations
    ///   sont majoritaires face aux lignes en espaces.
    public static func detect(in text: String) -> Indentation {
        var tabLines = 0
        var spaceLines = 0
        var indentations: [Int] = []

        text.enumerateLines { line, _ in
            var spaces = 0
            var tabs = 0
            var restIndex = line.startIndex

            for (idx, char) in line.enumerated() {
                if char == " " {
                    spaces += 1
                } else if char == "\t" {
                    tabs += 1
                } else {
                    restIndex = line.index(line.startIndex, offsetBy: idx)
                    break
                }
            }

            let rest = line[restIndex...]
            if (spaces + tabs == line.count) || rest.isEmpty { return }
            if rest.hasPrefix("*") { return }

            if tabs > 0 {
                tabLines += 1
            } else if spaces > 0 {
                spaceLines += 1
                indentations.append(spaces)
            } else {
                indentations.append(0)
            }
        }

        if tabLines > spaceLines {
            return .tabs
        }

        var diffCounts: [Int: Int] = [:]
        if indentations.count >= 2 {
            for i in 0..<(indentations.count - 1) {
                let diff = indentations[i + 1] - indentations[i]
                if diff >= 2 && diff <= 8 {
                    diffCounts[diff, default: 0] += 1
                }
            }
        }

        guard let bestDiff = diffCounts.keys.sorted(by: {
            let c1 = diffCounts[$0]!
            let c2 = diffCounts[$1]!
            if c1 != c2 {
                return c1 > c2
            }
            return $0 < $1
        }).first else {
            return .tabs
        }

        return .spaces(bestDiff)
    }

    /// L'indentation de tête (espaces et tabulations consécutifs, à l'identique) de la ligne contenant `index`.
    public static func leading(ofLineAt index: Int, in text: String) -> String {
        let ns = text as NSString
        guard ns.length > 0 else { return "" }
        let safeIndex = max(0, min(index, ns.length))
        let lineRange = ns.lineRange(for: NSRange(location: safeIndex, length: 0))
        var count = 0
        while lineRange.location + count < lineRange.location + lineRange.length {
            let char = ns.character(at: lineRange.location + count)
            if char == 0x20 || char == 0x09 { // espace ou tabulation
                count += 1
            } else {
                break
            }
        }
        return ns.substring(with: NSRange(location: lineRange.location, length: count))
    }

    /// Le séparateur de ligne du fichier : `\r\n` si le texte contient CRLF, sinon `\n`.
    public static func lineEnding(in text: String) -> String {
        text.contains("\r\n") ? "\r\n" : "\n"
    }
}
