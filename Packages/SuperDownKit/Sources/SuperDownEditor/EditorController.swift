import AppKit
import SuperDownCore
import UniformTypeIdentifiers

/// L'éditeur d'un document : la zone de texte TextKit 2, l'analyse du markdown tenue à jour à chaque frappe,
/// et la mise en forme des seules lignes qui changent.
public final class EditorController: NSObject, NSTextStorageDelegate, NSTextViewDelegate, NSTextLayoutManagerDelegate {
    public let scrollView: NSScrollView
    public let textView: MarkdownTextView
    public private(set) var analysis: Analysis { didSet { analysisVersion &+= 1 } }
    /// Change à chaque nouvelle analyse (l'index de mise en forme, `styleIndex`, la suit).
    var analysisVersion = 0
    /// Les lignes (de l'analyse) pas encore mises en forme : gros document, mis en forme par morceaux (`LazyStyling`).
    var unstyledLines = IndexSet()
    var styleIndexCache: (version: Int, index: StyleIndex)?
    var styleTuning = StyleTuning()
    var backgroundStylingScheduled = false
    /// Lignes en attente trouvées dans la partie visible juste après sa mise en page (rattrapées : la vérification des
    /// tests, qui veulent zéro).
    var lateViewportStylings = 0
    /// Appelé après chaque modification du texte par l'utilisateur.
    public var onChange: (() -> Void)?
    /// L'historique d'annulation à utiliser (celui du document, pour qu'il sache qu'il est modifié).
    public var undoManagerProvider: (() -> UndoManager?)?

    /// Genre du document (markdown, plainText, code).
    public var documentKind: DocumentKind = .markdown {
        didSet {
            guard documentKind != oldValue else { return }
            _cachedTextLines = nil
            applyTextOptions()
            restyleAll()
            formattingBar?.selectionChanged()
            NotificationCenter.default.post(name: Self.documentKindDidChange, object: self)
        }
    }
    /// Posté (objet : l'éditeur) quand le genre du document change : le plan (`OutlineController`) n'existe que pour le
    /// markdown.
    public static let documentKindDidChange = Notification.Name("SuperDownEditorDocumentKindDidChange")

    /// L'état de fin de chaque ligne de code (rien d'autre en mémoire).
    public internal(set) var lineEndStates: [LineState] = []
    /// Compteur de lignes rescannées à la frappe (exposé aux tests).
    public internal(set) var rescannedLineCount: Int = 0

    /// Mode markdown brut : le texte du fichier, sans mise en forme.
    public var isRaw = false {
        didSet {
            guard documentKind.isMarkdown, isRaw != oldValue else { return }
            let selection = textView.selectedRange()
            applyTypingAttributes()
            restyleAll()
            textView.setSelectedRange(selection)
            updateCodeBlockControls()
            formattingBar?.selectionChanged()
            // Le mode brut montre l'en-tête tel quel : l'icône et la couverture s'effacent (ou reviennent).
            onPageHeaderChange?()
        }
    }

    /// L'icône (un emoji) et la couverture (chemin d'une image) de la page : les champs `icon:` et `cover:` de son
    /// en-tête YAML (`PageHeader`), tenus à jour à chaque modification du texte.
    public internal(set) var pageIcon: String?
    public internal(set) var pageCover: String?
    /// Appelé quand l'en-tête de la page change (ajout, retrait ou remplacement d'un champ, ⌘Z, fichier relu) et quand
    /// le mode brut change : la vue de l'en-tête se met à jour.
    public var onPageHeaderChange: (() -> Void)?
    /// Le texte de l'en-tête au dernier calcul : l'icône et la couverture ne se relisent que s'il change.
    private var pageHeaderText = ""

    /// Relit l'icône et la couverture si l'en-tête a changé (la frappe dans le corps de la page ne coûte qu'une
    /// comparaison de quelques lignes).
    func refreshPageHeader() {
        guard documentKind.isMarkdown else {
            pageIcon = nil
            pageCover = nil
            return
        }
        let header = analysis.pageHeaderRange.map { analysis.string.substring(with: $0) } ?? ""
        guard header != pageHeaderText else { return }
        pageHeaderText = header
        let values = PageHeader.values(inHeader: header)
        pageIcon = values.icon
        pageCover = values.cover
        onPageHeaderChange?()
    }

    public var theme = EditorTheme() {
        didSet {
            guard theme != oldValue else { return }
            applyTextOptions()
            if theme.fullWidth != oldValue.fullWidth { textView.setFrameSize(textView.frame.size) }
            if theme.fontSize != oldValue.fontSize || theme.font != oldValue.font {
                tableRowWidths = [:]
                restyleAll()
            } else if theme.remoteImages != oldValue.remoteImages {
                restyleImageLines()
            }
            onThemeChange?()
        }
    }
    /// Appelé après un changement de thème (le titre de la page suit la police).
    public var onThemeChange: (() -> Void)?

    /// Correcteur et ponctuation typographique, posés explicitement : sinon NSTextView suit le réglage global de
    /// macOS (« Use smart quotes and dashes »), activé d'office.
    /// Dans un fichier de code, tout est forcé à false quel que soit le thème.
    private func applyTextOptions() {
        applyTypingAttributes()
        if documentKind.isCode {
            textView.isAutomaticQuoteSubstitutionEnabled = false
            textView.isAutomaticDashSubstitutionEnabled = false
            textView.isAutomaticTextReplacementEnabled = false
            textView.isAutomaticSpellingCorrectionEnabled = false
            textView.isContinuousSpellCheckingEnabled = false
        } else {
            textView.isContinuousSpellCheckingEnabled = theme.spellCheck
            textView.isAutomaticQuoteSubstitutionEnabled = theme.smartPunctuation
            textView.isAutomaticDashSubstitutionEnabled = theme.smartPunctuation
            textView.isAutomaticTextReplacementEnabled = NSSpellChecker.isAutomaticTextReplacementEnabled
            textView.isAutomaticSpellingCorrectionEnabled = NSSpellChecker.isAutomaticSpellingCorrectionEnabled
        }
    }

    /// La ligne vide après le dernier saut de ligne (ou la page vide) n'a aucun caractère : TextKit 2 la mesure, et le
    /// curseur avec, d'après les attributs de frappe. Sans eux, la police par défaut de macOS (12 pt) y donnait un
    /// curseur plus petit que dans le texte (issue #22).
    private func applyTypingAttributes() {
        let mono = documentKind.isCode || (documentKind.isMarkdown && isRaw)
        let ps = NSMutableParagraphStyle()
        ps.lineHeightMultiple = 1.2
        textView.typingAttributes = [.font: mono ? theme.mono : theme.body, .foregroundColor: NSColor.labelColor,
                                     .paragraphStyle: ps]
    }

