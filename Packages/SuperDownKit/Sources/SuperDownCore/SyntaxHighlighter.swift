import Foundation

/// Les catégories syntaxiques pour la coloration de code dans SuperDown.
public enum SyntaxCategory: Hashable, Sendable {
    case keyword
    case string
    case comment
    case number
    case key
}

/// L'état de l'analyseur syntaxique à la fin d'une ligne, transmis à la ligne suivante.
public enum LineState: Hashable, Sendable {
    case normal
    case blockComment(depth: Int = 1)
    case htmlComment
    case multilineStringDouble // """
    case multilineStringSingle // '''
    case templateLiteral       // `
}

/// Un jeton syntaxique identifié dans une ligne (étendue UTF-16 relative à la ligne).
public struct SyntaxToken: Equatable, Sendable {
    public var range: NSRange
    public var category: SyntaxCategory

    public init(range: NSRange, category: SyntaxCategory) {
        self.range = range
        self.category = category
    }
}

/// Analyseur syntaxique maison, léger et pur (sans regex recompilée, scanner direct sur UTF-16 de NSString).
public struct SyntaxHighlighter {

    // MARK: - Tables statiques de mots-clés

    private static let swiftKeywords: Set<String> = [
        "associatedtype", "async", "await", "break", "case", "catch", "class", "continue",
        "default", "defer", "deinit", "do", "else", "enum", "extension", "fallthrough",
        "false", "fileprivate", "final", "for", "func", "get", "guard", "if", "import",
        "in", "init", "inout", "internal", "is", "let", "mutating", "nil", "nonisolated",
        "open", "operator", "override", "private", "protocol", "public", "repeat", "rethrows",
        "return", "self", "set", "some", "static", "struct", "subscript", "super", "switch",
        "throw", "throws", "true", "try", "typealias", "var", "where", "while", "Self"
    ]

    private static let pythonKeywords: Set<String> = [
        "and", "as", "assert", "async", "await", "break", "case", "class", "continue",
        "def", "del", "elif", "else", "except", "False", "finally", "for", "from",
        "global", "if", "import", "in", "is", "lambda", "match", "None", "nonlocal",
        "not", "or", "pass", "raise", "return", "True", "try", "while", "with", "yield"
    ]

    private static let jsTsKeywords: Set<String> = [
        "as", "async", "await", "break", "case", "catch", "class", "const", "continue",
        "debugger", "default", "delete", "do", "else", "export", "extends", "false",
        "finally", "for", "from", "function", "get", "if", "implements", "import", "in",
        "instanceof", "interface", "let", "new", "null", "of", "package", "private",
        "protected", "public", "return", "set", "static", "super", "switch", "this",
        "throw", "true", "try", "type", "typeof", "var", "void", "while", "with", "yield"
    ]

    private static let jsonKeywords: Set<String> = [
        "true", "false", "null"
    ]

    private static let yamlKeywords: Set<String> = [
        "true", "false", "null", "yes", "no", "on", "off", "True", "False"
    ]

    private static let shellKeywords: Set<String> = [
        "alias", "case", "do", "done", "echo", "elif", "else", "esac", "exit", "export",
        "fi", "for", "function", "if", "in", "local", "return", "select", "set", "source",
        "then", "until", "unset", "while"
    ]

    private static let cssKeywords: Set<String> = [
        "@import", "@media", "@keyframes", "@font-face", "@supports", "@page",
        "!important", "from", "to"
    ]

    // MARK: - API Publique

    public static func highlight(line: String, language: DocumentKind.CodeLanguage, state: LineState = .normal) -> (tokens: [SyntaxToken], endState: LineState) {
        highlight(line: line as NSString, language: language, state: state)
    }

