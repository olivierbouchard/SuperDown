import Foundation

/// De quel côté un passage caché « s'accroche » quand le curseur s'y pose.
///
/// - `left` : symboles dans le texte (`**`, `[`, `](url)`, `\`). Le curseur se met avant eux, collé au
///   caractère visible précédent : on continue d'écrire avec sa mise en forme (un gras se poursuit).
/// - `right` : débuts de ligne (`# `, `- [ ] `, `> `) et lignes cachées (ligne vide entre deux blocs,
///   clôtures d'un bloc de code). Le curseur se met après eux, au début du contenu visible.
public enum Attach: Hashable, Sendable {
    case left
    case right
}

/// Un passage du texte qui n'est jamais affiché en mode Notion.
public struct HiddenRange: Hashable, Sendable {
    public var range: NSRange
    public var attach: Attach

    public init(_ range: NSRange, _ attach: Attach) {
        self.range = range
        self.attach = attach
    }
}

public enum InlineStyle: Hashable, Sendable {
    case strong
    case emphasis
    case strike
    case code
    case underline
    /// Le surlignage `==texte==` d'Obsidian (`Highlights.swift`, Q152 5/11) : un fond jaune doux.
    case highlight
    case link(String)
    /// Un lien `[[nom]]` vers une autre page du Space (issue #15) : le nom cherché, sans `#titre` ni `|libellé`.
    case wikiLink(String)
    /// Le texte d'une image dans une phrase (son texte alternatif, ou le nom du fichier) : une étiquette.
    case image(String)
    /// La source LaTeX d'une équation `$…$` dans une phrase.
    case math(String)
    /// Le `>` d'un `<br>` dans une cellule de tableau, dessiné comme un petit ↵.
    case lineBreak
    /// Le `]` d'un appel de note `[^libellé]` (`Footnotes.swift`), dessiné comme un numéro en exposant : le numéro
    /// (dans l'ordre des appels) et le texte de la note (infobulle).
    case footnote(number: Int, note: String)
}

/// Une mise en forme dans le texte, sur le contenu visible (symboles exclus).
public struct InlineSpan: Hashable, Sendable {
    public var range: NSRange
    public var style: InlineStyle
}

/// Un élément entouré de symboles (gras, lien…) : son étendue entière et son contenu visible. Sert aux règles
/// d'effacement (effacer tout le contenu efface les symboles ; les symboles seuls sont protégés).
public struct InlineElement: Equatable, Sendable {
    public var whole: NSRange
    public var content: NSRange

    public var opener: NSRange { NSRange(location: whole.location, length: content.location - whole.location) }
    public var closer: NSRange { NSRange(location: content.upperBound, length: whole.upperBound - content.upperBound) }
}

/// Ce qui se dessine dans la marge au début d'un élément de liste.
public enum Marker: Hashable, Sendable {
    case bullet(level: Int)
    case number(Int)
    case task(checked: Bool)
    case toggle(open: Bool)
}

/// Un bloc repliable (`<details>` … `</details>`) repéré dans le texte.
public struct ToggleBlock: Hashable, Sendable {
    public var startLine: Int
    public var summaryLine: Int
    public var endLine: Int
    public var hasOpenAttribute: Bool
    public var title: String

    public init(startLine: Int, summaryLine: Int, endLine: Int, hasOpenAttribute: Bool, title: String) {
        self.startLine = startLine
        self.summaryLine = summaryLine
        self.endLine = endLine
        self.hasOpenAttribute = hasOpenAttribute
        self.title = title
    }
}

/// Une image du texte : `![alt](chemin)`, `<img src="…" width="…">` ou `![[nom]]` (syntaxe d'Obsidian).
public struct ImageItem: Hashable, Sendable {
    public enum Syntax: Hashable, Sendable {
        case markdown
        case html
        /// `![[nom]]` : un nom de fichier à chercher dans le dossier de la page, puis dans tout le Space.
        case wiki
    }

    public var syntax: Syntax
    /// Toute l'étendue de l'image dans le texte.
    public var range: NSRange
    /// Le chemin tel qu'il est écrit (encore encodé, `%20`), sans les chevrons `<…>`.
    public var source: String
    /// L'étendue de ce chemin dans le texte (`nil` pour une image par référence, `![a][ref]`).
    public var sourceRange: NSRange?
    public var alt: String
    /// Largeur demandée (`<img width>`, `![[nom|200]]`), en points.
    public var width: Int?
    /// La ligne d'une image seule sur sa ligne (un bloc), ou `nil` pour une image dans une phrase.
    public var line: Int?

    public init(syntax: Syntax, range: NSRange, source: String, sourceRange: NSRange?, alt: String, width: Int?, line: Int?) {
        self.syntax = syntax
        self.range = range
        self.source = source
        self.sourceRange = sourceRange
        self.alt = alt
        self.width = width
        self.line = line
    }
}

/// Une équation LaTeX : `$…$` dans une phrase ou `$$…$$` seule sur ses lignes (un bloc).
public struct EquationItem: Hashable, Sendable {
    /// Toute l'étendue de l'équation dans le texte (`$…$` ou `$$…$$`).
    public var range: NSRange
    /// L'étendue de la source LaTeX entre les `$` ou `$$`.
    public var latexRange: NSRange
    /// La source LaTeX (sans les `$` ni les sauts de ligne de bord d'un bloc `$$`).
    public var latex: String
    /// Les lignes d'une équation en bloc (`nil` pour une équation dans une phrase).
    public var blockLines: ClosedRange<Int>?

    public var isBlock: Bool { blockLines != nil }

    public init(range: NSRange, latexRange: NSRange, latex: String, blockLines: ClosedRange<Int>?) {
        self.range = range
        self.latexRange = latexRange
        self.latex = latex
        self.blockLines = blockLines
    }
}

