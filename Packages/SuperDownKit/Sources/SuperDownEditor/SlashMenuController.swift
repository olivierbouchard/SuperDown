import AppKit
import SuperDownCore

/// Le menu « / », comme celui de Notion : il s'ouvre à la frappe de « / », le texte tapé ensuite reste dans le
/// document et filtre la liste ; flèches, Entrée, Tab, Échap ; il se ferme au bout de 3 lettres sans résultat.
final class SlashMenuController {
    let panel: NSPanel
    private let list = SlashListView()
    private let scroll = NSScrollView()
    /// Position du « / » dans le texte.
    private(set) var location: Int
    private(set) var items: [SlashMenu.Item] = []
    private var selected = 0
    private var lastQueryWithResults = 0
    var onChoose: ((SlashMenu.Item) -> Void)?
    var onDismiss: (() -> Void)?
    private var localMonitor: Any?
    private var resignObserver: Any?

    init(location: Int) {
        self.location = location
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 324, height: 300),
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
    }

    var isEmpty: Bool { items.isEmpty }

    /// Met la liste à jour pour le texte tapé après « / ». Rend `false` quand le menu doit se fermer.
    func update(query: String, title: @escaping (String) -> String, recent: [String]) -> Bool {
        let results = SlashMenu.filter(query, title: title, recent: recent)
        if results.isEmpty {
            let typedSinceResults = query.count - lastQueryWithResults
            if typedSinceResults >= 3 || query.hasSuffix(" ") { return false }
        } else {
            lastQueryWithResults = query.count
        }
        if query.hasPrefix(" ") { return false }
        items = results
        selected = 0
        list.update(items: items, grouped: query.isEmpty, title: title, selected: selected)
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

    var selectedItem: SlashMenu.Item? { items.isEmpty ? nil : items[selected] }

    private func layout() {
        let height = min(list.frame.height, 340)
        panel.setContentSize(NSSize(width: 324, height: max(height, 44)))
        scroll.frame = NSRect(x: 0, y: 0, width: 324, height: max(height, 44))
        list.frame.size.width = 324
    }

    /// Place le menu sous le « / » (au-dessus s'il n'y a pas la place).
    func show(below rect: NSRect, in window: NSWindow) {
        let size = panel.frame.size
        let screen = window.screen?.visibleFrame ?? .infinite
        var origin = NSPoint(x: rect.minX - 8, y: rect.minY - size.height - 6)
        if origin.y < screen.minY { origin.y = rect.maxY + 6 }
        origin.x = min(max(origin.x, screen.minX), screen.maxX - size.width)
        panel.setFrameOrigin(origin)
        // Fenêtre jamais affichée (tests, dessin hors écran) : le menu reste ouvert sans s'afficher, car un panneau
        // enfant ferait apparaître sa fenêtre à l'écran.
        if window.isVisible {
            if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
            panel.orderFront(nil)
        }
        if localMonitor == nil {
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                guard let self else { return event }
                if event.window != self.panel {
                    if let eventView = event.window?.contentView?.hitTest(event.locationInWindow),
                       eventView is NSTextView {
                        return event
                    }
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
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }
}

/// La liste du menu : en-têtes de groupe et lignes (icône, nom, description, raccourci markdown).
final class SlashListView: NSView {
    private struct Row { var item: SlashMenu.Item?; var header: String?; var y: CGFloat; var height: CGFloat }
    private var rows: [Row] = []
    private var title: (String) -> String = { $0 }
    var selected = 0 { didSet { needsDisplay = true } }
    var onClick: ((Int) -> Void)?
    var onHover: ((Int) -> Void)?
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }

    func update(items: [SlashMenu.Item], grouped: Bool, title: @escaping (String) -> String, selected: Int) {
        self.title = title
        rows = []
        var y: CGFloat = 6
        var group = ""
        if items.isEmpty {
            rows.append(Row(item: nil, header: title("No results"), y: y, height: 32))
            y += 32
        }
        for item in items {
            if grouped, item.group != group {
                group = item.group
                rows.append(Row(item: nil, header: title(group), y: y, height: 26))
                y += 26
            }
            rows.append(Row(item: item, header: nil, y: y, height: 44))
            y += 44
        }
        frame = NSRect(x: 0, y: 0, width: 324, height: y + 6)
        self.selected = selected
        needsDisplay = true
    }

    private var itemRows: [Row] { rows.filter { $0.item != nil } }

    func scrollRowToVisible(_ i: Int) {
        guard i < itemRows.count else { return }
        let r = itemRows[i]
        scrollToVisible(NSRect(x: 0, y: r.y - 26, width: 1, height: r.height + 32))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
    }

    private func index(at point: NSPoint) -> Int? {
        itemRows.firstIndex { point.y >= $0.y && point.y < $0.y + $0.height }
    }

    override func mouseMoved(with event: NSEvent) {
        if let i = index(at: convert(event.locationInWindow, from: nil)), i != selected { onHover?(i) }
    }

    override func mouseDown(with event: NSEvent) {
        if let i = index(at: convert(event.locationInWindow, from: nil)) { onClick?(i) }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Les couleurs d'une ligne : celle qui est choisie prend la couleur de sélection, texte blanc, comme les menus
    /// de macOS.
    struct RowColors {
        var fill: NSColor?
        var title: NSColor
        var subtitle: NSColor
        var hint: NSColor
    }

    static func colors(selected: Bool) -> RowColors {
        guard selected else {
            return RowColors(fill: nil, title: .labelColor, subtitle: .secondaryLabelColor, hint: .tertiaryLabelColor)
        }
        let text = NSColor.alternateSelectedControlTextColor
        return RowColors(fill: .selectedContentBackgroundColor, title: text, subtitle: text.withAlphaComponent(0.8),
                         hint: text.withAlphaComponent(0.7))
    }

    /// Dans le panneau vibrant, l'apparence héritée est « vibrante » : les couleurs secondaires y sont des gris
    /// opaques prévus pour un mélange spécial, presque invisibles dessinés normalement. On dessine avec l'apparence
    /// claire ou sombre correspondante.
    static func drawingAppearance(_ inherited: NSAppearance) -> NSAppearance {
        NSAppearance(named: inherited.bestMatch(from: [.darkAqua, .aqua]) ?? .aqua) ?? inherited
    }

    override func draw(_ dirtyRect: NSRect) {
        Self.drawingAppearance(effectiveAppearance).performAsCurrentDrawingAppearance { drawRows() }
    }

    private func drawRows() {
        var itemIndex = 0
        for row in rows {
            if let header = row.header {
                let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor]
                (header as NSString).draw(at: NSPoint(x: 14, y: row.y + 8), withAttributes: a)
                continue
            }
            guard let item = row.item else { continue }
            let rect = NSRect(x: 4, y: row.y, width: bounds.width - 8, height: row.height)
            let colors = Self.colors(selected: itemIndex == selected)
            if let fill = colors.fill {
                fill.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            }
            let icon = NSRect(x: 12, y: row.y + 6, width: 32, height: 32)
            NSColor.textBackgroundColor.setFill()
            let box = NSBezierPath(roundedRect: icon, xRadius: 4, yRadius: 4)
            box.fill()
            NSColor.separatorColor.setStroke()
            box.lineWidth = 0.5
            box.stroke()
            let glyph = Self.glyph(item)
            let ga: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor]
            let gs = (glyph as NSString).size(withAttributes: ga)
            (glyph as NSString).draw(at: NSPoint(x: icon.midX - gs.width / 2, y: icon.midY - gs.height / 2), withAttributes: ga)
            let ta: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: colors.title]
            (title(item.title) as NSString).draw(at: NSPoint(x: 54, y: row.y + 6), withAttributes: ta)
            let sa: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: colors.subtitle]
            (title(item.subtitle) as NSString).draw(at: NSPoint(x: 54, y: row.y + 24), withAttributes: sa)
            if !item.hint.isEmpty {
                let ha: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: colors.hint]
                let hs = (item.hint as NSString).size(withAttributes: ha)
                (item.hint as NSString).draw(at: NSPoint(x: bounds.width - 16 - hs.width, y: row.y + 14), withAttributes: ha)
            }
            itemIndex += 1
        }
    }

    static func glyph(_ item: SlashMenu.Item) -> String {
        switch item.action {
        case .duplicate: return "⧉"
        case .delete: return "⌫"
        case .image: return "▨"
        case .table: return "⊞"
        case .equation, .inlineEquation: return "√x"
        case .callout: return "ⓘ"
        case .footnote: return "¹"
        case .block(let t), .turnInto(let t):
            switch t {
            case .text: return "T"
            case .heading1: return "H1"
            case .heading2: return "H2"
            case .heading3: return "H3"
            case .heading4: return "H4"
            case .heading5: return "H5"
            case .heading6: return "H6"
            case .bulleted: return "•"
            case .numbered: return "1."
            case .todo: return "☑"
            case .toggle: return "▸"
            case .quote: return "❝"
            case .divider: return "—"
            case .code: return "</>"
            }
        }
    }
}

