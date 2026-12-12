import AppKit
import SuperDownCore
import SuperDownEditor

/// Règle de visibilité de File › Page History… (Q161) : visible pour une page d'un Space,
/// cachée dans un document seul (qui a déjà File › Revert To › Browse All Versions… de macOS).
public enum PageHistoryVisibility {
    public static func isVisible(isSpace: Bool) -> Bool {
        isSpace
    }

    public static func isVisible(for responder: Any?) -> Bool {
        if let wc = responder as? NSWindowController {
            return wc is SpaceWindowController
        }
        if let win = responder as? NSWindow {
            return win.windowController is SpaceWindowController
        }
        return false
    }

    public static func updateVisibility(of item: NSMenuItem, isSpace: Bool) {
        item.isHidden = !isVisible(isSpace: isSpace)
    }

    public static func updateVisibility(of item: NSMenuItem, for responder: Any?) {
        item.isHidden = !isVisible(for: responder)
    }
}

/// File › Page History… (Q152 10/11, audit ENR-7) : une feuille sur la fenêtre du Space qui liste les versions
/// gardées de la page (date, taille), montre la version choisie en lecture seule avec le rendu de SuperDown, et
/// propose Copy (le passage choisi, ou toute la version) et Restore (le texte remplace celui de la page par
/// l'éditeur, annulable par ⌘Z). Rien n'est gardé une fois la feuille fermée.
final class PageHistoryController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    struct Entry {
        let date: Date
        let size: Int
        let file: URL
        let showsSeconds: Bool

