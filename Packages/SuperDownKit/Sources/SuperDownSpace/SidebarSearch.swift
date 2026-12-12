import AppKit
import SuperDownCore

/// Le champ de recherche de la barre latérale (issue #15) : chercher un texte dans toutes les pages du Space, et dans
/// leurs noms. Pendant la recherche, la liste des résultats (chaque page, puis ses lignes trouvées : numéro et extrait ;
/// aucune ligne si seul le nom de la page correspond) prend la place de
/// l'arborescence, qui est seulement cachée : vidé ou Échap, le champ la rend telle qu'elle était (dossiers dépliés,
/// sélection). Les pages sont lues hors du fil principal, une à une, et la lecture s'arrête dès que le texte cherché
/// change (`SpaceSearch`). Rien n'est gardé après la recherche.
public final class SidebarSearch: NSObject, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    enum Row: Equatable {
        /// `byNameOnly` : seul le nom de la page correspond, aucune ligne dessous.
        case page(URL, title: String, byNameOnly: Bool)
        case hit(URL, SpaceSearch.Hit)
        /// « No results », ou la limite atteinte.
        case note(String)
    }

    /// Les lignes montrées : les résultats, puis « Searching… » tant que le parcours continue (Q198).
    var shownRows: [Row] {
        finished || query.isEmpty ? rows : rows + [.note(L("Searching…"))]
    }

    let field = ChampRecherche()
    let table = NSTableView()
    let resultsView = NSScrollView()
    private weak var sidebar: SidebarController?
    private(set) var rows: [Row] = []
    /// Le texte cherché (vide : pas de recherche, l'arborescence est affichée).
    private(set) var query = ""
    /// Plus aucune page à lire pour la recherche en cours.
    private(set) var finished = true
    /// Numéro de la recherche en cours : ce que rend une recherche remplacée est ignoré.
    private(set) var generation = 0
    private var task: Task<Void, Never>?
    /// Ouvrir un résultat : la page, l'endroit du mot dans son texte (vide au début pour une page), et ⌘ pour un nouvel
    /// onglet.
    public var onOpen: ((URL, NSRange, _ newTab: Bool) -> Void)?

    var isActive: Bool { !query.isEmpty }

    /// La pause après la dernière lettre tapée avant de lancer la recherche (Q198).
    static let typingDelay: TimeInterval = 0.2
    /// Lance l'action après le délai et rend de quoi l'annuler : un minuteur de la boucle principale (aussi pendant un
    /// suivi de souris). Remplacé par une horloge à la main dans les tests.
    var schedule: (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void = { delay, action in
        let timer = Timer(timeInterval: delay, repeats: false) { _ in MainActor.assumeIsolated { action() } }
        RunLoop.main.add(timer, forMode: .common)
        return { timer.invalidate() }
    }
    /// Le texte tapé dont la recherche attend la fin de la pause (`nil` : rien en attente).
    private(set) var pendingText: String?
    private var cancelPending: (() -> Void)?

    /// Prépare le champ (placé par la barre latérale, en haut de la carte) et met la liste des résultats exactement sur
    /// `tree` (la liste de l'arborescence).
    func install(in root: NSView, over tree: NSScrollView, sidebar: SidebarController) {
        self.sidebar = sidebar
        field.placeholderString = L("Search in this Space")
        field.sendsSearchStringImmediately = true
        field.target = self
        field.action = #selector(fieldChanged(_:))
        field.delegate = self
        field.setAccessibilityIdentifier("SidebarSearchField")
        field.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: .init("r"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .sourceList
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked(_:))
        // La liste ne prend jamais le focus : le clavier reste au champ (flèches, Entrée, Échap) ou va à la page ouverte.
        // Sinon un clic sur un résultat lui rendait le focus à la fin du clic, après l'ouverture de la page : le mot
        // trouvé restait sélectionné en gris, et Échap, arrivé à la liste, ne faisait rien (vu à l'écran).
        table.refusesFirstResponder = true
        table.setAccessibilityIdentifier("SidebarSearchResults")
        resultsView.documentView = table
        resultsView.hasVerticalScroller = true
        resultsView.autohidesScrollers = true
        resultsView.drawsBackground = false
        resultsView.isHidden = true
        resultsView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(resultsView)
        NSLayoutConstraint.activate([
            resultsView.topAnchor.constraint(equalTo: tree.topAnchor),
            resultsView.bottomAnchor.constraint(equalTo: tree.bottomAnchor),
            resultsView.leadingAnchor.constraint(equalTo: tree.leadingAnchor),
            resultsView.trailingAnchor.constraint(equalTo: tree.trailingAnchor),
        ])
    }

    // MARK: Chercher

    /// Une lettre tapée (ou effacée) : la recherche part 0,2 s après la dernière (Q198) ; un champ vidé efface tout de
    /// suite.
    @objc func fieldChanged(_ sender: NSSearchField) {
        sidebar?.typeFilter.isTyping = sender === field && !sender.stringValue.isEmpty
        dropPending()
        let text = sender.stringValue
        if SpaceSearch.normalized(text).isEmpty {
            update(text)
            return
        }
        pendingText = text
        cancelPending = schedule(Self.typingDelay) { [weak self] in self?.searchNow() }
    }

    /// Lance tout de suite la recherche en attente (fin de la pause, ou Entrée).
    func searchNow() {
        guard let text = pendingText else { return }
        dropPending()
        update(text)
    }

    private func dropPending() {
        cancelPending?()
        cancelPending = nil
        pendingText = nil
    }

    func update(_ text: String) {
        let q = SpaceSearch.normalized(text)
        // Vide : tout s'efface, même une recherche encore en attente de la fin de la pause.
        if q.isEmpty {
            end()
            return
        }
        guard q != query else { return }
        query = q
        start()
    }

    private func start() {
        guard let sidebar else { return }
        task?.cancel()
        generation += 1
        let gen = generation
        let q = query
        let roots = sidebar.space.locations.filter(\.available).map(\.url)
        rows = []
        finished = false
        table.reloadData()
        show(true)
        task = Task.detached(priority: .userInitiated) { [self] in
            // Les objets temporaires de la lecture sont rendus à la fin de la recherche, pas à la fin du fil.
            let truncated = autoreleasepool {
                SpaceSearch.search(q, under: roots, shouldStop: { Task.isCancelled }) { url, hits in
                    onMainRunLoop { MainActor.assumeIsolated { self.add(generation: gen, url: url, hits: hits) } }
                }
            }
            onMainRunLoop { MainActor.assumeIsolated { self.finish(generation: gen, truncated: truncated) } }
        }
    }

    /// Une page trouvée et ses lignes (aucune : trouvée par son nom) : ajoutées à la liste, le premier résultat choisi si
    /// rien ne l'est encore.
    func add(generation gen: Int, url: URL, hits: [SpaceSearch.Hit]) {
        guard gen == generation else { return }
        rows.append(.page(url, title: DocumentKind.displayName(for: url), byNameOnly: hits.isEmpty))
        rows += hits.map { .hit(url, $0) }
        reload()
        if table.selectedRow < 0 { move(1) }
    }

    func finish(generation gen: Int, truncated: Bool) {
        guard gen == generation else { return }
        finished = true
        task = nil
        if rows.isEmpty { rows.append(.note(L("No results"))) }
        if truncated { rows.append(.note(String(format: L("Only the first %d results are shown"), SpaceSearch.limit))) }
        reload()
    }

    /// Échap dans la page sans rien à y annuler : la recherche en cours se termine (décision Q17). `false` sans recherche.
    func endFromPage() -> Bool {
        guard isActive else { return false }
        end()
        return true
    }

    /// Fin de la recherche : le champ se vide, l'arborescence revient.
    func end() {
        dropPending()
        task?.cancel()
        task = nil
        generation += 1
        query = ""
        rows = []
        finished = true
        if !field.stringValue.isEmpty { field.stringValue = "" }
        sidebar?.typeFilter.isTyping = false
        table.reloadData()
        show(false)
    }

    /// Relit la liste en gardant la ligne choisie (`reloadData` la perd parfois).
    private func reload() {
        let selected = table.selectedRow
        table.reloadData()
        if selected >= 0, selected < rows.count { table.selectRowIndexes([selected], byExtendingSelection: false) }
    }

    private func show(_ results: Bool) {
        resultsView.isHidden = !results
        sidebar?.outline.enclosingScrollView?.isHidden = results
    }

    // MARK: Clavier et clic

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)) where pendingText != nil: searchNow()
        case #selector(NSResponder.moveDown(_:)) where isActive: move(1)
        case #selector(NSResponder.moveUp(_:)) where isActive: move(-1)
        case #selector(NSResponder.insertNewline(_:)) where isActive:
            open(row: table.selectedRow, newTab: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
        case #selector(NSResponder.cancelOperation(_:)) where isActive || !field.stringValue.isEmpty: end()
        default: return false
        }
        return true
    }

    /// Choisit le résultat suivant (`1`) ou précédent (`-1`) : une ligne trouvée, ou une page trouvée par son nom seul ;
    /// au bout, la sélection reste.
    func move(_ direction: Int) {
        var row = table.selectedRow < 0 && direction > 0 ? -1 : table.selectedRow
        repeat { row += direction } while row >= 0 && row < rows.count && !isSelectable(row)
        guard row >= 0, row < rows.count else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    /// Une ligne trouvée, ou une page trouvée par son nom seul (les autres noms de pages servent de titres).
    private func isSelectable(_ row: Int) -> Bool {
        guard row >= 0, row < rows.count else { return false }
        switch rows[row] {
        case .hit: return true
        case .page(_, _, let byNameOnly): return byNameOnly
        case .note: return false
        }
    }

    @objc func clicked(_ sender: Any?) {
        open(row: table.clickedRow, newTab: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
    }

    /// Ouvre un résultat : une ligne trouvée à son mot, une page (son nom, cliqué ou choisi) en haut.
    func open(row: Int, newTab: Bool) {
        guard row >= 0, row < rows.count else { return }
        if isSelectable(row) { table.selectRowIndexes([row], byExtendingSelection: false) }
        switch rows[row] {
        case .hit(let url, let hit): onOpen?(url, hit.range, newTab)
        case .page(let url, _, _): onOpen?(url, NSRange(location: 0, length: 0), newTab)
        case .note: break
        }
    }

    // MARK: Liste

    public func numberOfRows(in tableView: NSTableView) -> Int { shownRows.count }

    public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { isSelectable(row) }

    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        let shown = shownRows
        guard row < shown.count, case .hit = shown[row] else { return 26 }
        return 22
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView()
        let label: NSTextField
        var leading: CGFloat = 12
        let shown = shownRows
        guard row < shown.count else { return nil }
        switch shown[row] {
        case .page(let url, let title, _):
            label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 12, weight: .semibold)
            let icon = NSImageView(image: NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil) ?? NSImage())
            icon.contentTintColor = .secondaryLabelColor
            icon.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(icon)
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
                icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            leading = 32
            cell.toolTip = sidebar.flatMap { s in s.space.location(containing: url).flatMap { SpaceConfig.relativePath(of: url, root: $0.url) } }
            cell.setAccessibilityLabel(title)
        case .hit(_, let h):
            return SearchHitCell(hit: h)
        case .note(let n):
            label = NSTextField(labelWithString: n)
            label.font = .systemFont(ofSize: 12)
            label.textColor = .secondaryLabelColor
        }
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: leading),
            label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}

