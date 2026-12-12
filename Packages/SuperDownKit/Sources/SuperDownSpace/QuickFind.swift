import AppKit
import SuperDownCore

/// ⇧⌘F : chercher une page dans tout le Space (dossier principal et emplacements externes), par son titre et par son
/// texte. Les titres viennent d'une lecture des dossiers au moment de chercher, le texte de Spotlight : SuperDown ne
/// garde aucun index en mémoire (décision du 2026-10-17).
public final class QuickFindController: NSObject, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    public struct Result: Equatable {
        public let url: URL
        public let title: String
        /// Le dossier de la page, relatif à son emplacement (« Projet/Tâches »).
        public let place: String
        public let inContent: Bool
    }

    let space: Space
    let panel: NSPanel
    let field = NSSearchField()
    let table = NSTableView()
    private var titles: [(url: URL, title: String, place: String)] = []
    public private(set) var results: [Result] = []
    private var query: NSMetadataQuery?
    public var onOpen: ((URL, _ newTab: Bool) -> Void)?

    public init(space: Space) {
        self.space = space
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 380), styleMask: [.titled, .fullSizeContentView],
                        backing: .buffered, defer: true)
        super.init()
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 380))
        field.placeholderString = L("Search pages in this Space")
        field.font = .systemFont(ofSize: 16)
        field.delegate = self
        field.setAccessibilityIdentifier("QuickFindField")
        let column = NSTableColumn(identifier: .init("r"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 40
        table.style = .plain
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openSelected(_:))
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        for v in [field, scroll] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: content.topAnchor, constant: 28),
            field.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            field.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            scroll.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        panel.contentView = content
    }

    /// Ouvre la recherche au-dessus de la fenêtre.
    public func show(in window: NSWindow) {
        loadTitles()
        update("")
        window.beginSheet(panel)
        panel.makeFirstResponder(field)
    }

    public func close() {
        titlesTask?.cancel()
        titlesTask = nil
        query?.stop()
        query = nil
        panel.sheetParent?.endSheet(panel)
    }

    /// Une lecture des titres est en cours : la liste n'a encore que ceux de la lecture d'avant (aucun à l'ouverture).
    public private(set) var isLoadingTitles = false
    /// Numéro de la lecture en cours : ce que rend une lecture remplacée est ignoré.
    private var titlesGeneration = 0
    private var titlesTask: Task<Void, Never>?

    /// Les titres de toutes les pages du Space (lecture des dossiers, faite à l'ouverture de la recherche), **hors du fil
    /// principal** (2026-12-08) : dans un Space de code (≈ 1,5 million d'éléments), la lecture figeait l'app 23 s avant
    /// d'afficher la recherche. À leur arrivée, le texte du champ est cherché de nouveau (titres et Spotlight, dont les
    /// pages ne sont gardées que si leur titre est connu).
    func loadTitles() {
        titlesTask?.cancel()
        titlesGeneration += 1
        let gen = titlesGeneration
        isLoadingTitles = true
        table.reloadData()
        let locations = space.locations.filter(\.available).map { (url: $0.url, name: $0.name) }
        titlesTask = Task.detached(priority: .userInitiated) { [self] in
            var found: [(url: URL, title: String, place: String)] = []
            for l in locations {
                for url in Library.allPages(under: l.url, shouldStop: { Task.isCancelled }) {
                    let parent = url.deletingLastPathComponent()
                    let rel = SpaceConfig.relativePath(of: parent, root: l.url) ?? ""
                    found.append((url, url.deletingPathExtension().lastPathComponent, rel.isEmpty ? l.name : l.name + "/" + rel))
                }
            }
            if Task.isCancelled { return }
            let titles = found
            onMainRunLoop { MainActor.assumeIsolated { self.titlesLoaded(titles, generation: gen) } }
        }
    }

    private func titlesLoaded(_ loaded: [(url: URL, title: String, place: String)], generation gen: Int) {
        guard gen == titlesGeneration else { return }
        titles = loaded
        isLoadingTitles = false
        titlesTask = nil
        update(field.stringValue)
    }

    static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    /// Résultats pour le texte tapé : titres qui commencent par lui, puis titres qui le contiennent, puis pages dont
    /// le texte le contient (Spotlight, arrive un peu après).
    public func update(_ text: String) {
        let q = Self.fold(text.trimmingCharacters(in: .whitespaces))
        var starts: [Result] = []
        var contains: [Result] = []
        for t in titles {
            let f = Self.fold(t.title)
            let r = Result(url: t.url, title: t.title, place: t.place, inContent: false)
            if q.isEmpty || f.hasPrefix(q) { starts.append(r) } else if f.contains(q) { contains.append(r) }
        }
        let byTitle: (Result, Result) -> Bool = { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        results = Array((starts.sorted(by: byTitle) + contains.sorted(by: byTitle)).prefix(200))
        table.reloadData()
        if !results.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
        searchContent(q.isEmpty ? nil : text.trimmingCharacters(in: .whitespaces))
    }

    func searchContent(_ text: String?) {
        query?.stop()
        query = nil
        guard let text, !text.isEmpty else { return }
        let q = NSMetadataQuery()
        q.searchScopes = space.locations.filter(\.available).map(\.url)
        q.predicate = NSPredicate(format: "(kMDItemTextContent CONTAINS[cd] %@) AND ((kMDItemFSName ENDSWITH[c] '.md') OR (kMDItemFSName ENDSWITH[c] '.markdown'))", text)
        NotificationCenter.default.addObserver(self, selector: #selector(contentFound(_:)), name: .NSMetadataQueryDidFinishGathering, object: q)
        query = q
        q.start()
    }

    @objc func contentFound(_ note: Notification) {
        guard let q = note.object as? NSMetadataQuery, q === query else { return }
        q.disableUpdates()
        var seen = Set(results.map { $0.url.standardizedFileURL.path })
        for case let item as NSMetadataItem in q.results {
            guard let path = item.value(forAttribute: NSMetadataItemPathKey) as? String, !seen.contains(path) else { continue }
            let url = URL(fileURLWithPath: path)
            guard !path.contains("/."), let t = titles.first(where: { $0.url.standardizedFileURL.path == path }) else { continue }
            seen.insert(path)
            results.append(Result(url: url, title: t.title, place: t.place, inContent: true))
        }
        q.stop()
        let selected = table.selectedRow
        table.reloadData()
        if !results.isEmpty { table.selectRowIndexes([max(0, selected)], byExtendingSelection: false) }
    }

    // MARK: Clavier

    public func controlTextDidChange(_ obj: Notification) { update(field.stringValue) }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): move(1)
        case #selector(NSResponder.moveUp(_:)): move(-1)
        case #selector(NSResponder.insertNewline(_:)): openSelected(nil)
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }

    func move(_ d: Int) {
        guard !results.isEmpty else { return }
        let row = min(max(table.selectedRow + d, 0), results.count - 1)
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    @objc func openSelected(_ sender: Any?) {
        let row = table.selectedRow
        guard row >= 0, row < results.count else { return }
        let newTab = NSApp.currentEvent?.modifierFlags.contains(.command) == true
        let url = results[row].url
        close()
        onOpen?(url, newTab)
    }

    // MARK: Liste

    /// Les résultats, puis « Searching… » tant que les noms des pages sont lus (Q198).
    public func numberOfRows(in tableView: NSTableView) -> Int { results.count + (isLoadingTitles ? 1 : 0) }

    public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { row < results.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView()
        guard row < results.count else {
            let note = NSTextField(labelWithString: L("Searching…"))
            note.font = .systemFont(ofSize: 12)
            note.textColor = .secondaryLabelColor
            note.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(note)
            NSLayoutConstraint.activate([
                note.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 14),
                note.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }
        let r = results[row]
        let title = NSTextField(labelWithString: r.title)
        title.font = .systemFont(ofSize: 14)
        let place = NSTextField(labelWithString: r.place + (r.inContent ? " · " + L("in text") : ""))
        place.font = .systemFont(ofSize: 11)
        place.textColor = .secondaryLabelColor
        let icon = NSImageView(image: NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil) ?? NSImage())
        for v in [icon, title, place] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(v)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 14),
            icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            title.topAnchor.constraint(equalTo: cell.topAnchor, constant: 3),
            title.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -14),
            place.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            place.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 1),
            place.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -14),
        ])
        cell.setAccessibilityLabel(r.title)
        return cell
    }
}

extension SpaceWindowController {
    /// ⇧⌘F.
    @objc public func quickFind(_ sender: Any?) {
        guard let window else { return }
        let finder = QuickFindController(space: space)
        finder.onOpen = { [weak self] url, newTab in
            guard let self else { return }
            if newTab { self.manager?.open(self.space, page: url, newTabFrom: self) } else { self.open(url) }
        }
        quickFindController = finder
        finder.show(in: window)
    }
}