        init(date: Date, size: Int, file: URL, showsSeconds: Bool = false) {
            self.date = date
            self.size = size
            self.file = file
            self.showsSeconds = showsSeconds
        }
    }

    let pageURL: URL
    let entries: [Entry]
    /// La version montrée : le même rendu que la page, en lecture seule. Créée à l'ouverture, libérée avec la feuille.
    let preview: EditorController
    let table = NSTableView()
    let copyButton = NSButton(title: L("Copy"), target: nil, action: nil)
    let restoreButton = NSButton(title: L("Restore"), target: nil, action: nil)
    let doneButton = NSButton(title: L("Done"), target: nil, action: nil)
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let readOnly: Bool
    /// Le texte de la version choisie (`nil` : pas de texte UTF-8).
    private(set) var selectedText: String?
    var onRestore: ((String) -> Void)?
    var onDone: (() -> Void)?
    /// Où va Copy (remplacé dans les tests).
    var pasteboard = NSPasteboard.general

    static let dateFormatterWithoutSeconds: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    static let dateFormatterWithSeconds: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .medium
        f.doesRelativeDateFormatting = true
        return f
    }()

    /// Le formateur de date ordinaire (sans secondes).
    static var dateFormatter: DateFormatter { dateFormatterWithoutSeconds }

    /// Le texte de date d'une version : avec secondes seulement si au moins deux versions tombent dans la même minute (Q161).
    static func dateString(for entry: Entry) -> String {
        let formatter = entry.showsSeconds ? dateFormatterWithSeconds : dateFormatterWithoutSeconds
        return formatter.string(from: entry.date)
    }

    func dateString(at row: Int) -> String {
        guard entries.indices.contains(row) else { return "" }
        return Self.dateString(for: entries[row])
    }

    static func makeEntries(from raw: [(date: Date, size: Int, file: URL)], calendar: Calendar = .current) -> [Entry] {
        var minuteCounts: [DateComponents: Int] = [:]
        for item in raw {
            let key = calendar.dateComponents([.era, .year, .month, .day, .hour, .minute], from: item.date)
            minuteCounts[key, default: 0] += 1
        }
        return raw.map { item in
            let key = calendar.dateComponents([.era, .year, .month, .day, .hour, .minute], from: item.date)
            let showsSeconds = (minuteCounts[key] ?? 0) > 1
            return Entry(date: item.date, size: item.size, file: item.file, showsSeconds: showsSeconds)
        }
    }

    convenience init(pageURL: URL, versions: [NSFileVersion], kind: DocumentKind, theme: EditorTheme, readOnly: Bool) {
        let raw: [(date: Date, size: Int, file: URL)] = versions.map { v in
            let size = (try? v.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            return (v.modificationDate ?? .distantPast, size, v.url)
        }
        self.init(pageURL: pageURL, entries: Self.makeEntries(from: raw), kind: kind, theme: theme, readOnly: readOnly)
    }

    init(pageURL: URL, entries: [Entry], kind: DocumentKind, theme: EditorTheme, readOnly: Bool) {
        self.pageURL = pageURL
        self.entries = entries
        self.readOnly = readOnly
        preview = EditorController(text: "", kind: kind)
        preview.theme = theme
        preview.documentURL = pageURL
        preview.textView.isEditable = false
        preview.textView.isSelectable = true
        preview.onViewDiagram = MermaidWindow.showDiagram
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 860, height: 560))

        let title = NSTextField(labelWithString: String(format: L("Versions of “%@”"), DocumentKind.displayName(for: pageURL)))
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        title.lineBreakMode = .byTruncatingMiddle

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("version"))
        column.title = L("Versions")
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 40
        table.style = .inset
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(L("Versions"))
        let list = NSScrollView()
        list.documentView = table
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        list.drawsBackground = false

        let page = preview.scrollView
        page.borderType = .noBorder
        let frame = NSBox()
        frame.boxType = .custom
        frame.borderColor = .separatorColor
        frame.borderWidth = 1
        frame.cornerRadius = 6
        frame.contentViewMargins = .zero
        frame.contentView = page

        emptyLabel.stringValue = L("No earlier versions yet. SuperDown keeps a version of the page while you edit it, at most every 10 minutes, and when you leave it.")
        emptyLabel.alignment = .center
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.isHidden = !entries.isEmpty

        copyButton.target = self
        copyButton.action = #selector(copyVersion(_:))
        copyButton.toolTip = L("Copy the selected passage, or the whole version")
        restoreButton.target = self
        restoreButton.action = #selector(restoreVersion(_:))
        restoreButton.keyEquivalent = "\r"
        restoreButton.toolTip = readOnly ? L("This page is read-only.") : L("Replace the page with this version (you can undo it)")
        doneButton.target = self
        doneButton.action = #selector(done(_:))
        doneButton.keyEquivalent = "\u{1b}"
        for b in [copyButton, restoreButton, doneButton] { b.bezelStyle = .push }

        for v in [title, list, frame, emptyLabel, copyButton, restoreButton, doneButton] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            title.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -20),
            list.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 12),
            list.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            list.widthAnchor.constraint(equalToConstant: 220),
            list.bottomAnchor.constraint(equalTo: doneButton.topAnchor, constant: -14),
            frame.topAnchor.constraint(equalTo: list.topAnchor),
            frame.leadingAnchor.constraint(equalTo: list.trailingAnchor, constant: 10),
            frame.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            frame.bottomAnchor.constraint(equalTo: list.bottomAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: frame.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 60),
            emptyLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -60),
            doneButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            doneButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            restoreButton.trailingAnchor.constraint(equalTo: doneButton.leadingAnchor, constant: -8),
            restoreButton.centerYAnchor.constraint(equalTo: doneButton.centerYAnchor),
            copyButton.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            copyButton.centerYAnchor.constraint(equalTo: doneButton.centerYAnchor),
        ])
        list.isHidden = entries.isEmpty
        frame.isHidden = entries.isEmpty
        view = root
        table.reloadData()
        if !entries.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
        showSelection()
    }

    // MARK: Liste

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let e = entries[row]
        let cell = NSTableCellView()
        let date = NSTextField(labelWithString: dateString(at: row))
        date.lineBreakMode = .byTruncatingTail
        let size = NSTextField(labelWithString: ByteCountFormatter.string(fromByteCount: Int64(e.size), countStyle: .file))
        size.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        size.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [date, size])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(stack)
        cell.textField = date
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { showSelection() }

    /// Montre la version choisie dans l'aperçu et met à jour les boutons.
    func showSelection() {
        let row = table.selectedRow
        if entries.indices.contains(row), let data = try? Data(contentsOf: entries[row].file) {
            selectedText = PageSession.text(ofVersion: data)
        } else {
            selectedText = nil
        }
        preview.textView.isEditable = true
        preview.replaceAll(with: selectedText ?? (entries.indices.contains(row) ? L("This version can't be shown (it isn't UTF-8 text).") : ""))
        preview.textView.isEditable = false
        preview.textView.setSelectedRange(NSRange(location: 0, length: 0))
        preview.textView.scroll(.zero)
        copyButton.isEnabled = selectedText != nil
        restoreButton.isEnabled = selectedText != nil && !readOnly
    }

    // MARK: Boutons

    /// Copy : le passage choisi dans l'aperçu (son markdown), ou toute la version sans sélection.
    @objc func copyVersion(_ sender: Any?) {
        guard let text = selectedText else { return }
        let r = preview.textView.selectedRange()
        let ns = preview.textView.string as NSString
        let passage = r.length > 0 && NSMaxRange(r) <= ns.length ? ns.substring(with: r) : text
        pasteboard.clearContents()
        pasteboard.setString(passage, forType: .string)
    }

    @objc func restoreVersion(_ sender: Any?) {
        guard let text = selectedText, !readOnly else { return }
        onRestore?(text)
    }

    @objc func done(_ sender: Any?) { onDone?() }
}