/// Une ligne trouvée : son numéro et son extrait, sur une seule ligne coupée à la fin. À chaque largeur de la colonne,
/// l'extrait est raccourci au début (« … ») juste assez pour que le mot trouvé se voie en entier.
final class SearchHitCell: NSTableCellView {
    /// Ce que le champ garde de sa largeur pour ses marges (2 pt de chaque côté).
    static let textInset: CGFloat = 4
    let hit: SpaceSearch.Hit
    let label = NSTextField(labelWithString: "")
    /// Le mot trouvé dans le texte affiché.
    private(set) var shownHighlight = NSRange(location: 0, length: 0)
    private var shownWidth: CGFloat = -1

    init(hit: SpaceSearch.Hit) {
        self.hit = hit
        super.init(frame: .zero)
        label.usesSingleLineMode = true
        label.maximumNumberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.cell?.truncatesLastVisibleLine = true
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 32),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        show(width: .greatestFiniteMagnitude)
        setAccessibilityLabel(String(format: L("Line %d: %@"), hit.line, hit.excerpt))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override func layout() {
        super.layout()
        let width = label.bounds.width
        guard width > 0, width != shownWidth else { return }
        shownWidth = width
        show(width: width - Self.textInset)
    }

    private func show(width: CGFloat) {
        let line = hit.line
        let (text, highlight) = Self.fitted(hit.excerpt, highlight: hit.highlight, width: width) {
            Self.attributed(line: line, excerpt: $0, highlight: $1).size().width
        }
        let shown = Self.attributed(line: line, excerpt: text, highlight: highlight)
        shownHighlight = NSRange(location: shown.length - (text as NSString).length + highlight.location, length: highlight.length)
        label.attributedStringValue = shown
    }