/// L'allure d'une ligne du texte.
public struct LineStyle: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// Paragraphe (ou contenu d'un élément de liste, d'une citation).
        case text
        case heading(Int)
        /// Contenu d'un bloc de code.
        case code
        /// Séparateur horizontal.
        case rule
        /// Image seule sur sa ligne : un bloc, sans texte visible (`Analysis.images`).
        case image
        /// Équation `$$…$$` seule sur ses lignes : un bloc, sans texte visible (`Analysis.equations`).
        case equation
        /// Ligne d'un tableau (en-tête ou corps) : ses cellules sont dans `Analysis.tables`.
        case table
        /// Affiché tel quel : tableau, HTML, en-tête YAML, et tout ce que le jalon 1 ne met pas en forme.
        case raw
        /// Ligne vide visible (bloc vide, comme dans Notion).
        case empty
        /// Ligne jamais affichée : ligne vide qui sépare deux blocs, clôture d'un bloc de code.
        case hidden
    }

    public var kind: Kind = .text
    /// Niveau d'imbrication dans les listes (0 : hors liste).
    public var indent = 0
    /// Niveau d'imbrication dans les blocs repliables (0 : hors repliable).
    public var toggle = 0
    /// Profondeur de citation (0 : hors citation).
    public var quote = 0
    /// Puce, numéro, case ou triangle, sur la première ligne d'un élément de liste ou d'un repliable.
    public var marker: Marker?
    /// Longueur (UTF-16) du début de ligne caché : `# `, `- [ ] `, `> `, `<summary>`, indentation d'une suite d'élément.
    public var prefix = 0
    /// Longueur (UTF-16) de la fin de ligne cachée : `</summary>`.
    public var suffix = 0
    /// La case `[ ]` d'une tâche, pour la cocher d'un clic.
    public var taskBox: NSRange?
    /// Première et dernière ligne visibles d'un bloc de code (coins arrondis du fond).
    public var codeFirst = false
    public var codeLast = false
    /// Le langage détecté pour la coloration d'un bloc de code.
    public var codeLanguage: DocumentKind.CodeLanguage?
    /// La ligne d'ouverture (``` ou ~~~) d'un bloc de code clôturé : le menu des langages y réécrit le mot
    /// (`CodeFence`).
    public var codeOpeningFence = false
    /// L'en-tête d'un tableau (en gras sur fond léger).
    public var tableHeader = false
    /// Le type de l'encadré (`> [!NOTE]`) où est la ligne, sa première ligne (le titre) et sa dernière (`Callouts.swift`).
    public var callout: CalloutKind?
    public var calloutFirst = false
    public var calloutLast = false
    /// Sur le titre d'un encadré repliable d'Obsidian (`[!note]-` / `+`) : replié (`true`) ou déplié ; `nil` ailleurs
    /// (`Callout.applyFolds`).
    public var calloutFolded: Bool?
    /// Le numéro de la note de bas de page dont la ligne fait partie (`Footnotes.swift`), et sa première ligne
    /// (`[^libellé]: texte`, où le numéro est dessiné).
    public var footnote: Int?
    public var footnoteFirst = false

    public init() {}

    public var isHidden: Bool { kind == .hidden }
}

/// Le morceau réanalysé par l'analyse partielle : lignes `start..<newEnd` du nouveau texte, `start..<oldEnd` de
/// l'ancien. `oldLastVisibleLine` : la ligne (de l'ancien texte) où finissait le texte visible, quand la fin du
/// texte était cachée.
public struct PartialRegion: Equatable, Sendable {
    public let start: Int
    public let oldEnd: Int
    public let newEnd: Int
    public let oldLastVisibleLine: Int?
}

/// Le résultat de l'analyse d'un texte : l'allure de chaque ligne, les mises en forme, les passages cachés.
public struct Analysis {
    public let lines: TextLines
    public var styles: [LineStyle]
    public var spans: [InlineSpan]
    public var elements: [InlineElement]
    /// Positions des barres obliques d'échappement (`\*`), cachées.
    public var escapes: Set<Int>
    public var toggles: [ToggleBlock]
    public var images: [ImageItem]
    public var equations: [EquationItem] = []
    public var tables: [TableBlock] = []
    public var hidden: HiddenMap
    /// Pour l'analyse partielle (`Analyzer.update`) : les passages cachés avant leur fusion (sans celui de la fin du
    /// texte), et la dernière ligne de l'en-tête YAML (-1 sans en-tête).
    var rawHidden: [HiddenRange] = []
    var yamlEnd = -1
    /// Le texte n'a rien qui oblige à l'analyse complète (`Analyzer.hasGlobalRisk`) : `false` après une analyse
    /// partielle, inconnu (`nil`) après une analyse complète.
    var globalRisk: Bool?
    /// Après une analyse partielle, le morceau réanalysé ; ailleurs, les lignes et leur analyse sont celles d'avant
    /// (décalées). `nil` après une analyse complète.
    public internal(set) var region: PartialRegion?

    public var string: NSString { lines.string }

    /// L'en-tête YAML de la page (de son premier `---` à la fin de la ligne de clôture), ou `nil` sans en-tête.
    public var pageHeaderRange: NSRange? {
        yamlEnd >= 0 ? NSRange(location: 0, length: lines.nextStarts[yamlEnd]) : nil
    }

    /// L'image (bloc) de la ligne `l`.
    public func image(onLine l: Int) -> ImageItem? { images.first { $0.line == l } }

    /// L'équation (bloc) qui couvre la ligne `l`.
    public func equation(onLine l: Int) -> EquationItem? { equations.first { $0.blockLines?.contains(l) == true } }
}