    var storage: NSTextStorage { textView.textStorage! }
    private var signatures: [Int] = []
    /// Largeurs mesurées des lignes de tableau, par texte de ligne (`rowWidths`).
    var tableRowWidths: [String: RowWidths] = [:]
    /// La grille de chaque tableau, par sa première ligne : retrouvée quand tout le tableau est remis en forme.
    var tableGrids: [Int: TableGrid] = [:]
    /// Le curseur est remis à sa place après un défilement de tableau : il ne fait pas revenir le tableau.
    var refreshingTableSelection = false
    /// Le geste de défilement en cours : le tableau qu'il fait défiler, -1 s'il fait défiler la page.
    var tableScrollLock: Int?
    private var applying = false
    /// La ligne vide ajoutée sous une image en fin de page par un clic (`placeCaretBelowTrailingImage`) : dans la zone
    /// de texte, pas dans le document tant que rien n'est tapé.
    var provisionalLine: NSRange?
    /// La mise en page entière de la page, demandée (`layOutWholePageIfImages`) et pas encore faite.
    var wholeLayoutTimer: Timer?
    private var resettingText = false
    /// État ouvert (`true`) ou fermé (`false`) de chaque bloc repliable de `analysis.toggles`, gardé en mémoire.
    var toggleStates: [Bool] = []
    /// Les encadrés repliables d'Obsidian (`[!note]-`) et leur état (replié : `true`), jamais écrit dans le fichier
    /// (`CalloutEditing.swift`).
    var calloutFolds: [CalloutFold] = []
    var calloutStates: [Bool] = []
    /// Montre le menu des types d'un encadré (remplacé dans les tests : un vrai menu attend la souris).
    var presentCalloutMenu: (NSMenu, NSMenuItem?, NSPoint, NSView) -> Void = { menu, item, point, view in
        menu.popUp(positioning: item, at: point, in: view)
    }
    /// Après un raccourci (`**gras**`), la prochaine frappe se fait après les symboles : (position affichée, réelle).
    var sticky: (normalized: Int, actual: Int)?
    /// Mises en forme demandées sans sélection (⌘B puis frappe), et l'endroit où elles l'ont été.
    var pendingStyles: [InlineStyle] = [] { didSet { pendingAt = textView.selectedRange().location } }
    private var pendingAt = -1
    /// « Type '/' for commands ».
    let placeholderLabel = NSTextField(labelWithString: "")
    /// Les « + » au survol d'un tableau (une ligne dessous, une colonne à droite), et le tableau survolé.
    let tableAddRow = TableAddButton(label: NSLocalizedString("Add a row", bundle: .module, comment: ""))
    let tableAddColumn = TableAddButton(label: NSLocalizedString("Add a column", bundle: .module, comment: ""))
    var hoveredTable: Int?
    /// L'étiquette du langage et « Copy » en haut à droite d'un bloc de code clôturé (Q152 7/11), la ligne d'ouverture
    /// du bloc où elles sont, et celle du bloc survolé (`CodeBlockControls.swift`).
    let codeLanguageButton = CodeBlockButton()
    let codeCopyButton = CodeBlockButton()
    /// « View Diagram » sur un bloc ```mermaid (Q216), seulement si l'app sait montrer un diagramme.
    let codeDiagramButton = CodeBlockButton()
    var codeControlsFence: Int?
    var hoveredCodeFence: Int?
    /// Montre le menu des langages (remplacé dans les tests : un vrai menu attend la souris).
    var presentCodeLanguageMenu: (NSMenu, NSMenuItem?, NSPoint, NSView) -> Void = { menu, item, point, view in
        menu.popUp(positioning: item, at: point, in: view)
    }
    /// Le presse-papiers de « Copy » (un presse-papiers à part dans les tests).
    var codeCopyPasteboard: NSPasteboard = .general
    /// La poignée ⋮⋮ et le « + » dans la marge, le bloc survolé, le trait bleu et le glisser en cours.
    let blockHandle = BlockHandleView()
    let blockAddButton = BlockAddButton()
    let dropIndicator = DropIndicatorView()
    /// L'image fantôme du bloc glissé, et le voile sur le bloc d'origine.
    let dragGhost = DragGhostView()
    /// Les vues des images en bloc visibles (`updateImageViews`).
    var imageViews: [ImageBlockView] = []
    /// Les poignées de taille d'une image survolée (gauche, droite), créées au premier survol (`ImageResizing.swift`).
    var imageHandles: [ImageResizeHandle] = []
    /// La ligne de l'image survolée (ses poignées sont montrées).
    var hoveredImageLine: Int?
    /// Le redimensionnement en cours : la largeur montrée, avant d'être écrite dans le fichier au relâchement.
    var imageResize: ImageResizeState?
    let dragDim = DragDimView()
    var hoveredBlock: HandleBlock?
    var blockDrag: BlockDragState?
    /// L'endroit où le bloc glissé tombera si le bouton est relâché maintenant.
    var currentDropGap: DropGap?
    /// Ouvre le menu de la poignée sous le pointeur. Par défaut `NSMenu.popUp` (les tests le remplacent).
    var showBlockMenu: ((NSMenu, NSPoint) -> Void)?
    /// Ce que le « + » vient d'écrire (pour l'enlever si Échap ferme aussitôt le menu « / »), et la sélection d'avant.
    var addedBlock: (range: NSRange, text: String, selection: NSRange)?
    var slash: SlashMenuController?
    public var activeEquationPopover: NSPopover?
    /// Le crayon au-dessus d'un lien (`[[…]]` ou `[texte](adresse)`) où se trouve le curseur : il ouvre sa bulle.
    let linkEditButton = NSButton(image: NSImage(systemSymbolName: "pencil", accessibilityDescription: nil) ?? NSImage(),
                                  target: nil, action: nil)
    /// Les deux champs de la bulle d'un lien `[[…]]` ouverte (`nil` : fermée).
    var wikiLinkFields: (target: NSTextField, text: NSTextField)?
    /// Le champ de la bulle d'adresse (⌘K, lien markdown) ouverte (`nil` : fermée).
    var linkURLField: NSTextField?
    /// La bulle d'un lien ouverte, gardée ici : ses champs ne tiennent leur cible que faiblement.
    var linkPopover: NSPopover?
    /// Échap tapé dans la page sans rien à y annuler (`EscapeHook.swift`) : `true` si l'app s'en est servie.
    public var onUnusedEscape: (() -> Bool)?
    /// La barre de mise en forme sur la sélection (Q152, 4/11), si la fenêtre en a une : prévenue des changements de
    /// sélection et de texte, et d'Échap.
    weak var formattingBar: FormattingBarController?
    /// Montre une bulle à champ (lien, équation) sous ce cadre (dans la zone de texte) ; par défaut, dans sa fenêtre à
    /// elle (les tests la remplacent : rien à l'écran).
    var presentBubble: ((NSPopover, NSRect) -> Void)?
    /// Le bip d'une saisie refusée (les tests le remplacent).
    var beep: () -> Void = { NSSound.beep() }
    /// L'échelle de l'écran imposée (tests : 1 ou 2, quel que soit l'écran du Mac), et celle des images décodées.
    var imageScaleOverride: CGFloat?
    var imageScale: CGFloat = 0
    /// Montre la fenêtre d'une image à 100 % (Q178 ; remplacé dans les tests : rien ne s'affiche).
    var presentImageViewer: (ImageViewerWindow) -> Void = { $0.makeKeyAndOrderFront(nil) }
    /// Une frappe composée (touche morte) commencée dans le texte d'un `[[nom]]` sans libellé : le lien d'avant et la
    /// place qu'elle remplace (voir `MarkdownTextView.setMarkedText`).
    var wikiComposition: (link: WikiLinkParts, range: NSRange)?
    public var activeEquationTarget: EquationEditorTarget?

    /// Le fichier `.md` affiché : les chemins d'images se lisent depuis son dossier, et les images collées ou
    /// glissées se rangent dans le dossier de la page (`Page/`). `nil` : document jamais enregistré.
    public var documentURL: URL? {
        didSet {
            guard documentURL?.standardizedFileURL != oldValue?.standardizedFileURL else { return }
            if let url = documentURL, let kind = DocumentKind(url: url) {
                documentKind = kind
            }
            wikiFound = [:]
            restyleImageLines()
            forgetWikiLinks()
            forgetPageLinks()
        }
    }
    /// Document jamais enregistré, au moment d'y coller ou d'y déposer une image : propose de l'enregistrer d'abord
    /// (feuille d'enregistrement). `done(true)` une fois enregistré, `documentURL` posé ; `done(false)` si annulé.
    public var saveBeforeAddingImages: ((@escaping (Bool) -> Void) -> Void)?
    /// Le sélecteur de fichier de `/image` : rend les fichiers choisis parmi les types permis, ou rien si annulé.
    /// Par défaut, une feuille `NSOpenPanel` (les tests le remplacent).
    public var chooseImageFiles: (([UTType], @escaping ([URL]) -> Void) -> Void)?
    /// Les dossiers du Space, où chercher les `![[nom]]` d'Obsidian.
    public var spaceRoots: [URL] = [] {
        didSet {
            guard spaceRoots != oldValue else { return }
            wikiFound = [:]
            restyleImageLines()
            forgetWikiLinks()
            forgetPageLinks()
        }
    }
    /// Ouvre une page du Space (⌘-clic sur un lien `[[nom]]`, ou `[texte](page.md)`, dont la page est trouvée).
    public var onOpenPage: ((URL) -> Void)?
    /// Montre un diagramme Mermaid (le texte d'un bloc ```mermaid, sans les clôtures) : la fenêtre « Diagram » (Q216).
    public var onViewDiagram: ((String) -> Void)?
    /// Ouvre une page du Space à un titre (⌘-clic sur `[texte](page.md#titre)`) ; `nil` : `onOpenPage`, en haut.
    public var onOpenPageAt: ((URL, String) -> Void)?
    /// La liste de choix des pages ouverte par `[[` (`PagePickerController`), et la frappe d'un `[` qui peut l'ouvrir.
    var pagePicker: PagePickerController?
    var pagePickerArmed = false
    /// Liens `[texte](autre.md)` vers une page du Space déjà regardés sur le disque (pour le gris).
    let pageLinkStatus = PageLinkStatus()
    /// Ouvre une adresse hors de SuperDown (⌘-clic sur un lien permis, `LinkPolicy`) ; les tests la remplacent.
    public var openExternalURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Montre l'alerte d'un lien à la place de la feuille `NSAlert` (tests) ; `nil` : la feuille.
    public var presentLinkAlert: ((LinkAlert, @escaping (Bool) -> Void) -> Void)?
    /// Les images du web se téléchargent-elles dans cette page (réglage Remote Images, décision Q100) ? Dans un Space
    /// d'office, pas dans une page ouverte seule.
    var remoteImagesAllowed: Bool { theme.remoteImages.allows(inSpace: !spaceRoots.isEmpty) }
    /// Liens `[[nom]]` déjà cherchés dans le Space (pour le gris) : la page trouvée, ou `nil` si elle est introuvable.
    /// Seulement les noms de la page ouverte ; oublié quand la page ou le Space change.
    var wikiLinkFound: [String: URL?] = [:]
    /// Noms à chercher à la prochaine lecture du Space, et noms en cours de recherche.
    private var wikiLinkPending = Set<String>()
    private var wikiLinkInFlight = Set<String>()
    /// Les lectures du Space pour le gris des liens : une à la fois, les noms nouveaux regroupés (0,3 s : pas une
    /// lecture par nom tapé), arrêtée quand la page ou le Space change, bornée comme le parcours des types.
    private lazy var wikiLinkQueue = ScanQueue<WikiLinkSearch>(delay: .milliseconds(300), make: { [weak self] in self?.nextWikiLinkSearch() },
                                                               apply: { [weak self] in self?.applyWikiLinkSearch($0) })
    /// `![[nom]]` déjà cherchés dans le Space : le fichier trouvé, ou `nil` s'il est introuvable.
    var wikiFound: [String: URL?] = [:]
    private var wikiSearching = Set<String>()
    /// Images en cours de préparation (clé du cache).
    private var requested = Set<String>()
    /// Largeur de la colonne de texte avec laquelle les images ont été mises en page.
    private var imageColumnWidth: CGFloat = 0
    /// La ligne image où se trouve le curseur (l'image est sélectionnée, sans curseur clignotant).
    private(set) var selectedImageLine: Int?
    private var insertionColor = NSColor.textColor