    /// Le numéro de la ligne puis l'extrait, le mot trouvé en gras ; une seule ligne, coupée à la fin (sans style de
    /// paragraphe, un texte avec attributs passe à la ligne et la suite est cachée).
    static func attributed(line: Int, excerpt: String, highlight: NSRange) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let text = NSMutableAttributedString(string: "\(line)  ", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor.tertiaryLabelColor,
        ])
        let body = NSMutableAttributedString(string: excerpt, attributes: [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor,
        ])
        body.addAttributes([.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor],
                           range: highlight)
        text.append(body)
        text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        return text
    }

    /// L'extrait tel quel si tout ce qui va jusqu'à la fin du mot trouvé tient dans `width` (mesuré par `measure`) ;
    /// sinon raccourci au début, après une espace si possible, et précédé de « … », juste assez pour que le mot tienne.
    static func fitted(_ excerpt: String, highlight: NSRange, width: CGFloat,
                       measure: (String, NSRange) -> CGFloat) -> (text: String, highlight: NSRange) {
        let ns = excerpt as NSString
        let end = NSMaxRange(highlight)
        func cut(_ start: Int) -> (text: String, highlight: NSRange) {
            ("…" + ns.substring(from: start), NSRange(location: highlight.location - start + 1, length: highlight.length))
        }
        func fits(_ start: Int) -> Bool {
            let c = cut(start)
            return measure((c.text as NSString).substring(to: end - start + 1), c.highlight) <= width
        }
        guard measure(ns.substring(to: end), highlight) > width, highlight.location > 0 else { return (excerpt, highlight) }
        // Le plus petit début qui fait tenir le mot (plus on coupe, plus c'est étroit) ; au pire, le mot lui-même.
        var lo = 1
        var hi = highlight.location
        if fits(hi) {
            while lo < hi {
                let mid = (lo + hi) / 2
                if fits(mid) { hi = mid } else { lo = mid + 1 }
            }
        }
        var start = hi
        let char = ns.rangeOfComposedCharacterSequence(at: start)
        if char.location < start { start = NSMaxRange(char) }
        let space = ns.range(of: " ", options: [], range: NSRange(location: start, length: highlight.location - start))
        if space.location != NSNotFound { start = space.location + 1 }
        return cut(start)
    }
}