extension EditorController {
    func slashMenuAllowed(at p: Int) -> Bool {
        guard documentKind.isMarkdown, !isRaw, analysis.lines.length == storage.length else { return false }
        let l = analysis.lines.line(containing: p)
        let k = analysis.styles[l].kind
        if k == .code || k == .raw || k == .table || analysis.styles[l].isHidden { return false }
        return !analysis.spans.contains { $0.style == .code && $0.range.location <= p && p <= $0.range.upperBound }
    }

    func openSlashMenu(at location: Int) {
        closeSlashMenu()
        let menu = SlashMenuController(location: location)
        menu.onChoose = { [weak self] item in self?.chooseSlashItem(item) }
        menu.onDismiss = { [weak self] in self?.dismissSlashMenu() }
        slash = menu
        updateSlashMenu()
    }

    func dismissSlashMenu() {
        guard slash != nil else { return }
        if !revertAddedBlock() { closeSlashMenu() }
    }

    func closeSlashMenu() {
        slash?.close()
        slash = nil
        addedBlock = nil
    }

    /// Après chaque frappe ou déplacement : filtre, ou ferme si le curseur a quitté la commande.
    func updateSlashMenu() {
        guard let menu = slash else { return }
        let s = storage.string as NSString
        let caret = textView.selectedRange()
        guard menu.location < s.length, s.character(at: menu.location) == 0x2F, caret.length == 0,
              caret.location > menu.location,
              analysis.lines.line(containing: caret.location) == analysis.lines.line(containing: menu.location) else {
            if !revertAddedBlock(to: caret.location) { closeSlashMenu() }
            return
        }
        let query = s.substring(with: NSRange(location: menu.location + 1, length: caret.location - menu.location - 1))
        guard menu.update(query: query, title: localized, recent: recentSlashItems) else {
            closeSlashMenu()
            return
        }
        guard let window = textView.window else { return }
        let rect = textView.firstRect(forCharacterRange: NSRange(location: menu.location, length: 1), actualRange: nil)
        menu.show(below: rect, in: window)
    }

