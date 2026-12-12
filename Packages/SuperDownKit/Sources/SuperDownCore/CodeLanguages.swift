import Foundation

/// Un langage proposé dans le menu d'un bloc de code (Q152, 7/11) : l'identifiant écrit après les ``` (celui de
/// GitHub/linguist, en minuscules ; vide pour le texte brut), le nom affiché, les mots reconnus à la lecture (alias),
/// et la coloration de SuperDown qui le prend en charge, s'il y en a une.
public struct CodeLanguageChoice: Equatable, Sendable {
    public let id: String
    public let title: String
    /// Les mots reconnus, en minuscules, l'identifiant compris.
    public let aliases: [String]
    public let highlighting: DocumentKind.CodeLanguage?

    init(_ id: String, _ title: String, _ aliases: [String] = [], _ highlighting: DocumentKind.CodeLanguage? = nil) {
        self.id = id
        self.title = title
        self.aliases = (id.isEmpty ? [] : [id]) + aliases
        self.highlighting = highlighting
    }
}

/// Les langages du menu d'un bloc de code : d'abord ceux que SuperDown colore, puis une liste courante (texte brut en
/// tête). Les identifiants et les alias suivent linguist (la bibliothèque de GitHub) ; pour C++ et C#, l'alias le
/// plus répandu (`cpp`, `csharp`), sans symbole.
public enum CodeLanguages {
    public static let plainText = CodeLanguageChoice("", "Plain text", ["text", "txt", "plain", "plaintext", "plain-text"])

    /// Les langages colorés par SuperDown (`DocumentKind.CodeLanguage`, `SyntaxHighlighter`), par ordre alphabétique.
    public static let highlighted: [CodeLanguageChoice] = [
        CodeLanguageChoice("css", "CSS", [], .css),
        CodeLanguageChoice("html", "HTML", ["htm", "xhtml"], .html),
        CodeLanguageChoice("javascript", "JavaScript", ["js", "node", "mjs", "cjs"], .javascript),
        CodeLanguageChoice("json", "JSON", [], .json),
        CodeLanguageChoice("python", "Python", ["py", "python3"], .python),
        CodeLanguageChoice("shell", "Shell", ["sh", "bash", "zsh", "shell-script"], .shell),
        CodeLanguageChoice("swift", "Swift", [], .swift),
        CodeLanguageChoice("typescript", "TypeScript", ["ts"], .typescript),
        CodeLanguageChoice("yaml", "YAML", ["yml"], .yaml),
    ]

    /// La liste courante : texte brut d'abord, puis par ordre alphabétique.
    public static let others: [CodeLanguageChoice] = [
        plainText,
        CodeLanguageChoice("c", "C"),
        CodeLanguageChoice("cpp", "C++", ["c++", "cc", "cxx", "hpp"]),
        CodeLanguageChoice("csharp", "C#", ["c#", "cs"]),
        CodeLanguageChoice("diff", "Diff", ["patch", "udiff"]),
        CodeLanguageChoice("dockerfile", "Dockerfile", ["docker", "containerfile"]),
        CodeLanguageChoice("go", "Go", ["golang"]),
        CodeLanguageChoice("java", "Java"),
        CodeLanguageChoice("kotlin", "Kotlin", ["kt", "kts"]),
        CodeLanguageChoice("latex", "LaTeX", ["tex"]),
        CodeLanguageChoice("lua", "Lua"),
        CodeLanguageChoice("makefile", "Makefile", ["make", "mk"]),
        CodeLanguageChoice("markdown", "Markdown", ["md", "mkd"]),
        CodeLanguageChoice("objective-c", "Objective-C", ["objc", "obj-c", "objectivec"]),
        CodeLanguageChoice("php", "PHP"),
        CodeLanguageChoice("powershell", "PowerShell", ["pwsh", "ps1", "posh"]),
        CodeLanguageChoice("r", "R"),
        CodeLanguageChoice("ruby", "Ruby", ["rb"]),
        CodeLanguageChoice("rust", "Rust", ["rs"]),
        CodeLanguageChoice("sql", "SQL"),
        CodeLanguageChoice("toml", "TOML"),
        CodeLanguageChoice("xml", "XML", ["xsd", "rss"]),
    ]

    public static let all: [CodeLanguageChoice] = highlighted + others

    private static let byWord: [String: CodeLanguageChoice] = {
        var d: [String: CodeLanguageChoice] = [:]
        for c in all { for a in c.aliases { d[a] = c } }
        return d
    }()

    /// Le langage d'un mot écrit après les ``` (casse indifférente) ; un mot vide : le texte brut ; `nil` : inconnu.
    public static func choice(forWord word: String) -> CodeLanguageChoice? {
        word.isEmpty ? plainText : byWord[word.lowercased()]
    }
}

/// La ligne d'ouverture d'un bloc de code clôturé (``` ou ~~~) et ce qui s'y lit : le mot du langage et les lignes du
/// bloc. Les blocs indentés (sans clôture) n'en ont pas.
public struct CodeFence: Equatable, Sendable {
    /// La ligne d'ouverture (cachée, sauf pour un bloc vide ou réduit à elle).
    public let fenceLine: Int
    /// Les lignes affichées du bloc (pour placer l'étiquette).
    public let visibleLines: ClosedRange<Int>
    /// Les lignes du code, sans les clôtures (`nil` : aucune).
    public let contentLines: ClosedRange<Int>?
    /// Le mot du langage tel qu'écrit, et sa place dans le texte (longueur 0 sans mot : juste après la clôture).
    public let word: String
    public let wordRange: NSRange
    /// La fin de la clôture (les ``` ou ~~~).
    let fenceEnd: Int
    /// D'autres informations suivent le mot (`title="a.js"`, `{1,3}`).
    let hasMoreInfo: Bool