    public static func highlight(line: NSString, language: DocumentKind.CodeLanguage, state: LineState = .normal) -> (tokens: [SyntaxToken], endState: LineState) {
        let length = line.length
        guard length > 0 else { return ([], state) }

        var tokens: [SyntaxToken] = []
        var currentState = state
        var i = 0

        // 1. Reprise depuis l'état précédent
        switch currentState {
        case .blockComment(var depth):
            let isSwift = (language == .swift)
            while i < length {
                let c = line.character(at: i)
                if isSwift, c == 0x2F /* / */, i + 1 < length, line.character(at: i + 1) == 0x2A /* * */ {
                    depth += 1
                    i += 2
                } else if c == 0x2A /* * */, i + 1 < length, line.character(at: i + 1) == 0x2F /* / */ {
                    depth -= 1
                    i += 2
                    if depth <= 0 {
                        currentState = .normal
                        break
                    }
                } else {
                    i += 1
                }
            }
            tokens.append(SyntaxToken(range: NSRange(location: 0, length: i), category: .comment))
            if currentState != .normal {
                return (tokens, .blockComment(depth: depth))
            }

        case .htmlComment:
            while i < length {
                if line.character(at: i) == 0x2D /* - */, i + 2 < length,
                   line.character(at: i + 1) == 0x2D /* - */, line.character(at: i + 2) == 0x3E /* > */ {
                    i += 3
                    currentState = .normal
                    break
                }
                i += 1
            }
            tokens.append(SyntaxToken(range: NSRange(location: 0, length: i), category: .comment))
            if currentState != .normal {
                return (tokens, .htmlComment)
            }

        case .multilineStringDouble:
            while i < length {
                if line.character(at: i) == 0x5C /* \ */ {
                    i += min(2, length - i)
                    continue
                }
                if line.character(at: i) == 0x22 /* " */, i + 2 < length,
                   line.character(at: i + 1) == 0x22, line.character(at: i + 2) == 0x22 {
                    i += 3
                    currentState = .normal
                    break
                }
                i += 1
            }
            tokens.append(SyntaxToken(range: NSRange(location: 0, length: i), category: .string))
            if currentState != .normal {
                return (tokens, .multilineStringDouble)
            }

        case .multilineStringSingle:
            while i < length {
                if line.character(at: i) == 0x5C /* \ */ {
                    i += min(2, length - i)
                    continue
                }
                if line.character(at: i) == 0x27 /* ' */, i + 2 < length,
                   line.character(at: i + 1) == 0x27, line.character(at: i + 2) == 0x27 {
                    i += 3
                    currentState = .normal
                    break
                }
                i += 1
            }
            tokens.append(SyntaxToken(range: NSRange(location: 0, length: i), category: .string))
            if currentState != .normal {
                return (tokens, .multilineStringSingle)
            }

        case .templateLiteral:
            while i < length {
                let c = line.character(at: i)
                if c == 0x5C /* \ */ {
                    i += min(2, length - i)
                    continue
                }
                if c == 0x60 /* ` */ {
                    i += 1
                    currentState = .normal
                    break
                }
                i += 1
            }
            tokens.append(SyntaxToken(range: NSRange(location: 0, length: i), category: .string))
            if currentState != .normal {
                return (tokens, .templateLiteral)
            }

        case .normal:
            break
        }

        // 2. Scan normal
        while i < length {
            let c = line.character(at: i)

            // Espaces
            if c == 0x20 || c == 0x09 {
                i += 1
                continue
            }

            // Commentaires
            // HTML <!--
            if language == .html, c == 0x3C /* < */, i + 3 < length,
               line.character(at: i + 1) == 0x21 /* ! */,
               line.character(at: i + 2) == 0x2D /* - */,
               line.character(at: i + 3) == 0x2D /* - */ {
                let start = i
                i += 4
                var closed = false
                while i < length {
                    if line.character(at: i) == 0x2D, i + 2 < length,
                       line.character(at: i + 1) == 0x2D, line.character(at: i + 2) == 0x3E {
                        i += 3
                        closed = true
                        break
                    }
                    i += 1
                }
                tokens.append(SyntaxToken(range: NSRange(location: start, length: i - start), category: .comment))
                if !closed {
                    return (tokens, .htmlComment)
                }
                continue
            }

            // Swift, JS, TS, CSS : /* ... */
            if (language == .swift || language == .javascript || language == .typescript || language == .css || language == .json),
               c == 0x2F /* / */, i + 1 < length, line.character(at: i + 1) == 0x2A /* * */ {
                let start = i
                i += 2
                var depth = 1
                let isSwift = (language == .swift)
                var closed = false
                while i < length {
                    let ch = line.character(at: i)
                    if isSwift, ch == 0x2F, i + 1 < length, line.character(at: i + 1) == 0x2A {
                        depth += 1
                        i += 2
                    } else if ch == 0x2A, i + 1 < length, line.character(at: i + 1) == 0x2F {
                        depth -= 1
                        i += 2
                        if depth <= 0 {
                            closed = true
                            break
                        }
                    } else {
                        i += 1
                    }
                }
                tokens.append(SyntaxToken(range: NSRange(location: start, length: i - start), category: .comment))
                if !closed {
                    return (tokens, .blockComment(depth: depth))
                }
                continue
            }

            // Swift, JS, TS : // ...
            if (language == .swift || language == .javascript || language == .typescript || language == .json),
               c == 0x2F /* / */, i + 1 < length, line.character(at: i + 1) == 0x2F /* / */ {
                tokens.append(SyntaxToken(range: NSRange(location: i, length: length - i), category: .comment))
                return (tokens, .normal)
            }

            // Python, Shell, YAML : # ...
            if (language == .python || language == .shell || language == .yaml), c == 0x23 /* # */ {
                tokens.append(SyntaxToken(range: NSRange(location: i, length: length - i), category: .comment))
                return (tokens, .normal)
            }

            // Chaînes multilignes
            // Python / Swift : """
            if (language == .python || language == .swift),
               c == 0x22 /* " */, i + 2 < length, line.character(at: i + 1) == 0x22, line.character(at: i + 2) == 0x22 {
                let start = i
                i += 3
                var closed = false
                while i < length {
                    if line.character(at: i) == 0x5C {
                        i += min(2, length - i)
                        continue
                    }
                    if line.character(at: i) == 0x22, i + 2 < length,
                       line.character(at: i + 1) == 0x22, line.character(at: i + 2) == 0x22 {
                        i += 3
                        closed = true
                        break
                    }
                    i += 1
                }
                tokens.append(SyntaxToken(range: NSRange(location: start, length: i - start), category: .string))
                if !closed {
                    return (tokens, .multilineStringDouble)
                }
                continue
            }

            // Python : '''
            if language == .python,
               c == 0x27 /* ' */, i + 2 < length, line.character(at: i + 1) == 0x27, line.character(at: i + 2) == 0x27 {
                let start = i
                i += 3
                var closed = false
                while i < length {
                    if line.character(at: i) == 0x5C {
                        i += min(2, length - i)
                        continue
                    }
                    if line.character(at: i) == 0x27, i + 2 < length,
                       line.character(at: i + 1) == 0x27, line.character(at: i + 2) == 0x27 {
                        i += 3
                        closed = true
                        break
                    }
                    i += 1
                }
                tokens.append(SyntaxToken(range: NSRange(location: start, length: i - start), category: .string))
                if !closed {
                    return (tokens, .multilineStringSingle)
                }
                continue
            }

            // JS / TS : template literal `
            if (language == .javascript || language == .typescript), c == 0x60 /* ` */ {
                let start = i
                i += 1
                var closed = false
                while i < length {
                    let ch = line.character(at: i)
                    if ch == 0x5C {
                        i += min(2, length - i)
                        continue
                    }
                    if ch == 0x60 {
                        i += 1
                        closed = true
                        break
                    }
                    i += 1
                }
                tokens.append(SyntaxToken(range: NSRange(location: start, length: i - start), category: .string))
                if !closed {
                    return (tokens, .templateLiteral)
                }
                continue
            }

            // Chaînes simples ou doubles "..." et '...'
            let isStringQuote = (c == 0x22 /* " */ || (c == 0x27 /* ' */ && language != .swift))
            if isStringQuote {
                let quoteChar = c
                let start = i
                i += 1
                while i < length {
                    let ch = line.character(at: i)
                    if ch == 0x5C /* \ */ {
                        i += min(2, length - i)
                        continue
                    }
                    if ch == quoteChar {
                        i += 1
                        break
                    }
                    i += 1
                }
                let strRange = NSRange(location: start, length: i - start)

                // En JSON ou YAML : si la chaîne est suivie de ':', c'est une clé !
                if language == .json || language == .yaml {
                    var peek = i
                    while peek < length, line.character(at: peek) == 0x20 || line.character(at: peek) == 0x09 {
                        peek += 1
                    }
                    if peek < length, line.character(at: peek) == 0x3A /* : */ {
                        tokens.append(SyntaxToken(range: strRange, category: .key))
                        continue
                    }
                }

                tokens.append(SyntaxToken(range: strRange, category: .string))
                continue
            }

            // Shell : variables $x, ${var}, $1, $? etc.
            if language == .shell, c == 0x24 /* $ */ {
                let start = i
                i += 1
                if i < length {
                    let nextC = line.character(at: i)
                    if nextC == 0x7B /* { */ {
                        i += 1
                        while i < length, line.character(at: i) != 0x7D /* } */ {
                            i += 1
                        }
                        if i < length { i += 1 } // consomme '}'
                    } else if (nextC >= 0x30 && nextC <= 0x39) || nextC == 0x3F || nextC == 0x2A || nextC == 0x40 || nextC == 0x23 || nextC == 0x24 || nextC == 0x21 {
                        i += 1
                    } else if isIdentStart(nextC) {
                        while i < length, isIdentContinue(line.character(at: i)) {
                            i += 1
                        }
                    }
                }
                tokens.append(SyntaxToken(range: NSRange(location: start, length: i - start), category: .key))
                continue
            }

            // HTML : Balises et attributs
            if language == .html, c == 0x3C /* < */ {
                let start = i
                i += 1
                // <!DOCTYPE ...>
                if i + 7 <= length {
                    let sub = line.substring(with: NSRange(location: start, length: min(9, length - start))).lowercased()
                    if sub.hasPrefix("<!doctype") {
                        let docStart = start
                        while i < length, line.character(at: i) != 0x3E /* > */ {
                            i += 1
                        }
                        if i < length { i += 1 }
                        tokens.append(SyntaxToken(range: NSRange(location: docStart, length: i - docStart), category: .keyword))
                        continue
                    }
                }

                // Fermeture </tag>
                if i < length, line.character(at: i) == 0x2F /* / */ {
                    i += 1
                }

                // Nom de la balise
                let tagStart = i
                while i < length, isHtmlTagChar(line.character(at: i)) {
                    i += 1
                }
                if i > tagStart {
                    tokens.append(SyntaxToken(range: NSRange(location: tagStart, length: i - tagStart), category: .key))
                }

                // Attributs dans la balise jusqu'à >
                while i < length {
                    let ch = line.character(at: i)
                    if ch == 0x3E /* > */ {
                        i += 1
                        break
                    }
                    if ch == 0x20 || ch == 0x09 || ch == 0x2F /* / */ || ch == 0x3D /* = */ {
                        i += 1
                        continue
                    }
                    if ch == 0x22 /* " */ || ch == 0x27 /* ' */ {
                        let quote = ch
                        let qStart = i
                        i += 1
                        while i < length, line.character(at: i) != quote {
                            if line.character(at: i) == 0x5C { i += min(2, length - i); continue }
                            i += 1
                        }
                        if i < length { i += 1 }
                        tokens.append(SyntaxToken(range: NSRange(location: qStart, length: i - qStart), category: .string))
                        continue
                    }

                    // Nom d'attribut
                    let attrStart = i
                    while i < length {
                        let ach = line.character(at: i)
                        if ach == 0x3E || ach == 0x3D || ach == 0x20 || ach == 0x09 || ach == 0x2F {
                            break
                        }
                        i += 1
                    }
                    if i > attrStart {
                        tokens.append(SyntaxToken(range: NSRange(location: attrStart, length: i - attrStart), category: .key))
                    }
                }
                continue
            }

            // Nombres (0x1F, 1_000, 3.14, 0b10, 42)
            if isDigit(c) && (i == 0 || !isIdentContinue(line.character(at: i - 1))) {
                let start = i
                var isHex = false
                var isBin = false
                var isOct = false

                if c == 0x30 /* 0 */, i + 1 < length {
                    let next = line.character(at: i + 1)
                    if next == 0x78 || next == 0x58 /* x / X */ {
                        isHex = true
                        i += 2
                    } else if next == 0x62 || next == 0x42 /* b / B */ {
                        isBin = true
                        i += 2
                    } else if next == 0x6F || next == 0x4F /* o / O */ {
                        isOct = true
                        i += 2
                    }
                }

                if isHex {
                    while i < length, isHexDigit(line.character(at: i)) || line.character(at: i) == 0x5F /* _ */ {
                        i += 1
                    }
                } else if isBin {
                    while i < length, line.character(at: i) == 0x30 || line.character(at: i) == 0x31 || line.character(at: i) == 0x5F {
                        i += 1
                    }
                } else if isOct {
                    while i < length, (line.character(at: i) >= 0x30 && line.character(at: i) <= 0x37) || line.character(at: i) == 0x5F {
                        i += 1
                    }
                } else {
                    while i < length, isDigit(line.character(at: i)) || line.character(at: i) == 0x5F {
                        i += 1
                    }
                    // Partie décimale
                    if i + 1 < length, line.character(at: i) == 0x2E /* . */, isDigit(line.character(at: i + 1)) {
                        i += 2
                        while i < length, isDigit(line.character(at: i)) || line.character(at: i) == 0x5F {
                            i += 1
                        }
                    }
                    // Exposant e/E
                    if i + 1 < length, (line.character(at: i) == 0x65 || line.character(at: i) == 0x45) {
                        var expIdx = i + 1
                        if expIdx < length, line.character(at: expIdx) == 0x2B || line.character(at: expIdx) == 0x2D {
                            expIdx += 1
                        }
                        if expIdx < length, isDigit(line.character(at: expIdx)) {
                            i = expIdx + 1
                            while i < length, isDigit(line.character(at: i)) || line.character(at: i) == 0x5F {
                                i += 1
                            }
                        }
                    }
                }

                // Vérifie que le nombre n'est pas collé à une lettre identifiant
                if language != .css, i < length, isIdentStart(line.character(at: i)) {
                    // C'est un identifiant commençant par des chiffres, skip
                    while i < length, isIdentContinue(line.character(at: i)) {
                        i += 1
                    }
                } else {
                    tokens.append(SyntaxToken(range: NSRange(location: start, length: i - start), category: .number))
                }
                continue
            }

            // Identifiants, Mots-clés, Clés YAML et Propriétés CSS
            if isIdentStart(c) || (language == .css && (c == 0x2D /* - */ || c == 0x40 /* @ */ || c == 0x21 /* ! */)) {
                let start = i
                while i < length, isIdentContinue(line.character(at: i)) || (language == .css && line.character(at: i) == 0x2D) {
                    i += 1
                }
                let wordRange = NSRange(location: start, length: i - start)
                let word = line.substring(with: wordRange)

                // 1. Clé YAML : identifier:
                if language == .yaml {
                    var peek = i
                    while peek < length, line.character(at: peek) == 0x20 || line.character(at: peek) == 0x09 {
                        peek += 1
                    }
                    if peek < length, line.character(at: peek) == 0x3A /* : */ {
                        tokens.append(SyntaxToken(range: wordRange, category: .key))
                        continue
                    }
                }

                // 2. Propriété CSS : property:
                if language == .css {
                    var peek = i
                    while peek < length, line.character(at: peek) == 0x20 || line.character(at: peek) == 0x09 {
                        peek += 1
                    }
                    if peek < length, line.character(at: peek) == 0x3A /* : */,
                       (peek + 1 >= length || line.character(at: peek + 1) != 0x3A) { // exclut pseudo-éléments ::
                        tokens.append(SyntaxToken(range: wordRange, category: .key))
                        continue
                    }
                }

                // 3. Mots-clés
                if isKeyword(word, in: language) {
                    tokens.append(SyntaxToken(range: wordRange, category: .keyword))
                    continue
                }

                continue
            }

            // Tout autre caractère (ponctuation, opérateurs)
            i += 1
        }

        return (tokens, .normal)
    }

