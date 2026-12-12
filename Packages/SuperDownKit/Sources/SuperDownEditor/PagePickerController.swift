import AppKit
import SuperDownCore

/// La liste de choix des pages qui s'ouvre quand on tape `[[` (audit MD-7, Q109), comme dans Obsidian : le texte
/// tapé ensuite reste dans le document et filtre la liste ; ↑ ↓ choisissent, Entrée ou Tab écrivent `[[nom]]`, Échap
/// ferme en laissant le texte tapé. Elle se ferme aussi au bout de 3 caractères sans résultat, ou si le curseur
/// quitte le lien.
///
/// Les pages sont lues à l'ouverture, hors du fil principal (`PagePicker.list`, borné) ; rien n'est gardé une fois la
/// liste fermée.
final class PagePickerController {
    let panel: NSPanel
    let list = PagePickerListView()
    private let scroll = NSScrollView()
    /// Position du premier `[` dans le texte.
    let location: Int
    /// Les pages du Space, `nil` pendant leur lecture.
    private(set) var all: [PageChoice]?
    private(set) var items: [PageChoice] = []
    private(set) var selected = 0
    private var lastQueryWithResults = 0
    private var query = ""
    var onChoose: ((PageChoice) -> Void)?
    var onDismiss: (() -> Void)?
    /// Appelé une fois les pages lues.
    var onLoaded: (() -> Void)?
    private let stop = StopFlag()
    private var localMonitor: Any?
    private var resignObserver: Any?

    static let width: CGFloat = 324

    init(location: Int, roots: [URL], page: URL?) {
        self.location = location
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 200),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        let effect = NSVisualEffectView()
        effect.material = .menu
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 8
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.separatorColor.cgColor
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        effect.addSubview(scroll)
        panel.contentView = effect
        list.onClick = { [weak self] i in
            guard let self, i < self.items.count else { return }
            self.onChoose?(self.items[i])
        }
        list.onHover = { [weak self] i in self?.select(i) }
        load(roots: roots, page: page)
    }

    private func load(roots: [URL], page: URL?) {
        let stop = stop
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let pages = autoreleasepool { PagePicker.list(roots: roots, page: page, shouldStop: { stop.isSet }) }
            onMain {
                guard let self, let pages, !stop.isSet else { return }
                self.all = pages
                self.onLoaded?()
            }
        }
    }

    /// Met la liste à jour pour le texte tapé après `[[`. Rend `false` quand la liste doit se fermer.
    func update(query: String) -> Bool {
        self.query = query
        guard let all else {
            items = []
            list.update(items: [], state: .loading, selected: 0)
            layout()
            return true
        }
        let results = PagePicker.filter(query, all)
        if results.isEmpty {
            if query.count - lastQueryWithResults >= 3 { return false }
        } else {
            lastQueryWithResults = query.count
        }
        items = results
        selected = 0
        list.update(items: items, state: all.isEmpty ? .noPages : .ready, selected: selected)
        layout()
        return true
    }

    func select(_ i: Int) {
        guard !items.isEmpty else { return }
        selected = (i + items.count) % items.count
        list.selected = selected
        list.scrollRowToVisible(selected)
    }

    func moveSelection(_ delta: Int) { select(selected + delta) }

    var selectedItem: PageChoice? { items.isEmpty ? nil : items[selected] }

    private func layout() {
        let height = max(min(list.frame.height, 300), 36)
        panel.setContentSize(NSSize(width: Self.width, height: height))
        scroll.frame = NSRect(x: 0, y: 0, width: Self.width, height: height)
        list.frame.size.width = Self.width
    }

    /// Place la liste sous le `[[` (au-dessus s'il n'y a pas la place).
    func show(below rect: NSRect, in window: NSWindow) {
        let size = panel.frame.size
        let screen = window.screen?.visibleFrame ?? .infinite
        var origin = NSPoint(x: rect.minX - 8, y: rect.minY - size.height - 6)
        if origin.y < screen.minY { origin.y = rect.maxY + 6 }
        origin.x = min(max(origin.x, screen.minX), screen.maxX - size.width)
        panel.setFrameOrigin(origin)
        // Fenêtre jamais affichée (tests, dessin hors écran) : la liste reste ouverte sans s'afficher (un panneau enfant
        // ferait apparaître sa fenêtre à l'écran).
        if window.isVisible {
            if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
            panel.orderFront(nil)
        }
        if localMonitor == nil {
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                guard let self else { return event }
                if event.window != self.panel {
                    if let view = event.window?.contentView?.hitTest(event.locationInWindow), view is NSTextView { return event }
                    self.onDismiss?()
                }
                return event
            }
        }
        if resignObserver == nil {
            resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                                                                   object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onDismiss?() }
            }
        }
    }

    func close() {
        stop.set()
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }
}