extension SpaceWindowController {
    /// ⇧⌥⌘F (« Search in Space ») : le curseur dans le champ de recherche de la carte latérale (toujours ouverte).
    @objc public func searchInSpace(_ sender: Any?) {
        window?.makeFirstResponder(sidebar.search.field)
    }

    /// Ouvre une ligne trouvée par la recherche de la barre latérale : la page, puis le mot trouvé sélectionné et
    /// montré. ⌘ : dans un nouvel onglet.
    func openFound(_ url: URL, range: NSRange, newTab: Bool) {
        if newTab, let manager {
            manager.open(space, page: url, newTabFrom: self).showFound(range, in: url)
            return
        }
        open(url)
        showFound(range, in: url)
    }

    /// Sélectionne `range` dans la page ouverte si c'est bien `url` (la page a pu changer depuis la recherche : la
    /// sélection est ramenée dans le texte).
    func showFound(_ range: NSRange, in url: URL) {
        guard session?.url.standardizedFileURL == url.standardizedFileURL else { return }
        let textView = editor.textView
        let length = (textView.string as NSString).length
        let location = min(range.location, length)
        let r = NSRange(location: location, length: min(range.length, length - location))
        window?.makeFirstResponder(textView)
        textView.setSelectedRange(r)
        textView.scrollRangeToVisible(r)
        if window?.isVisible == true { textView.showFindIndicator(for: r) }
    }
}


/// La cellule du champ de recherche : laisse, à droite, la place d'un bouton d'accessoire (l'icône de filtre par type) ;
/// la croix d'effacement, elle, prend la place de l'icône quand du texte est tapé (l'icône est alors cachée).
final class ChampRechercheCell: NSSearchFieldCell {
    var reserveADroite: CGFloat = 0
    override func searchTextRect(forBounds rect: NSRect) -> NSRect {
        var r = super.searchTextRect(forBounds: rect)
        r.size.width = max(0, r.width - reserveADroite)
        return r
    }
}

final class ChampRecherche: NSSearchField {
    override class var cellClass: AnyClass? { get { ChampRechercheCell.self } set {} }
    /// La largeur gardée libre à droite du texte (0 : tout le champ).
    var reserveADroite: CGFloat {
        get { (cell as? ChampRechercheCell)?.reserveADroite ?? 0 }
        set {
            guard let c = cell as? ChampRechercheCell, c.reserveADroite != newValue else { return }
            c.reserveADroite = newValue
            needsLayout = true
            needsDisplay = true
        }
    }
}