    // MARK: - Helpers

    @inline(__always)
    private static func isIdentStart(_ c: unichar) -> Bool {
        (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F /* _ */ || c == 0x24 /* $ */
    }

    @inline(__always)
    private static func isIdentContinue(_ c: unichar) -> Bool {
        isIdentStart(c) || (c >= 0x30 && c <= 0x39) || c == 0x2D /* - */
    }

    @inline(__always)
    private static func isHtmlTagChar(_ c: unichar) -> Bool {
        (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39) || c == 0x2D || c == 0x5F || c == 0x3A
    }

    @inline(__always)
    private static func isDigit(_ c: unichar) -> Bool {
        c >= 0x30 && c <= 0x39
    }

    @inline(__always)
    private static func isHexDigit(_ c: unichar) -> Bool {
        isDigit(c) || (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66)
    }

    private static func isKeyword(_ word: String, in language: DocumentKind.CodeLanguage) -> Bool {
        switch language {
        case .swift:
            return swiftKeywords.contains(word)
        case .python:
            return pythonKeywords.contains(word)
        case .javascript, .typescript:
            return jsTsKeywords.contains(word)
        case .json:
            return jsonKeywords.contains(word)
        case .yaml:
            return yamlKeywords.contains(word)
        case .shell:
            return shellKeywords.contains(word)
        case .css:
            return cssKeywords.contains(word)
        case .html:
            return word.lowercased() == "<!doctype" || word.lowercased() == "!doctype"
        }
    }
}