/// Les lignes de la liste : une icône de page, le nom, et le dossier de la page en gris à droite.
final class PagePickerListView: NSView {
    enum State { case loading, noPages, ready }

    private(set) var items: [PageChoice] = []
    private(set) var state = State.loading
    var selected = 0 { didSet { needsDisplay = true } }
    var onClick: ((Int) -> Void)?
    var onHover: ((Int) -> Void)?
    private var tracking: NSTrackingArea?

    static let rowHeight: CGFloat = 28
    static let inset: CGFloat = 5

    override var isFlipped: Bool { true }

    func update(items: [PageChoice], state: State, selected: Int) {
        self.items = items
        self.state = state
        let rows = max(items.count, 1)
        frame = NSRect(x: 0, y: 0, width: PagePickerController.width, height: CGFloat(rows) * Self.rowHeight + 2 * Self.inset)
        self.selected = selected
        needsDisplay = true
    }

    /// Le texte de la ligne seule quand il n'y a rien à choisir.
    var message: String? {
        guard items.isEmpty else { return nil }
        switch state {
        case .loading: return localized("Loading pages…")
        case .noPages: return localized("No pages in this Space")
        case .ready: return localized("No matching pages")
        }
    }

    func localized(_ key: String) -> String { NSLocalizedString(key, bundle: .module, comment: "") }

    func scrollRowToVisible(_ i: Int) {
        guard i < items.count else { return }
        scrollToVisible(NSRect(x: 0, y: Self.inset + CGFloat(i) * Self.rowHeight - 4, width: 1, height: Self.rowHeight + 8))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
    }

    private func index(at point: NSPoint) -> Int? {
        let i = Int(((point.y - Self.inset) / Self.rowHeight).rounded(.down))
        return point.y >= Self.inset && i >= 0 && i < items.count ? i : nil
    }

    override func mouseMoved(with event: NSEvent) {
        if let i = index(at: convert(event.locationInWindow, from: nil)), i != selected { onHover?(i) }
    }

    override func mouseDown(with event: NSEvent) {
        if let i = index(at: convert(event.locationInWindow, from: nil)) { onClick?(i) }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        SlashListView.drawingAppearance(effectiveAppearance).performAsCurrentDrawingAppearance { drawRows() }
    }

    private func drawRows() {
        if let message {
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]
            (message as NSString).draw(at: NSPoint(x: 14, y: Self.inset + 6), withAttributes: a)
            return
        }
        for (i, item) in items.enumerated() {
            let y = Self.inset + CGFloat(i) * Self.rowHeight
            let row = NSRect(x: 4, y: y, width: bounds.width - 8, height: Self.rowHeight)
            guard row.intersects(visibleRect.insetBy(dx: 0, dy: -Self.rowHeight)) else { continue }
            let colors = SlashListView.colors(selected: i == selected)
            if let fill = colors.fill {
                fill.setFill()
                NSBezierPath(roundedRect: row, xRadius: 5, yRadius: 5).fill()
            }
            let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
                .applying(NSImage.SymbolConfiguration(paletteColors: [colors.subtitle]))
            if let icon = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                let s = icon.size
                icon.draw(in: NSRect(x: 14 + (16 - s.width) / 2, y: y + (Self.rowHeight - s.height) / 2, width: s.width, height: s.height))
            }
            let folderAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: colors.hint]
            let folderWidth = item.folder.isEmpty ? 0 : min((item.folder as NSString).size(withAttributes: folderAttrs).width, 120)
            let nameAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: colors.title,
                                                            .paragraphStyle: Self.truncating(.byTruncatingTail)]
            let nameX: CGFloat = 38
            let nameWidth = bounds.width - nameX - 14 - (folderWidth > 0 ? folderWidth + 10 : 0)
            (item.name as NSString).draw(in: NSRect(x: nameX, y: y + 5, width: nameWidth, height: 18), withAttributes: nameAttrs)
            if folderWidth > 0 {
                var a = folderAttrs
                a[.paragraphStyle] = Self.truncating(.byTruncatingHead)
                (item.folder as NSString).draw(in: NSRect(x: bounds.width - 14 - folderWidth, y: y + 7, width: folderWidth, height: 16), withAttributes: a)
            }
        }
    }

    static func truncating(_ mode: NSLineBreakMode) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = mode
        return p
    }
}