    /// Les touches pendant que le menu est ouvert.
    func slashMenuHandles(_ selector: Selector) -> Bool {
        guard let menu = slash else { return false }
        switch selector {
        case #selector(NSResponder.moveUp(_:)): menu.moveSelection(-1)
        case #selector(NSResponder.moveDown(_:)): menu.moveSelection(1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            if let item = menu.selectedItem { chooseSlashItem(item) } else { closeSlashMenu() }
        case #selector(NSResponder.cancelOperation(_:)): if !revertAddedBlock() { closeSlashMenu() }
        default: return false
        }
        return true
    }

    var recentSlashItems: [String] { AppDefaults.current.stringArray(forKey: "SuperDownSlashRecent") ?? [] }

    func chooseSlashItem(_ item: SlashMenu.Item) {
        guard let menu = slash else { return }
        let caret = textView.selectedRange().location
        let location = menu.location
        closeSlashMenu()
        // Le « /commande » tapé disparaît, puis le choix s'applique à la ligne.
        textView.breakUndoCoalescing()
        apply(Edit([Edit.Change(NSRange(location: location, length: caret - location), "")], caret: location))
        let l = analysis.lines.line(containing: location)
        let lines = analysis.lines
        let empty = lines.contentEnds[l] == lines.starts[l] + analysis.styles[l].prefix
        switch item.action {
        case .block(let type):
            if empty || type == .divider {
                setBlockType(type)
            } else {
                apply(Edit([Edit.Change(NSRange(location: lines.contentEnds[l], length: 0), String(repeating: EditRules.lineEnding(in: analysis), count: 2))],
                           caret: lines.contentEnds[l] + 2 * (EditRules.lineEnding(in: analysis) as NSString).length))
                setBlockType(type)
            }
        case .turnInto(let type): setBlockType(type)
        case .duplicate: duplicateBlock()
        case .delete: deleteBlock()
        case .image: insertImageFromFile()
        case .table: apply(EditRules.insertTable(at: textView.selectedRange().location, in: analysis))
        case .equation: insertBlockEquation()
        case .inlineEquation: insertInlineEquation()
        case .callout: apply(EditRules.insertCallout(at: textView.selectedRange().location, in: analysis))
        case .footnote: apply(Footnotes.insertion(at: textView.selectedRange().location, in: analysis))
        }
        textView.breakUndoCoalescing()
        var recent = recentSlashItems.filter { $0 != item.id }
        if case .block = item.action { recent.insert(item.id, at: 0) }
        AppDefaults.current.set(Array(recent.prefix(3)), forKey: "SuperDownSlashRecent")
    }
}