    public init(text: String, kind: DocumentKind = .markdown) {
        self.documentKind = kind
        let layoutManager = NSTextLayoutManager()
        let contentStorage = NSTextContentStorage()
        contentStorage.addTextLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.textContainer = container
        textView = MarkdownTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), textContainer: container)
        scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        analysis = Analyzer.analyze("")
        super.init()

        textView.controller = self
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.smartInsertDeleteEnabled = false
        textView.drawsBackground = true
        textView.backgroundColor = EditorTheme.pageBackground
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.delegate = self
        layoutManager.delegate = self

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = EditorTheme.pageBackground

        placeholderLabel.textColor = .placeholderTextColor
        placeholderLabel.isHidden = true
        placeholderLabel.isSelectable = false
        textView.addSubview(placeholderLabel)
        for (button, action) in [(tableAddRow, #selector(addTableRow(_:))), (tableAddColumn, #selector(addTableColumn(_:)))] {
            button.target = self
            button.action = action
            textView.addSubview(button)
        }
        setUpCodeBlockControls()
        blockHandle.controller = self
        blockAddButton.controller = self
        blockHandle.toolTip = localized("Drag to move, click to open the menu")
        blockHandle.setAccessibilityLabel(localized("Block actions"))
        blockAddButton.toolTip = localized("Click to add below, Option-click to add above")
        blockAddButton.setAccessibilityLabel(localized("Add a block"))
        for view in [dragDim, dropIndicator, blockAddButton, blockHandle, dragGhost] as [NSView] { textView.addSubview(view) }
        linkEditButton.isBordered = false
        linkEditButton.imagePosition = .imageOnly
        linkEditButton.contentTintColor = .secondaryLabelColor
        linkEditButton.toolTip = localized("Edit link")
        linkEditButton.setAccessibilityLabel(localized("Edit link"))
        linkEditButton.setAccessibilityIdentifier("LinkEditButton")
        linkEditButton.target = self
        linkEditButton.action = #selector(editLinkFromButton(_:))
        linkEditButton.isHidden = true
        textView.addSubview(linkEditButton)

        applyTextOptions()
        insertionColor = textView.insertionPointColor
        // Les images glissées (fichiers, octets) s'ajoutent aux types acceptés par la zone de texte.
        textView.updateDragTypeRegistration()
        storage.delegate = self
        resettingText = true
        storage.setAttributedString(NSAttributedString(string: text))
        resettingText = false
        textView.setSelectedRange(NSRange(location: 0, length: 0))
    }

    public var text: String {
        guard let p = provisionalLine, p.upperBound == storage.length else { return textView.string }
        return (textView.string as NSString).substring(to: p.location)
    }

    /// Remplace tout le texte (relecture du fichier depuis le disque). Seul le passage qui diffère est remplacé, comme
    /// une modification ordinaire : le reste garde sa mise en forme et ses images (un texte neuf, sans attributs, ne
    /// remettait en forme que les lignes dont l'empreinte avait changé : les autres restaient nues, issue Gitea #2).
    public func replaceAll(with text: String) {
        guard text != self.text else { return }
        let selection = textView.selectedRange()
        provisionalLine = nil
        let old = storage.string as NSString
        let new = text as NSString
        let shortest = min(old.length, new.length)
        var head = 0
        while head < shortest, old.character(at: head) == new.character(at: head) { head += 1 }
        var tail = 0
        while tail < shortest - head, old.character(at: old.length - 1 - tail) == new.character(at: new.length - 1 - tail) { tail += 1 }
        // Pas au milieu d'une paire de substitution (emoji).
        if head > 0, UTF16.isLeadSurrogate(old.character(at: head - 1)) { head -= 1 }
        if tail > 0, UTF16.isTrailSurrogate(old.character(at: old.length - tail)) { tail -= 1 }
        storage.beginEditing()
        storage.replaceCharacters(in: NSRange(location: head, length: old.length - head - tail),
                                  with: new.substring(with: NSRange(location: head, length: new.length - head - tail)))
        storage.endEditing()
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: min(selection.location, new.length), length: 0))
    }

    // MARK: Analyse et mise en forme

    public func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                            range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        let oldLines = _cachedTextLines
        _cachedTextLines = nil
        if !documentKind.isMarkdown {
            if case .code(let lang) = documentKind {
                highlightCodeEditing(textStorage: textStorage, editedRange: editedRange, delta: delta, language: lang, oldLines: oldLines)
            } else {
                let paragraphRange = (textStorage.string as NSString).paragraphRange(for: editedRange)
                applyPlainOrCodeStyle(storage: textStorage, in: paragraphRange)
            }
            return
        }
        // Une modification avant la ligne ajoutée sous l'image (⌘Z d'une modification d'avant) la décale.
        if var p = provisionalLine, editedRange.location < p.location {
            p.location += delta
            provisionalLine = p
            // ⌘Z et ⇧⌘Z remettent le curseur sur la ligne ajoutée : elle n'est pas du texte, elle part.
            if textView.undoManager?.isUndoing == true || textView.undoManager?.isRedoing == true {
                onMain { [weak self] in self?.dropProvisionalLine() }
            }
        }
        reanalyze(edited: editedRange, delta: delta)
        refreshPageHeader()
        if isRaw {
            unstyledLines = IndexSet()
            Styler.plain(storage: textStorage, theme: theme)
            return
        }
        let old = signatures
        let new = Self.signatures(of: analysis, previous: old)
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix, old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
            suffix += 1
        }
        signatures = new
        // Les lignes écrites par la modification aussi : une ligne insérée prend les attributs de ses voisines, même
        // quand son empreinte est celle de l'ancienne ligne à ce rang (une ligne vide cachée déposée avec un bloc).
        let lines = analysis.lines
        let lo = min(prefix, lines.line(containing: editedRange.location))
        let hi = max(new.count - suffix, min(new.count, lines.line(containing: max(editedRange.location, editedRange.upperBound - 1)) + 1))
        styleChangedLines(lo..<hi, oldLineCount: old.count, prefix: prefix, suffix: suffix)
        layOutWholePageIfImages()
    }

    /// `edited`, `delta` : la modification qui vient d'avoir lieu (seul le morceau touché est réanalysé), ou rien
    /// pour tout réanalyser.
    private func reanalyze(edited: NSRange? = nil, delta: Int = 0) {
        let snapshot = (storage.string as NSString).copy() as! NSString
        let oldToggles = analysis.toggles
        let oldStates = toggleStates
        let isReset = resettingText
        var resolved: [Bool] = []
        let resolve: ([ToggleBlock]) -> [Bool] = { newToggles in
            if isReset {
                resolved = newToggles.map(\.hasOpenAttribute)
                return resolved
            }
            if newToggles.count == oldToggles.count, newToggles.count == oldStates.count {
                resolved = oldStates
                return resolved
            }
            var prefix = 0
            while prefix < oldToggles.count, prefix < newToggles.count, prefix < oldStates.count,
                  oldToggles[prefix].startLine == newToggles[prefix].startLine,
                  oldToggles[prefix].title == newToggles[prefix].title {
                prefix += 1
            }
            var suffix = 0
            while suffix < oldToggles.count - prefix, suffix < newToggles.count - prefix,
                  oldToggles[oldToggles.count - 1 - suffix].title == newToggles[newToggles.count - 1 - suffix].title {
                suffix += 1
            }
            resolved = (0..<newToggles.count).map { i in
                if i < prefix { return oldStates[i] }
                if i >= newToggles.count - suffix {
                    let oldIdx = oldToggles.count - (newToggles.count - i)
                    if oldStates.indices.contains(oldIdx) { return oldStates[oldIdx] }
                }
                return true
            }
            return resolved
        }
        if let edited, !isReset {
            analysis = Analyzer.update(analysis, text: snapshot, edited: edited, delta: delta, resolveToggles: resolve)
        } else {
            analysis = Analyzer.analyze(snapshot, resolveToggles: resolve)
        }
        toggleStates = resolved
        analysis = foldCallouts(analysis, reset: isReset) { Analyzer.analyze(snapshot, resolveToggles: resolve) }
    }

    func applyPlainOrCodeStyle(storage: NSTextStorage, in range: NSRange? = nil) {
        let targetRange = range ?? NSRange(location: 0, length: storage.length)
        guard targetRange.location != NSNotFound, targetRange.length > 0,
              targetRange.location + targetRange.length <= storage.length else { return }
        let font = documentKind.isCode ? theme.mono : theme.body
        let ps = NSMutableParagraphStyle()
        ps.lineHeightMultiple = 1.2
        storage.setAttributes([.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: ps],
                              range: targetRange)
    }

    func restyleAll() {
        _cachedTextLines = nil
        storage.beginEditing()
        if !documentKind.isMarkdown {
            unstyledLines = IndexSet()
            if case .code(let lang) = documentKind {
                let lines = codeTextLines
                lineEndStates = Array(repeating: .normal, count: lines.count)
                var state: LineState = .normal
                rescannedLineCount = 0
                for l in 0..<lines.count {
                    state = highlightCodeLine(l, lines: lines, language: lang, state: state, storage: storage)
                    lineEndStates[l] = state
                    rescannedLineCount += 1
                }
            } else {
                applyPlainOrCodeStyle(storage: storage)
            }
            signatures = []
        } else if isRaw {
            reanalyze()
            unstyledLines = IndexSet()
            Styler.plain(storage: storage, theme: theme)
            signatures = []
        } else {
            reanalyze()
            if !restyleAllLazily() {
                Styler.style(lines: 0..<analysis.lines.count, in: analysis, storage: storage, theme: theme,
                             images: { [unowned self] in imageDisplay(line: $0) },
                             wikiLinkMissing: { [unowned self] in wikiLinkMissing($0) },
                             pageLinkMissing: { [unowned self] in pageLinkMissing($0) })
                layoutTables(restyled: 0..<analysis.lines.count)
            }
            signatures = Self.signatures(of: analysis)
        }
        storage.endEditing()
    }

    @discardableResult
    func highlightCodeLine(_ l: Int, lines: TextLines, language: DocumentKind.CodeLanguage, state: LineState, storage: NSTextStorage) -> LineState {
        let lineStart = lines.starts[l]
        let lineContentEnd = lines.contentEnds[l]
        let lineNextStart = lines.nextStarts[l]
        let lineRange = NSRange(location: lineStart, length: lineNextStart - lineStart)
        guard lineRange.length > 0 else { return state }

        let ps = NSMutableParagraphStyle()
        ps.lineHeightMultiple = 1.2
        storage.setAttributes([.font: theme.mono, .foregroundColor: NSColor.labelColor, .paragraphStyle: ps], range: lineRange)

        guard lineContentEnd > lineStart else { return state }
        let contentRange = NSRange(location: lineStart, length: lineContentEnd - lineStart)
        let lineSub = (storage.string as NSString).substring(with: contentRange) as NSString
        let (tokens, endState) = SyntaxHighlighter.highlight(line: lineSub, language: language, state: state)
        for token in tokens {
            let tokenRange = NSRange(location: lineStart + token.range.location, length: token.range.length)
            storage.addAttribute(.foregroundColor, value: SyntaxColors.color(for: token.category), range: tokenRange)
        }
        return endState
    }

    private func highlightCodeEditing(textStorage: NSTextStorage, editedRange: NSRange, delta: Int, language: DocumentKind.CodeLanguage, oldLines: TextLines?) {
        let newLines = TextLines(textStorage.string as NSString)
        _cachedTextLines = newLines

        guard let oldLines, oldLines.length > 0, lineEndStates.count == oldLines.count else {
            lineEndStates = Array(repeating: .normal, count: newLines.count)
            var state: LineState = .normal
            rescannedLineCount = 0
            for l in 0..<newLines.count {
                state = highlightCodeLine(l, lines: newLines, language: language, state: state, storage: textStorage)
                lineEndStates[l] = state
                rescannedLineCount += 1
            }
            return
        }

        let oldStartLine = oldLines.line(containing: min(editedRange.location, oldLines.length))
        let oldRemovedLength = max(0, editedRange.length - delta)
        // Dernière ligne touchée, dans l'ancien texte et dans le nouveau : celle qui contient la fin du passage
        // remplacé, car le texte qui suit s'y recolle. Seule exception : quand le passage finit au début d'une ligne
        // dans les deux textes, cette ligne-là est intacte (une frappe que TextKit signale jusqu'à la fin de ligne).
        // Avant, la ligne venait du seul ancien texte et la dernière ligne d'un `replaceAll` pouvait rester nue.
        let oldUpper = min(oldLines.length, editedRange.location + oldRemovedLength)
        let newUpper = min(newLines.length, NSMaxRange(editedRange))
        var oldEndLine = oldLines.line(containing: oldUpper)
        var newEndLine = newLines.line(containing: newUpper)
        if oldUpper > editedRange.location, newUpper > editedRange.location,
           oldLines.starts[oldEndLine] == oldUpper, newLines.starts[newEndLine] == newUpper {
            oldEndLine = oldLines.line(containing: oldUpper - 1)
            newEndLine = newLines.line(containing: newUpper - 1)
        }
        let newStartLine = oldStartLine

        let oldBoundaryState = oldEndLine < lineEndStates.count ? lineEndStates[oldEndLine] : nil

        var state: LineState = newStartLine == 0 ? .normal : lineEndStates[newStartLine - 1]
        var newStates: [LineState] = []
        rescannedLineCount = 0

        for l in newStartLine...newEndLine {
            state = highlightCodeLine(l, lines: newLines, language: language, state: state, storage: textStorage)
            newStates.append(state)
            rescannedLineCount += 1
        }

        if oldStartLine <= oldEndLine && oldEndLine < lineEndStates.count {
            lineEndStates.replaceSubrange(oldStartLine...oldEndLine, with: newStates)
        }

        if lineEndStates.count != newLines.count {
            lineEndStates = Array(repeating: .normal, count: newLines.count)
            var s: LineState = .normal
            rescannedLineCount = 0
            for l in 0..<newLines.count {
                s = highlightCodeLine(l, lines: newLines, language: language, state: s, storage: textStorage)
                lineEndStates[l] = s
                rescannedLineCount += 1
            }
            return
        }

        var currLine = newEndLine + 1
        var incomingState = state
        var prevOldState = oldBoundaryState

        while currLine < newLines.count {
            guard currLine < lineEndStates.count else { break }
            let oldStateAtCurr = lineEndStates[currLine]
            if incomingState == prevOldState { break }
            incomingState = highlightCodeLine(currLine, lines: newLines, language: language, state: incomingState, storage: textStorage)
            rescannedLineCount += 1
            lineEndStates[currLine] = incomingState
            if incomingState == oldStateAtCurr { break }
            prevOldState = oldStateAtCurr
            currLine += 1
        }
    }

    /// Après une analyse partielle : les empreintes d'avant (`previous`) reprises hors du morceau réanalysé, la ligne
    /// d'avant et celle d'après recalculées (l'empreinte dépend de la ligne précédente ; une ligne cachée en fin de
    /// texte cache la fin de la ligne d'avant), et toute la fin du texte quand elle est cachée.
    static func signatures(of a: Analysis, previous: [Int]) -> [Int] {
        let n = a.lines.count
        guard let r = a.region, r.oldEnd <= previous.count, previous.count - r.oldEnd == n - r.newEnd else {
            return signatures(of: a)
        }
        var lo = max(0, r.start - 1)
        var hi = min(n, r.newEnd + 1)
        // La fin cachée du texte (de la fin de la dernière ligne visible au bout) : reprise si elle est après le
        // morceau, avant et après la frappe (seulement décalée) ; sinon, recalculée jusqu'au bout.
        let newLine = a.hidden.lastVisibleEnd.map { a.lines.line(containing: $0) }
        let oldLine = r.oldLastVisibleLine
        let tailAfter = newLine == nil && oldLine == nil
            || (newLine.map { $0 >= r.newEnd } ?? false) && (oldLine.map { $0 >= r.oldEnd } ?? false)
        if !tailAfter {
            lo = min(lo, newLine ?? lo, oldLine.map { $0 < r.start ? $0 : r.start } ?? lo)
            hi = n
        }
        var out = Array(previous[0..<lo])
        out.reserveCapacity(n)
        out += signatures(of: a, lines: lo..<hi)
        out += previous[(hi - (n - previous.count))...]
        return out
    }

    /// Une empreinte par ligne : son texte, son allure, ses mises en forme et passages cachés (en positions
    /// relatives), et la sorte de la ligne d'avant (qui décide de l'espace au-dessus).
    static func signatures(of a: Analysis) -> [Int] { signatures(of: a, lines: 0..<a.lines.count) }

    static func signatures(of a: Analysis, lines range: Range<Int>) -> [Int] {
        let lines = a.lines
        guard !range.isEmpty else { return [] }
        var hashers = range.map { l -> Hasher in
            var h = Hasher()
            h.combine(lines.content(l))
            h.combine(lines.nextStarts[l] - lines.contentEnds[l])
            // La case d'une tâche en position relative : absolue, elle changeait l'empreinte de chaque tâche après
            // le curseur à chaque touche, et tout ce qui la sépare de la frappe était remis en forme (mesuré).
            var style = a.styles[l]
            style.taskBox = style.taskBox.map { NSRange(location: $0.location - lines.starts[l], length: $0.length) }
            h.combine(style)
            if style.kind == .equation { h.combine(a.equation(onLine: l)?.latex) }
            if l > 0 {
                h.combine(a.styles[l - 1].kind)
                h.combine(a.styles[l - 1].quote)
            }
            return h
        }
        // Les passages qui touchent les lignes `range` : de la ligne qui contient leur début à celle de leur fin.
        let first = lines.starts[range.lowerBound]
        let last = range.upperBound < lines.count ? lines.starts[range.upperBound] : lines.length + 1
        func touch(_ r: NSRange, _ value: some Hashable) {
            guard r.location < last, max(r.location, r.upperBound - 1) >= first else { return }
            var l = max(lines.line(containing: r.location), range.lowerBound)
            while l < range.upperBound, lines.starts[l] <= max(r.location, r.upperBound - 1) {
                hashers[l - range.lowerBound].combine(r.location - lines.starts[l])
                hashers[l - range.lowerBound].combine(r.length)
                hashers[l - range.lowerBound].combine(value)
                l += 1
            }
        }
        for s in a.spans { touch(s.range, s.style) }
        for h in a.hidden.segments { touch(h.range, h.attach) }
        return hashers.map { $0.finalize() }
    }

    // MARK: Modifications

    /// Applique une modification du canal unique (annulable avec ⌘Z) et place le curseur.
    public func apply(_ edit: Edit, scrollToCaret: Bool = true) {
        applying = true
        defer { applying = false }
        if !edit.changes.isEmpty {
            let ranges = edit.changes.map { NSValue(range: $0.range) }
            guard textView.shouldChangeText(inRanges: ranges, replacementStrings: edit.changes.map(\.replacement)) else { return }
            storage.beginEditing()
            for change in edit.changes.reversed() { storage.replaceCharacters(in: change.range, with: change.replacement) }
            storage.endEditing()
            textView.didChangeText()
        }
        openToggles(containing: NSRange(location: edit.caret, length: edit.selectionLength))
        textView.setSelectedRange(NSRange(location: edit.caret, length: edit.selectionLength))
        if scrollToCaret {
            // Issue #24 : la partie visible est remise en page avant de défiler. Défiler juste après la modification,
            // avant cette mise en page, laissait dans une page plus haute que la fenêtre la mise en page suivante de
            // TextKit avec une partie visible vide (`viewportRange`) : les vues des images, placées d'après elle,
            // partaient et le curseur restait caché, jusqu'à la mise en page ou au clignotement suivant (1 à 2 s).
            // C'est la mise en page que la vue aurait faite juste après (elle n'a plus rien à refaire ensuite).
            if textView.needsLayout { textView.textLayoutManager?.textViewportLayoutController.layoutViewport() }
            textView.scrollRangeToVisible(textView.selectedRange())
        }
    }

    /// Ouvre tout bloc repliable fermé dont le corps contient la sélection `r` (après Entrée sur un titre ou ⌘F).
    func openToggles(containing r: NSRange) {
        var changed = false
        guard !analysis.toggles.isEmpty else {
            if openCallouts(containing: r) { restyleAll() }
            return
        }
        let lines = analysis.lines
        for (i, t) in analysis.toggles.enumerated() where toggleStates.indices.contains(i) && !toggleStates[i] {
            guard t.summaryLine + 1 <= t.endLine else { continue }
            let bodyStart = lines.starts[t.summaryLine + 1]
            let bodyEnd = lines.contentEnds[t.endLine]
            let bodyRange = NSRange(location: bodyStart, length: max(0, bodyEnd - bodyStart))
            if (r.length == 0 && r.location >= bodyStart && r.location <= bodyEnd)
                || (r.length > 0 && NSIntersectionRange(r, bodyRange).length > 0) {
                toggleStates[i] = true
                changed = true
            }
        }
        if openCallouts(containing: r) { changed = true }
        if changed { restyleAll() }
    }

    public func textView(_ textView: NSTextView, shouldChangeTextInRanges affectedRanges: [NSValue],
                         replacementStrings: [String]?) -> Bool {
        let undo = textView.undoManager
        // La ligne ajoutée sous une image devient du texte avec cette modification (la frappe ou le collage qui vient),
        // sauf pour ⌘Z et ⇧⌘Z : ils la retirent d'abord.
        if provisionalLine != nil {
            if undo?.isUndoing == true || undo?.isRedoing == true { dropProvisionalLine() } else { provisionalLine = nil }
        }
        // ⌘Z et ⇧⌘Z remettent le texte tel qu'il était : les règles d'édition (barres protégées…) ne s'y appliquent pas.
        guard !applying, !isRaw, undo?.isUndoing != true, undo?.isRedoing != true, affectedRanges.count == 1,
              let r = affectedRanges.first?.rangeValue, analysis.lines.length == storage.length else { return true }
        let text = replacementStrings?.first ?? ""
        // Dans le texte d'un lien `[[nom]]` : la cible ne change pas, le texte devient un libellé (pas pendant une
        // frappe composée, accent en attente : le texte marqué n'est pas encore écrit).
        if !textView.hasMarkedText(), wikiComposition == nil, let edit = EditRules.typingInWikiLink(r, with: text, in: analysis) {
            apply(edit)
            return false
        }
        // Une insertion sans sélection passe telle quelle, sauf dans un tableau si elle a une fin de ligne ou une barre.
        guard r.length > 0 || (analysis.styles[analysis.lines.line(containing: r.location)].kind == .table
                               && text.contains(where: { $0.isNewline || $0 == "|" })) else { return true }
        let edit = EditRules.replace(r, with: text, in: analysis)
        if edit.changes.count == 1, edit.changes[0].range == r, edit.changes[0].replacement == text { return true }
        apply(edit)
        return false
    }

    public func textDidChange(_ notification: Notification) {
        // Une frappe : la ligne ajoutée sous l'image fait désormais partie du texte.
        provisionalLine = nil
        hideTableButtons()
        hideBlockHandles()
        hoveredCodeFence = nil
        hideImageHover()
        formattingBar?.textChanged()
        onChange?()
        updateSlashMenu()
        updatePagePicker()
        // Après la mise en page de la modification : la nouvelle ligne doit exister pour y placer le texte fantôme.
        DispatchQueue.main.async { [weak self] in self?.updatePlaceholder() }
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        let r = textView.selectedRange()
        // Le curseur quitte la ligne ajoutée sous l'image sans rien taper : elle disparaît.
        if let p = provisionalLine, r != NSRange(location: p.upperBound, length: 0) {
            dropProvisionalLine()
            textView.setSelectedRange(NSRange(location: min(r.location, storage.length), length: min(r.length, max(0, storage.length - r.location))))
        }
        updateSelectedImage()
        if let s = sticky, r != NSRange(location: s.normalized, length: 0) { sticky = nil }
        if !pendingStyles.isEmpty, r.location != pendingAt || r.length > 0 { pendingStyles = [] }
        updateSlashMenu()
        updatePagePicker()
        updatePlaceholder()
        revealTableCaret()
        updateLinkEditButton()
        updateCodeBlockControls()
        formattingBar?.selectionChanged()
    }

    public func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // Échap pendant un glisser ⋮⋮ : le glisser s'annule, rien ne change ; le relâchement qui suit ne dépose rien.
        if selector == #selector(NSResponder.cancelOperation(_:)), blockDrag != nil {
            cancelBlockDrag()
            hideBlockHandles()
            return true
        }
        if provisionalLine != nil, selector == #selector(NSResponder.deleteBackward(_:)) {
            dropProvisionalLine(selectImage: true)
            return true
        }
        return slashMenuHandles(selector) || pagePickerHandles(selector) || formattingBar?.handles(selector) == true
            || unusedEscape(selector)
    }

    public func undoManager(for view: NSTextView) -> UndoManager? { undoManagerProvider?() }

    /// Pas de correcteur orthographique dans le code, les blocs bruts (tableaux, HTML, YAML) ni les lignes/portions cachées.
    public func textView(_ textView: NSTextView, shouldSetSpellingState value: Int, range: NSRange) -> Int {
        guard !isRaw, analysis.lines.length == storage.length, range.length > 0 else { return value }
        if let hdr = analysis.pageHeaderRange, NSIntersectionRange(hdr, range).length > 0 { return 0 }
        let lines = analysis.lines
        for l in lines.line(containing: range.location)...lines.line(containing: max(range.location, range.upperBound - 1)) {
            let s = analysis.styles[l]
            if s.kind == .code || s.kind == .raw || s.kind == .image || s.kind == .equation || s.kind == .hidden || s.isHidden { return 0 }
        }
        if analysis.hidden.segments.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) { return 0 }
        if analysis.spans.contains(where: {
            guard NSIntersectionRange($0.range, range).length > 0 else { return false }
            if case .math = $0.style { return true }
            return $0.style == .code
        }) { return 0 }
        return value
    }

    /// Clic sur la case d'une tâche ou le triangle d'un bloc repliable.
    func toggleTask(at point: CGPoint) -> Bool {
        let i = textView.characterIndexForInsertion(at: point)
        guard i <= storage.length else { return false }
        let l = analysis.lines.line(containing: min(i, max(0, storage.length)))
        // La ligne vide finale (le texte finit par un retour à la ligne) commence à la fin du texte : rien à y lire.
        guard l < analysis.styles.count, analysis.lines.starts[l] < storage.length,
              let decoration = storage.attribute(.superDownBlock, at: analysis.lines.starts[l], effectiveRange: nil) as? BlockDecoration
        else { return false }
        if analysis.styles[l].calloutFirst, let handled = calloutClick(at: point, line: l, decoration: decoration) { return handled }
        let x = point.x - textView.textContainerOrigin.x
        guard x >= decoration.textStart - 26, x <= decoration.textStart - 2 else { return false }
        switch analysis.styles[l].marker {
        case .task(let checked):
            guard let box = analysis.styles[l].taskBox else { return false }
            let caret = textView.selectedRange().location
            apply(Edit([Edit.Change(box, checked ? "[ ]" : "[x]")], caret: caret))
            return true
        case .toggle:
            guard let idx = analysis.toggles.firstIndex(where: { $0.summaryLine == l }),
                  toggleStates.indices.contains(idx) else { return false }
            toggleStates[idx].toggle()
            restyleAll()
            textView.setSelectedRange(analysis.hidden.snap(textView.selectedRange()))
            return true
        default:
            return false
        }
    }

    // MARK: Images

    /// Où se trouve une image (et si on la cherche encore dans le Space, pour `![[nom]]`).
    func location(for item: ImageItem) -> (location: ImageLocation?, searching: Bool) {
        guard item.syntax == .wiki else { return (ImageResolver.resolve(item.source, syntax: item.syntax, page: documentURL), false) }
        if let local = ImageResolver.resolve(item.source, syntax: .wiki, page: documentURL) { return (local, false) }
        if let found = wikiFound[item.source] { return (found.map(ImageLocation.file), false) }
        guard !spaceRoots.isEmpty else { return (nil, false) }
        searchWiki(item.source)
        return (nil, true)
    }

    /// Cherche un `![[nom]]` dans tout le Space, hors du fil principal ; sa ligne est remise en page ensuite.
    private func searchWiki(_ name: String) {
        guard !wikiSearching.contains(name) else { return }
        wikiSearching.insert(name)
        let page = documentURL
        let roots = spaceRoots
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let url = ImageResolver.findWiki(name, page: page, roots: roots)
            onMain {
                guard let self else { return }
                self.wikiSearching.remove(name)
                guard roots == self.spaceRoots else { return }
                self.wikiFound[name] = .some(url)
                self.restyleImageLines { $0.syntax == .wiki && $0.source == name }
            }
        }
    }

    // MARK: Liens entre pages

    /// Le nombre de lectures du Space lancées pour le gris des liens (pour les tests).
    var wikiLinkListings: Int { wikiLinkQueue.started }

    var wikiLinkSearching: Bool { !wikiLinkPending.isEmpty || !wikiLinkInFlight.isEmpty || wikiLinkQueue.isBusy }

    /// Un lien `[[nom]]` sans page (grisé) ? Pas encore cherché : il est cherché hors du fil principal et s'affiche
    /// comme un lien en attendant. Hors d'un Space, aucune page ne peut être trouvée.
    func wikiLinkMissing(_ name: String) -> Bool {
        guard !spaceRoots.isEmpty else { return true }
        if let found = wikiLinkFound[name] { return found == nil }
        if !wikiLinkInFlight.contains(name), wikiLinkPending.insert(name).inserted { wikiLinkQueue.request() }
        return false
    }

    /// Une lecture du Space pour les noms en attente.
    struct WikiLinkSearch: Sendable {
        let names: Set<String>
        let found: [String: URL]
        let page: URL?
        let roots: [URL]
    }

    /// La lecture qui part maintenant : tous les noms en attente d'un coup.
    private func nextWikiLinkSearch() -> ScanQueue<WikiLinkSearch>.Work? {
        let names = wikiLinkPending.subtracting(wikiLinkInFlight)
        wikiLinkPending = []
        guard !names.isEmpty, !spaceRoots.isEmpty else { return nil }
        wikiLinkInFlight.formUnion(names)
        let page = documentURL
        let roots = spaceRoots
        return { stop in
            WikiLinks.find(names, page: page, roots: roots, shouldStop: stop).map { WikiLinkSearch(names: names, found: $0, page: page, roots: roots) }
        }
    }

    /// Les liens de ces noms sont remis en forme.
    private func applyWikiLinkSearch(_ r: WikiLinkSearch) {
        wikiLinkInFlight.subtract(r.names)
        guard r.roots == spaceRoots, r.page == documentURL else { return }
        for name in r.names { wikiLinkFound[name] = .some(r.found[name]) }
        restyleWikiLinks(r.names)
    }

    /// ⌘-clic sur un lien `[[nom]]` : la page est cherchée de nouveau (elle a pu être créée ou renommée), puis
    /// ouverte par `onOpenPage`. Sans page, rien ne se passe.
    public func openWikiLink(_ name: String) {
        let page = documentURL
        let roots = spaceRoots
        guard !roots.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let url = WikiLinks.find(name, page: page, roots: roots)
            onMain {
                guard let self, roots == self.spaceRoots, page == self.documentURL else { return }
                if let known = self.wikiLinkFound[name], known != url {
                    self.wikiLinkFound[name] = .some(url)
                    self.restyleWikiLinks([name])
                }
                if let url { self.onOpenPage?(url) }
            }
        }
    }

    /// Des pages du Space ont été renommées ou déplacées (Q152, 2/11) : les liens `[[nom]]` et `[texte](page.md)` de la
    /// page ouverte sont cherchés de nouveau (un lien vers l'ancien nom devient gris, un lien vers le nouveau ne l'est
    /// plus).
    public func spacePagesMoved() {
        forgetWikiLinks()
        forgetPageLinks()
    }

    /// La page ou le Space a changé : les liens seront cherchés de nouveau.
    private func forgetWikiLinks() {
        wikiLinkQueue.cancel()
        wikiLinkFound = [:]
        wikiLinkPending = []
        wikiLinkInFlight = []
        restyleWikiLinks(nil)
    }

    /// Remet en forme les lignes des liens `names` (tous si `nil`) : attributs seulement, rien n'est écrit.
    func restyleWikiLinks(_ names: Set<String>?) {
        guard !isRaw, documentKind.isMarkdown, analysis.lines.length == storage.length else { return }
        var lines = Set<Int>()
        for span in analysis.spans {
            guard case .wikiLink(let name) = span.style, names?.contains(name) ?? true else { continue }
            lines.insert(analysis.lines.line(containing: span.range.location))
        }
        guard !lines.isEmpty else { return }
        storage.beginEditing()
        for l in lines.sorted() {
            Styler.style(lines: l..<(l + 1), in: analysis, storage: storage, theme: theme,
                         images: { [unowned self] in imageDisplay(line: $0) },
                         wikiLinkMissing: { [unowned self] in wikiLinkMissing($0) },
                         pageLinkMissing: { [unowned self] in pageLinkMissing($0) })
        }
        storage.endEditing()
    }

    /// La largeur de la colonne de texte (sans les marges du conteneur).
    var columnWidth: CGFloat {
        let container = textView.textContainer
        let w = (container?.size.width ?? 0) - 2 * (container?.lineFragmentPadding ?? 0)
        return w > 1 && w < 100_000 ? w : min(theme.maxTextWidth, 720)
    }

    /// La largeur que peut prendre l'image de la ligne `l` : la colonne, moins le retrait d'une liste, d'une citation
    /// ou d'un encadré.
    func imageAvailableWidth(line l: Int) -> CGFloat {
        let s = analysis.styles[l]
        return max(40, columnWidth - CGFloat(s.indent + s.toggle) * theme.listIndent - CGFloat(s.quote) * theme.quoteIndent
                       - CalloutStyle.horizontalInset(s))
    }

    /// Ce que dessine la ligne image `l` : l'image à la largeur de la colonne au plus (sa taille réelle si elle est
    /// plus petite, la largeur écrite en `<img width>` respectée), ou un cadre gris.
    func imageDisplay(line l: Int) -> ImageDisplay? {
        guard let item = analysis.image(onLine: l) else { return nil }
        let available = imageAvailableWidth(line: l)
        let scale = imageBackingScale
        imageScale = scale
        let found = location(for: item)
        let decoded = item.source.removingPercentEncoding ?? item.source
        let name = (decoded as NSString).lastPathComponent
        // Pendant qu'on tire une poignée, la largeur montrée (le fichier n'est écrit qu'au relâchement).
        let resizing = imageResize?.line == l ? imageResize : nil
        let requested = resizing.map { $0.width } ?? item.width.map { CGFloat($0) }
        var state = ImageDisplay.State.missing
        var size = CGSize(width: available, height: ImageDisplay.missingHeight)
        if case .remote = found.location, !remoteImagesAllowed {
            // Pas téléchargée (réglage Remote Images) : un cadre gris qui le dit, avec le nom de l'image.
            state = .blocked
        } else if let location = found.location {
            switch ImageStore.shared.info(for: location) {
            case .size(let natural):
                state = .ready
                // Plus large que la place : réduite à la largeur de la colonne (Q180, comme avant Q178).
                let w = min(requested ?? natural.width, available)
                size = CGSize(width: w.rounded(), height: (natural.height * w / natural.width).rounded())
            case .missing:
                break
            case .unknown:
                state = .loading
                size = CGSize(width: min(available, requested ?? available), height: ImageDisplay.loadingHeight)
            }
        } else if found.searching {
            state = .loading
            size = CGSize(width: min(available, requested ?? available), height: ImageDisplay.loadingHeight)
        }
        // Une image du web se prépare à la largeur de la colonne (sa taille n'est connue qu'après le téléchargement :
        // une seule préparation) ; un fichier, à sa taille affichée.
        var side = max(size.width, size.height)
        if case .remote = found.location { side = available }
        // Pendant le redimensionnement, l'image déjà prête est étirée (aucun décodage, aucun téléchargement à chaque pas).
        let maxPixel = resizing?.maxPixel ?? max(1, Int((side * scale).rounded(.up)))
        // Un fichier prêt est décodé exactement à la taille en pixels d'écran de son cadre (Q180) : il y tombe pixel
        // pour pixel, sans second rééchantillonnage. Pas une image du web (une seule préparation, à la colonne).
        var exact: CGSize?
        if state == .ready, case .file = found.location {
            exact = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        }
        if let resizing { exact = resizing.exactPixels }
        let shown = state == .blocked ? localized("Remote image not loaded") + " · " + name : name
        return ImageDisplay(location: found.location, name: shown, size: size, state: state, maxPixel: maxPixel,
                            exactPixels: exact, controller: self)
    }

    /// L'échelle de l'écran de la fenêtre (2 sur Retina), à laquelle les images sont décodées.
    var imageBackingScale: CGFloat {
        imageScaleOverride ?? textView.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    /// La fenêtre a changé d'écran (Retina ↔ 1x) ou vient d'en avoir un : les images sont décodées de nouveau pour
    /// cette échelle (Q180). Sans cela, une image décodée pour l'écran Retina était réduite de moitié par Core
    /// Animation sur l'écran 1x, sans le soin du décodage : floue.
    func backingScaleChanged() {
        let scale = imageBackingScale
        guard scale != imageScale else { return }
        imageScale = scale
        restyleImageLines()
    }

    /// Demandée par le dessin : prépare l'image réduite, puis remet sa ligne en page.
    func requestImage(_ d: ImageDisplay) {
        guard let location = d.location else { return }
        if case .remote = location, !remoteImagesAllowed { return }
        let key = ImageStore.shared.cacheKey(location, maxPixel: d.maxPixel, exact: d.exactPixels)
        guard !requested.contains(key) else { return }
        requested.insert(key)
        ImageStore.shared.load(location, maxPixel: d.maxPixel, exact: d.exactPixels) { [weak self] in
            guard let self else { return }
            requested.remove(key)
            restyleImageLines { self.location(for: $0).location == location }
        }
    }

    /// Remet en page les lignes image (attributs seulement : rien n'est écrit dans le fichier).
    func restyleImageLines(where match: (ImageItem) -> Bool = { _ in true }) {
        guard !isRaw, analysis.lines.length == storage.length else { return }
        let lines = analysis.images.compactMap { $0.line != nil && match($0) ? $0.line : nil }
        guard !lines.isEmpty else { return }
        storage.beginEditing()
        for l in lines {
            Styler.style(lines: l..<(l + 1), in: analysis, storage: storage, theme: theme,
                         images: { [unowned self] in imageDisplay(line: $0) },
                         wikiLinkMissing: { [unowned self] in wikiLinkMissing($0) },
                         pageLinkMissing: { [unowned self] in pageLinkMissing($0) })
        }
        storage.endEditing()
        layOutWholePageIfImages()
    }

    /// La colonne de texte a changé de largeur (fenêtre, Full Width) : les images suivent.
    func layoutWidthChanged() {
        let w = columnWidth
        guard abs(w - imageColumnWidth) > 0.5 else { return }
        imageColumnWidth = w
        restyleImageLines()
        updateLinkEditButton()
        updateCodeBlockControls()
    }

    /// Curseur sur une ligne image : l'image est sélectionnée (cadre de couleur), sans curseur clignotant.
    private func updateSelectedImage() {
        var line: Int?
        if !isRaw, analysis.lines.length == storage.length {
            let r = textView.selectedRange()
            let l = analysis.lines.line(containing: r.location)
            if r.length == 0, analysis.styles[l].kind == .image { line = l }
        }
        guard line != selectedImageLine else { return }
        let old = selectedImageLine
        selectedImageLine = line
        textView.insertionPointColor = line == nil ? insertionColor : .clear
        let lines = Set([old, line].compactMap { $0 }).filter { $0 < analysis.lines.count && analysis.styles[$0].kind == .image }
        for l in lines { restyleImageLines { $0.line == l } }
    }

    /// Une sélection qui finit sur la ligne d'une image sans contenir de texte visible (⌘Z qui remet l'image
    /// sélectionne son code caché) : l'image est sélectionnée, c'est-à-dire le curseur sur sa ligne. Sinon Entrée
    /// ou une frappe effaceraient son code.
    func imageSelection(_ r: NSRange) -> NSRange {
        guard r.length > 0, analysis.lines.length == storage.length else { return r }
        let lines = analysis.lines
        let l = lines.line(containing: r.upperBound)
        guard analysis.styles[l].kind == .image, r.upperBound <= lines.contentEnds[l] else { return r }
        let s = analysis.string
        for i in r.location..<r.upperBound where !analysis.hidden.isHidden(i) {
            let c = s.character(at: i)
            if c != 10, c != 13 { return r }
        }
        return NSRange(location: lines.contentEnds[l], length: 0)
    }

    /// L'image (dans une phrase ou en bloc) qui couvre le caractère `i`, pour ⌘-clic.
    public func imageLocation(atCharacter i: Int) -> ImageLocation? {
        guard let item = analysis.images.first(where: { NSLocationInRange(i, $0.range) || ($0.line != nil && $0.line == analysis.lines.line(containing: i)) })
        else { return nil }
        if item.syntax == .wiki, ImageResolver.resolve(item.source, syntax: .wiki, page: documentURL) == nil {
            return ImageResolver.findWiki(item.source, page: documentURL, roots: spaceRoots).map(ImageLocation.file)
        }
        return location(for: item).location
    }

    /// ⌘-clic sur une image : Aperçu pour un fichier, le navigateur pour une image du web.
    func open(_ location: ImageLocation) {
        switch location {
        case .file(let url):
            if let preview = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") {
                NSWorkspace.shared.open([url], withApplicationAt: preview, configuration: NSWorkspace.OpenConfiguration())
            } else {
                NSWorkspace.shared.open(url)
            }
        case .remote(let url):
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Coller et glisser des images

    static let imageDataTypes: [(NSPasteboard.PasteboardType, UTType)] = [
        (.png, .png), (NSPasteboard.PasteboardType(UTType.jpeg.identifier), .jpeg),
        (NSPasteboard.PasteboardType(UTType.gif.identifier), .gif), (NSPasteboard.PasteboardType(UTType.webP.identifier), .webP),
        (NSPasteboard.PasteboardType(UTType.heic.identifier), .heic), (.tiff, .tiff),
    ]

    /// Les images d'un presse-papiers (ou d'un glisser) : des fichiers image, sinon des octets d'image. Un texte
    /// mis en forme (Pages, Numbers, une page web) qui contient aussi une image reste un texte.
    static func imageSources(in pb: NSPasteboard) -> [ImageImport.Source] {
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !urls.isEmpty {
            return urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }.map { .file($0) }
        }
        guard pb.availableType(from: [.rtf, .rtfd]) == nil else { return [] }
        for (type, ut) in imageDataTypes {
            if let data = pb.data(forType: type) { return [.data(data, ut)] }
        }
        return []
    }

    /// Colle ou dépose les images d'un presse-papiers : chacune est copiée dans le dossier de la page et ajoutée
    /// comme un bloc. Document jamais enregistré : on propose d'abord de l'enregistrer (`saveBeforeAddingImages`),
    /// puis les images sont ajoutées ; annulé, rien ne change. Rend `false` s'il n'y a pas d'image (ou ni dossier ni
    /// moyen d'en avoir un).
    @discardableResult
    public func insertImages(from pb: NSPasteboard) -> Bool {
        guard !isRaw else { return false }
        let sources = Self.imageSources(in: pb)
        guard !sources.isEmpty else { return false }
        return addImages(sources)
    }

    /// `/image` : un sélecteur de fichier (images seulement, plusieurs à la fois), puis les images ajoutées comme un
    /// glisser au curseur.
    func insertImageFromFile() {
        let done: ([URL]) -> Void = { [weak self] urls in
            guard let self, !urls.isEmpty else { return }
            _ = self.addImages(urls.map { .file($0) })
        }
        if let chooseImageFiles {
            chooseImageFiles([.image], done)
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = localized("Insert")
        panel.message = localized("Choose images to add to the page.")
        if let window = textView.window {
            panel.beginSheetModal(for: window) { done($0 == .OK ? panel.urls : []) }
        } else {
            done(panel.runModal() == .OK ? panel.urls : [])
        }
    }

    /// Ajoute des images au curseur. Document jamais enregistré : on propose d'abord de l'enregistrer.
    func addImages(_ sources: [ImageImport.Source]) -> Bool {
        if documentURL == nil {
            guard let ask = saveBeforeAddingImages else { return false }
            ask { [weak self] saved in
                guard saved, let self else { return }
                _ = self.insertImages(sources)
            }
            return true
        }
        return insertImages(sources)
    }

    /// Les images dans le dossier de la page, puis leurs liens comme blocs.
    func insertImages(_ sources: [ImageImport.Source]) -> Bool {
        guard !isRaw, let page = documentURL else { return false }
        let links = sources.compactMap { try? ImageImport.store($0, forPage: page) }
        guard !links.isEmpty else { return false }
        var r = textView.selectedRange()
        if r.length > 0 {
            apply(EditRules.replace(r, with: "", in: analysis))
            r = textView.selectedRange()
        }
        apply(EditRules.insertImages(links, at: r.location, in: analysis))
        return true
    }

    // MARK: TextKit 2

    public func textLayoutManager(_ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation,
                                  in textElement: NSTextElement) -> NSTextLayoutFragment {
        let fragment = BlockLayoutFragment(textElement: textElement, range: textElement.elementRange)
        if let paragraph = textElement as? NSTextParagraph, paragraph.attributedString.length > 0 {
            fragment.decoration = paragraph.attributedString.attribute(.superDownBlock, at: 0, effectiveRange: nil) as? BlockDecoration
        }
        return fragment
    }

    // MARK: Numéros de ligne (fichiers de code)

    private var _cachedTextLines: TextLines?
    public var codeTextLines: TextLines {
        if let cached = _cachedTextLines {
            return cached
        }
        let lines = TextLines(storage.string as NSString)
        _cachedTextLines = lines
        return lines
    }

    /// Les numéros de lignes logiques visibles dans `rect` et leur ordonnée Y.
    /// Ne renvoie des numéros que pour les fichiers de code (vide pour markdown et plainText).
    public func visibleLineNumbers(in rect: NSRect) -> [(line: Int, y: CGFloat)] {
        guard documentKind.isCode else { return [] }
        guard let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage else { return [] }
        let docRange = cs.documentRange
        let textLines = codeTextLines
        let origin = textView.textContainerOrigin

        if docRange.isEmpty {
            return [(1, origin.y + 2)]
        }

        var results: [(line: Int, y: CGFloat)] = []
        let targetPoint = CGPoint(x: origin.x + 10, y: max(0, rect.minY))
        let startLoc = lm.textLayoutFragment(for: targetPoint)?.rangeInElement.location ?? docRange.location

        lm.enumerateTextLayoutFragments(from: startLoc, options: [.ensuresLayout, .estimatesSize]) { fragment in
            let frame = fragment.layoutFragmentFrame
            let fragY = origin.y + frame.minY
            if fragY > rect.maxY { return false }
            if fragY + frame.height < rect.minY { return true }

            let charOffset = cs.offset(from: docRange.location, to: fragment.rangeInElement.location)
            let lineIndex = textLines.line(containing: charOffset)
            let lineY: CGFloat
            if let firstLine = fragment.textLineFragments.first {
                lineY = fragY + firstLine.typographicBounds.minY
            } else {
                lineY = fragY
            }
            results.append((lineIndex + 1, lineY))
            return true
        }

        return results
    }

    // MARK: Aides aux tests

    /// Image de tout le document, dessinée hors écran (fenêtre jamais affichée).
    public func snapshotPNG(width: CGFloat = 900) -> Data? {
        finishStyling()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 800), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.appearance = textView.appearance
        window.contentView = scrollView
        scrollView.frame = NSRect(x: 0, y: 0, width: width, height: 800)
        if let lm = textView.textLayoutManager { lm.ensureLayout(for: lm.documentRange) }
        textView.sizeToFit()
        let height = max(textView.frame.height, 200)
        textView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        if let lm = textView.textLayoutManager { lm.ensureLayout(for: lm.documentRange) }
        guard let rep = textView.bitmapImageRepForCachingDisplay(in: textView.bounds) else { return nil }
        textView.effectiveAppearance.performAsCurrentDrawingAppearance {
            textView.cacheDisplay(in: textView.bounds, to: rep)
        }
        return rep.representation(using: .png, properties: [:])
    }
}