extension SpaceWindowController {
    /// File › Page History… : grisé sans page ouverte, ou quand macOS ne garde pas de versions sur ce disque.
    @objc(showPageHistory:) public func showPageHistory(_ sender: Any?) {
        guard let s = session, s.keepsVersions, let window, pageHistorySheet == nil else { return }
        // Le texte en cours va d'abord sur le disque : la liste et la page actuelle sont à jour.
        if s.autosaves, s.isEdited, !s.hasConflict { s.save() }
        let controller = makePageHistory(for: s)
        let sheet = NSWindow(contentViewController: controller)
        sheet.title = L("Page History")
        pageHistorySheet = sheet
        window.beginSheet(sheet)
    }

    /// La feuille d'historique de la page `s` (sans l'afficher), reliée à Restore et Done.
    func makePageHistory(for s: PageSession) -> PageHistoryController {
        let controller = PageHistoryController(pageURL: s.url, versions: PageVersions.list(s.url), kind: editor.documentKind,
                                               theme: editor.theme, readOnly: s.isReadOnly)
        controller.onDone = { [weak self] in self?.closePageHistory() }
        controller.onRestore = { [weak self, weak s] text in
            guard let self else { return }
            self.closePageHistory()
            guard let s, self.session === s else { return }
            s.restore(text, actionName: L("Restore Version"))
            self.updateEditedMark()
            self.window?.makeFirstResponder(self.editor.textView)
        }
        return controller
    }

    func closePageHistory() {
        guard let sheet = pageHistorySheet else { return }
        pageHistorySheet = nil
        sheet.sheetParent?.endSheet(sheet)
        sheet.orderOut(nil)
        sheet.contentViewController = nil
    }

    /// La validation de File › Page History… : visible pour une page d'un Space, grisé quand macOS ne garde pas de
    /// versions sur ce disque (réseau, exFAT) ou sans page ouverte.
    func validatePageHistory(_ item: NSMenuItem) -> Bool {
        PageHistoryVisibility.updateVisibility(of: item, isSpace: true)
        guard let s = session else {
            item.toolTip = nil
            return false
        }
        guard s.keepsVersions else {
            item.toolTip = L("Versions aren't available on this disk (network, read-only or exFAT).")
            return false
        }
        item.toolTip = nil
        return pageHistorySheet == nil
    }
}

extension EditorController {
    /// Remplace tout le texte par une seule modification annulable (seul le passage qui diffère change), nommée
    /// `actionName` dans Edit › Undo.
    func replaceAllUndoably(with text: String, actionName: String) {
        let old = textView.string as NSString
        let new = text as NSString
        guard old as String != text else { return }
        let shortest = min(old.length, new.length)
        var head = 0
        while head < shortest, old.character(at: head) == new.character(at: head) { head += 1 }
        var tail = 0
        while tail < shortest - head, old.character(at: old.length - 1 - tail) == new.character(at: new.length - 1 - tail) { tail += 1 }
        // Pas au milieu d'une paire de substitution (emoji).
        if head > 0, UTF16.isLeadSurrogate(old.character(at: head - 1)) { head -= 1 }
        if tail > 0, UTF16.isTrailSurrogate(old.character(at: old.length - tail)) { tail -= 1 }
        let range = NSRange(location: head, length: old.length - head - tail)
        let replacement = new.substring(with: NSRange(location: head, length: new.length - head - tail))
        apply(Edit([Edit.Change(range, replacement)], caret: head))
        textView.undoManager?.setActionName(actionName)
    }
}
