import AppKit
import SuperDownCore
import SuperDownEditor

/// Les liens entrants de la page ouverte (Q143) : la liste, calculée hors du fil principal (`Backlinks.find`, un seul
/// calcul à la fois, `ScanQueue`), et la section « Linked from (n) » qui la montre sous le texte.
///
/// La section est une vue posée **dans la vue de texte**, sous la dernière ligne (comme l'en-tête de la page l'est
/// au-dessus) : elle défile avec le texte, mais n'est pas du texte. Elle n'est donc ni enregistrée, ni sélectionnée
/// avec le texte, ni cherchée par ⌘F, ni imprimée (l'impression dessine une copie de l'éditeur, sans elle). La vue
/// de texte lui garde la place par `bottomAccessoryHeight`.
@MainActor final class BacklinksSection {
    let view = BacklinksView()
    /// La liste montrée.
    private(set) var links: [Backlink] = []
    /// La page dont on montre (ou calcule) les liens entrants, et les dossiers du Space.
    private(set) var target: URL?
    private var roots: [URL] = []
    /// Après un changement de liste : remettre la section en place.
    var onChange: (() -> Void)?
    /// Un clic sur une page de la liste.
    var onOpen: ((Backlink) -> Void)? {
        get { view.onOpen }
        set { view.onOpen = newValue }
    }

    private lazy var queue = ScanQueue<(URL, [Backlink])>(delay: .milliseconds(150), cooldown: 1, make: { [weak self] in
        guard let self, let target = self.target else { return nil }
        let roots = self.roots
        return { shouldStop in Backlinks.find(to: target, roots: roots, shouldStop: shouldStop).map { (target, $0) } }
    }, apply: { [weak self] result in
        guard let self, result.0 == self.target else { return }
        self.show(result.1)
    })

    /// Un calcul est en cours ou attendu (tests).
    var isBusy: Bool { queue.isBusy }
    /// Le nombre de calculs lancés (tests).
    var started: Int { queue.started }

    /// Recalcule les liens entrants de `page` (ouverture de la page, retour de la fenêtre au premier plan). Une autre
    /// page que celle montrée : la liste d'avant disparaît tout de suite. Hors d'un Space, ou un fichier qui n'est
    /// pas une page : rien.
    func reload(page: URL?, roots: [URL]) {
        let page = page.flatMap { Library.isPage($0) && !roots.isEmpty ? $0.standardizedFileURL : nil }
        if page != target {
            queue.cancel()
            target = page
            show([])
        }
        self.roots = roots
        guard page != nil else { return }
        queue.request(immediately: true)
    }

    private func show(_ new: [Backlink]) {
        guard new != links || view.rows.count != new.count else { return }
        links = new
        view.show(new, roots: roots)
        onChange?()
    }
}

/// La section « Linked from (n) » : un titre, puis une ligne par page (son nom, son dossier en gris, l'extrait de la
/// ligne du lien). Cachée quand la liste est vide.
final class BacklinksView: NSView {
    static let topGap: CGFloat = 48
    static let titleHeight: CGFloat = 30
    static let rowHeight: CGFloat = 46
    static let bottomGap: CGFloat = 8

    let title = NSTextField(labelWithString: "")
    private(set) var rows: [BacklinkRow] = []
    var onOpen: ((Backlink) -> Void)?

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = .secondaryLabelColor
        addSubview(title)
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    /// La hauteur voulue (0 sans lien).
    var contentHeight: CGFloat {
        rows.isEmpty ? 0 : Self.topGap + Self.titleHeight + CGFloat(rows.count) * Self.rowHeight + Self.bottomGap
    }

    func show(_ links: [Backlink], roots: [URL]) {
        rows.forEach { $0.removeFromSuperview() }
        rows = links.map { link in
            let row = BacklinkRow(link: link, folder: Self.folder(of: link.page, roots: roots))
            row.onClick = { [weak self] in self?.onOpen?(link) }
            addSubview(row)
            return row
        }
        title.stringValue = String(format: L("Linked from (%d)"), links.count)
        setAccessibilityLabel(title.stringValue)
        isHidden = links.isEmpty
        needsLayout = true
        needsDisplay = true
    }

    /// Le dossier d'une page dans son Space (`""` à la racine).
    static func folder(of page: URL, roots: [URL]) -> String {
        let folder = page.deletingLastPathComponent()
        for root in roots {
            if let rel = SpaceConfig.relativePath(of: folder, root: root) { return rel }
        }
        return ""
    }

    override func layout() {
        super.layout()
        title.frame = NSRect(x: 0, y: Self.topGap + 6, width: bounds.width, height: 18)
        for (i, row) in rows.enumerated() {
            row.frame = NSRect(x: -8, y: Self.topGap + Self.titleHeight + CGFloat(i) * Self.rowHeight,
                               width: bounds.width + 16, height: Self.rowHeight)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // Un trait fin sépare la section du texte.
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: Self.topGap - 1, width: bounds.width, height: 1).fill()
    }
}

/// Une page de la liste : un clic l'ouvre à la ligne du lien.
final class BacklinkRow: NSView {
    let link: Backlink
    let name = NSTextField(labelWithString: "")
    let folder = NSTextField(labelWithString: "")
    let excerpt = NSTextField(labelWithString: "")
    var onClick: (() -> Void)?
    private var hovering = false { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    init(link: Backlink, folder folderName: String) {
        self.link = link
        super.init(frame: .zero)
        name.stringValue = link.page.deletingPathExtension().lastPathComponent
        name.font = .systemFont(ofSize: 13, weight: .medium)
        name.textColor = .labelColor
        folder.stringValue = folderName
        folder.font = .systemFont(ofSize: 11)
        folder.textColor = .tertiaryLabelColor
        excerpt.stringValue = link.excerpt
        excerpt.font = .systemFont(ofSize: 12)
        excerpt.textColor = .secondaryLabelColor
        for f in [name, folder, excerpt] {
            f.lineBreakMode = .byTruncatingTail
            f.maximumNumberOfLines = 1
            f.cell?.usesSingleLineMode = true
            addSubview(f)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(name.stringValue + (folderName.isEmpty ? "" : ", " + folderName) + ": " + link.excerpt)
        toolTip = link.page.path
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override func layout() {
        super.layout()
        let inner = bounds.insetBy(dx: 8, dy: 0)
        // Mesuré par la cellule : `intrinsicContentSize` d'un champ tronqué sur une ligne est trop court (noms coupés).
        let nameWidth = min(ceil(name.cell?.cellSize.width ?? 0), inner.width * 0.6)
        name.frame = NSRect(x: inner.minX, y: 5, width: nameWidth, height: 18)
        folder.frame = NSRect(x: inner.minX + nameWidth + 8, y: 7, width: max(0, inner.maxX - nameWidth - 8 - inner.minX), height: 16)
        excerpt.frame = NSRect(x: inner.minX, y: 24, width: inner.width, height: 17)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard hovering else { return }
        NSColor.labelColor.withAlphaComponent(0.06).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 2), xRadius: 6, yRadius: 6).fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func cursorUpdate(with event: NSEvent) { NSCursor.pointingHand.set() }
    // Le clic ne doit pas atteindre la vue de texte (pas de sélection, pas de curseur posé).
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { activate() }
    }
    override func accessibilityPerformPress() -> Bool {
        activate()
        return true
    }

    /// Ouvre la page (clic, ou VoiceOver).
    func activate() { onClick?() }
}