extension EditorController {
    /// La liste peut-elle s'ouvrir à cette place : une page markdown d'un Space, hors code, tableau et texte brut.
    func pagePickerAllowed(at p: Int) -> Bool {
        !spaceRoots.isEmpty && slashMenuAllowed(at: p)
    }

    func openPagePicker(at location: Int) {
        closePagePicker()
        let picker = PagePickerController(location: location, roots: spaceRoots, page: documentURL)
        picker.onChoose = { [weak self] item in self?.choosePage(item) }
        picker.onDismiss = { [weak self] in self?.closePagePicker() }
        picker.onLoaded = { [weak self, weak picker] in
            guard let self, let picker, self.pagePicker === picker else { return }
            self.updatePagePicker()
        }
        pagePicker = picker
        updatePagePicker()
    }

    func closePagePicker() {
        pagePicker?.close()
        pagePicker = nil
    }

    /// Après chaque frappe ou déplacement : ouvre la liste après un `[` tapé qui forme `[[`, filtre, ou ferme si le
    /// curseur a quitté le lien.
    func updatePagePicker() {
        let armed = pagePickerArmed
        pagePickerArmed = false
        let s = storage.string as NSString
        let caret = textView.selectedRange()
        if pagePicker == nil {
            guard armed, caret.length == 0, let open = PagePicker.opensList(in: s, caret: caret.location),
                  analysis.lines.length == storage.length, pagePickerAllowed(at: open) else { return }
            openPagePicker(at: open)
            return
        }
        guard let picker = pagePicker else { return }
        guard caret.length == 0, analysis.lines.length == storage.length,
              let query = PagePicker.query(in: s, open: picker.location, caret: caret.location),
              analysis.lines.line(containing: caret.location) == analysis.lines.line(containing: picker.location),
              picker.update(query: query) else {
            closePagePicker()
            return
        }
        guard let window = textView.window else { return }
        let rect = textView.firstRect(forCharacterRange: NSRange(location: picker.location, length: 2), actualRange: nil)
        picker.show(below: rect, in: window)
    }

    /// Les touches pendant que la liste est ouverte. Échap la ferme et laisse le texte tapé.
    func pagePickerHandles(_ selector: Selector) -> Bool {
        guard let picker = pagePicker else { return false }
        switch selector {
        case #selector(NSResponder.moveUp(_:)): picker.moveSelection(-1)
        case #selector(NSResponder.moveDown(_:)): picker.moveSelection(1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            if let item = picker.selectedItem { choosePage(item) } else { closePagePicker() }
        case #selector(NSResponder.cancelOperation(_:)): closePagePicker()
        default: return false
        }
        return true
    }

    /// Écrit `[[nom]]` à la place du `[[texte tapé` ; un ⌘Z le défait.
    func choosePage(_ item: PageChoice) {
        guard let picker = pagePicker else { return }
        let caret = textView.selectedRange().location
        let location = picker.location
        closePagePicker()
        let text = PagePicker.insertion(item.name)
        textView.breakUndoCoalescing()
        apply(Edit([Edit.Change(NSRange(location: location, length: caret - location), text)], caret: location + (text as NSString).length))
        textView.breakUndoCoalescing()
    }
}