    /// Le langage reconnu (le texte brut sans mot) ; `nil` pour un mot inconnu.
    public var choice: CodeLanguageChoice? { CodeLanguages.choice(forWord: word) }

    /// Le nom affiché sur l'étiquette : celui du langage, ou le mot tel qu'écrit s'il est inconnu.
    public var title: String { choice?.title ?? word }

    /// Un bloc ```mermaid (casse indifférente) : son diagramme peut s'ouvrir dans la visionneuse (Q216).
    public var isMermaid: Bool { word.lowercased() == "mermaid" }

    /// Le bloc clôturé dont la ligne `l` fait partie (une ligne du code, ou la ligne d'ouverture) ; `nil` hors d'un
    /// bloc clôturé.
    public static func at(line l: Int, in a: Analysis) -> CodeFence? {
        guard l >= 0, l < a.styles.count, a.lines.count == a.styles.count else { return nil }
        var k = l
        while !a.styles[k].codeOpeningFence {
            guard a.styles[k].kind == .code, k > 0 else { return nil }
            k -= 1
        }
        let fenceLine = k
        // Les lignes affichées qui suivent l'ouverture, jusqu'à la clôture cachée ou la fin du bloc.
        var end = fenceLine
        while end + 1 < a.styles.count, a.styles[end + 1].kind == .code, !a.styles[end + 1].codeOpeningFence { end += 1 }
        let lines = a.lines
        let text = lines.string
        // La clôture : après les espaces et les marques de citation.
        var i = lines.starts[fenceLine]
        let lineEnd = lines.contentEnds[fenceLine]
        func at(_ p: Int) -> unichar { text.character(at: p) }
        while i < lineEnd, at(i) == 0x20 || at(i) == 0x09 || at(i) == 0x3E { i += 1 }
        guard i < lineEnd, at(i) == 0x60 || at(i) == 0x7E else { return nil }
        let fenceChar = at(i)
        let fenceStart = i
        while i < lineEnd, at(i) == fenceChar { i += 1 }
        let fenceEnd = i
        guard fenceEnd - fenceStart >= 3 else { return nil }
        while i < lineEnd, at(i) == 0x20 || at(i) == 0x09 { i += 1 }
        let wordStart = i
        while i < lineEnd, at(i) != 0x20, at(i) != 0x09 { i += 1 }
        let wordRange = wordStart == i ? NSRange(location: fenceEnd, length: 0) : NSRange(location: wordStart, length: i - wordStart)
        var rest = i
        while rest < lineEnd, at(rest) == 0x20 || at(rest) == 0x09 { rest += 1 }

        let hidden = a.styles[fenceLine].kind == .hidden
        var content: ClosedRange<Int>? = end > fenceLine ? (fenceLine + 1)...end : nil
        // Ouverture affichée (bloc vide « ```\n``` ») : la dernière ligne peut être la clôture.
        if !hidden, let c = content, Self.isClosingFence(lines.content(c.upperBound), char: fenceChar, length: fenceEnd - fenceStart) {
            content = c.lowerBound < c.upperBound ? c.lowerBound...(c.upperBound - 1) : nil
        }
        let visible = hidden && end > fenceLine ? (fenceLine + 1)...end : fenceLine...end
        return CodeFence(fenceLine: fenceLine, visibleLines: visible, contentLines: content,
                         word: text.substring(with: wordRange), wordRange: wordRange, fenceEnd: fenceEnd,
                         hasMoreInfo: rest < lineEnd)
    }

    static func isClosingFence(_ line: String, char: unichar, length: Int) -> Bool {
        let t = line.drop { $0 == " " || $0 == "\t" || $0 == ">" }.trimmingCharacters(in: .whitespaces)
        return t.utf16.count >= length && t.utf16.allSatisfy { $0 == char }
    }

    /// Le texte du code (sans clôtures ni marques de citation), lignes jointes par `\n` : ce que copie « Copy ».
    public func content(in a: Analysis) -> String {
        guard let c = contentLines else { return "" }
        return c.map { l -> String in
            let start = a.lines.starts[l] + a.styles[l].prefix
            return a.lines.string.substring(with: NSRange(location: start, length: max(0, a.lines.contentEnds[l] - start)))
        }.joined(separator: "\n")
    }

    /// Change le langage : seul le mot après la clôture est réécrit (ajouté, remplacé ou enlevé). `nil` : c'est déjà
    /// ce langage (un alias compris).
    public func setLanguage(_ new: CodeLanguageChoice, caret: Int) -> Edit? {
        guard choice != new else { return nil }
        var range = wordRange
        var replacement = new.id
        if new.id.isEmpty {
            if hasMoreInfo {
                // Le mot suivant deviendrait le langage : on écrit `text`.
                replacement = "text"
            } else {
                // Le mot et les espaces qui le séparent de la clôture.
                range = NSRange(location: fenceEnd, length: wordRange.upperBound - fenceEnd)
            }
        }
        let delta = (replacement as NSString).length - range.length
        let newCaret = caret >= range.upperBound ? caret + delta : min(caret, range.location + (replacement as NSString).length)
        return Edit([Edit.Change(range, replacement)], caret: newCaret)
    }
}
