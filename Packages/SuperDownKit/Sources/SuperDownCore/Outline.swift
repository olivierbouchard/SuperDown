import Foundation

/// Un titre du plan du document (Q152, 6/11).
public struct OutlineHeading: Equatable, Sendable {
    /// 1 à 6.
    public var level: Int
    /// Le texte visible du titre (sans `#`, `**`, adresses de liens ni appels de note), espaces réduits.
    public var title: String
    /// La première ligne du titre et son début : la section commence là.
    public var line: Int
    public var lineStart: Int
    /// Le début du texte visible : le curseur s'y place quand on saute au titre.
    public var textStart: Int

    public init(level: Int, title: String, line: Int, lineStart: Int, textStart: Int) {
        self.level = level
        self.title = title
        self.line = line
        self.lineStart = lineStart
        self.textStart = textStart
    }
}

/// Le plan d'une page markdown : ses titres, pris de l'analyse.
///
/// - Les deux formes : `# Titre` et le titre souligné (`===`, `---`), même sur plusieurs lignes (jointes par une espace).
/// - Seulement ce que l'analyse affiche comme un titre : rien dans un bloc de code, ni dans l'en-tête YAML, ni dans un
///   bloc repliable ou un encadré fermé (ses lignes sont cachées).
/// - Un titre dans une citation, un encadré ou une liste en fait partie (règle de GitHub).
/// - Un titre vide (`#` seul, en cours de frappe) n'en fait pas partie.
public enum Outline {
    public static func headings(_ a: Analysis) -> [OutlineHeading] {
        let lines = a.lines
        let s = a.string
        // Les `]` des appels de note sont visibles mais dessinés comme un numéro : pas dans le titre.
        var drawnAsMarks = Set<Int>()
        var out: [OutlineHeading] = []
        var l = 0
        var marksReady = false
        while l < lines.count {
            guard case .heading(let level) = a.styles[l].kind else {
                l += 1
                continue
            }
            if !marksReady {
                for span in a.spans {
                    switch span.style {
                    case .footnote, .lineBreak:
                        for i in span.range.location..<span.range.upperBound { drawnAsMarks.insert(i) }
                    default: break
                    }
                }
                marksReady = true
            }
            var last = l
            if !isHashHeading(a, l) {
                // Titre souligné : ses lignes de texte se suivent, toutes du même niveau.
                while last + 1 < lines.count, a.styles[last + 1].kind == .heading(level), !isHashHeading(a, last + 1) {
                    last += 1
                }
            }
            var units: [unichar] = []
            var textStart: Int?
            for k in l...last {
                if k > l { units.append(0x20) }
                let start = lines.starts[k] + a.styles[k].prefix
                let end = lines.contentEnds[k] - a.styles[k].suffix
                var i = start
                while i < end {
                    if !a.hidden.isHidden(i), !drawnAsMarks.contains(i) {
                        units.append(s.character(at: i))
                        if textStart == nil { textStart = i }
                    }
                    i += 1
                }
            }
            let title = String(utf16CodeUnits: units, count: units.count)
                .split(whereSeparator: { $0.isWhitespace })
                .joined(separator: " ")
            if !title.isEmpty {
                out.append(OutlineHeading(level: level, title: title, line: l, lineStart: lines.starts[l],
                                          textStart: textStart ?? lines.starts[l] + a.styles[l].prefix))
            }
            l = last + 1
        }
        return out
    }

    /// Le titre de la section où est la position `p` (le dernier titre qui commence avant ou à `p`), ou `nil` avant le
    /// premier titre.
    public static func section(at p: Int, in headings: [OutlineHeading]) -> Int? {
        var lo = 0
        var hi = headings.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if headings[mid].lineStart <= p { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? nil : lo - 1
    }

    /// Un titre `# Titre` : son début caché contient le dièse. Un titre souligné ne cache, en début de ligne, que les
    /// `>` d'une citation ou la puce d'une liste (`#motcle` puis `---` est un titre souligné : le dièse est visible).
    static func isHashHeading(_ a: Analysis, _ l: Int) -> Bool {
        let prefix = a.styles[l].prefix
        guard prefix > 0 else { return false }
        return a.string.range(of: "#", options: .literal, range: NSRange(location: a.lines.starts[l], length: prefix)).location != NSNotFound
    }
}
