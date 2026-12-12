import AppKit
import SuperDownCore

extension SpaceIcons {
    /// Le symbole à dessiner : celui demandé, ou l'icône par défaut s'il n'existe pas (nom inconnu dans `space.json`).
    static func image(named name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: defaultName, accessibilityDescription: nil)
    }
}

/// Une icône de la rangée des Spaces en bas de la barre latérale (issue #11).
public struct SpaceBarItem: Equatable {
    public var id: UUID
    public var name: String
    public var icon: String
    /// Le Space de la fenêtre, en surbrillance.
    public var isCurrent: Bool

    /// Une icône par Space dont le dossier est là (plus celui de la fenêtre), dans l'ordre des Spaces : celui de ⌃⌘1
    /// à ⌃⌘9.
    public static func items(spaces: [Space], current: Space?) -> [SpaceBarItem] {
        shown(spaces, current: current).map {
            SpaceBarItem(id: $0.id, name: $0.name, icon: $0.iconName, isCurrent: $0.id == current?.id)
        }
    }

    /// Les Spaces de la rangée : un Space dont le dossier manque (disque débranché) n'y paraît pas.
    public static func shown(_ spaces: [Space], current: Space?) -> [Space] {
        spaces.filter { $0.id == current?.id || $0.root.available }
    }
}

/// Un bouton-icône SF Symbols, monochrome (suit clair et sombre), avec un fond arrondi quand il est choisi.
final class SpaceIconButton: NSButton {
    private(set) var symbolName = ""
    /// Le Space de ce bouton (rangée du bas) ; `nil` dans le sélecteur d'icône.
    var spaceID: UUID?
    var isCurrent = false {
        didSet {
            contentTintColor = isCurrent ? .labelColor : .secondaryLabelColor
            needsDisplay = true
        }
    }

    init(symbol: String, size: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        isBordered = false
        bezelStyle = .regularSquare
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        contentTintColor = .secondaryLabelColor
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
        setSymbol(symbol)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    func setSymbol(_ name: String) {
        symbolName = name
        image = SpaceIcons.image(named: name)?.withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
    }

    /// Le côté du fond carré (rangée du bas) ; `nil` : le fond suit le bouton (sélecteur d'icône).
    var selectionSide: CGFloat?

    /// Le fond arrondi du bouton choisi.
    var selectionRect: NSRect {
        guard let side = selectionSide else { return bounds.insetBy(dx: 1, dy: 1) }
        return NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
    }

    override func draw(_ dirtyRect: NSRect) {
        if isCurrent {
            NSColor.labelColor.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: selectionRect, xRadius: 6, yRadius: 6).fill()
        }
        super.draw(dirtyRect)
    }
}

/// La rangée en bas de la barre latérale, comme Arc : une icône par Space (celui de la fenêtre en surbrillance, bulle
/// d'aide = son nom) et un « + » à droite. La rangée est centrée dans la barre ; trop de Spaces pour la largeur : elle
/// part de la gauche et défile de côté.
final class SpaceBar: NSView {
    /// Le fond de sélection, carré de 26, garde 7 pt d'air au-dessus et au-dessous.
    static let height: CGFloat = 40
    static let spacing: CGFloat = 8
    private(set) var buttons: [SpaceIconButton] = []
    private(set) var items: [SpaceBarItem] = []
    private let stack = NSStackView()
    /// Le contenu de la zone qui défile : la rangée y est placée à la main (centrée ou à gauche) dans `layout()`.
    private let content = NSView()
    private let scroll = NSScrollView()
    let gear = NSButton()
    var onSelect: ((UUID) -> Void)?
    var onChangeIcon: ((UUID, NSView) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityIdentifier("SpaceBar")
        stack.orientation = .horizontal
        stack.spacing = Self.spacing
        content.addSubview(stack)
        let clip = NSClipView()
        clip.drawsBackground = false
        scroll.contentView = clip
        scroll.documentView = content
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.horizontalScrollElasticity = .allowed
        scroll.verticalScrollElasticity = .none
        scroll.translatesAutoresizingMaskIntoConstraints = false

        gear.isBordered = false
        gear.bezelStyle = .regularSquare
        gear.imagePosition = .imageOnly
        // La roue dentée : son action est posée par la barre latérale (elle ouvre le menu du Space, avec New Space…).
        gear.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: L("Space Settings"))?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
        gear.contentTintColor = .secondaryLabelColor
        gear.toolTip = L("Space Settings")
        gear.setAccessibilityLabel(L("Space Settings"))
        gear.setAccessibilityIdentifier("SpaceBarMenu")
        gear.translatesAutoresizingMaskIntoConstraints = false

        addSubview(scroll)
        addSubview(gear)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.trailingAnchor.constraint(equalTo: gear.leadingAnchor, constant: -4),
            gear.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            gear.centerYAnchor.constraint(equalTo: centerYAnchor),
            gear.widthAnchor.constraint(equalToConstant: 26),
            gear.heightAnchor.constraint(equalToConstant: 26),
            heightAnchor.constraint(equalToConstant: Self.height),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    /// Montre ces icônes ; rien n'est refait si elles n'ont pas changé.
    func update(_ new: [SpaceBarItem]) {
        guard new != items else { return }
        items = new
        for b in buttons { b.removeFromSuperview() }
        buttons = new.map { item in
            let b = SpaceIconButton(symbol: item.icon, size: 26)
            b.spaceID = item.id
            b.selectionSide = 26
            b.isCurrent = item.isCurrent
            b.toolTip = item.name
            b.setAccessibilityLabel(item.name)
            b.setAccessibilityIdentifier("SpaceBarItem")
            b.target = self
            b.action = #selector(spaceClicked(_:))
            let menu = NSMenu()
            let change = NSMenuItem(title: L("Change Icon…"), action: #selector(changeIconClicked(_:)), keyEquivalent: "")
            change.target = self
            change.representedObject = b
            menu.addItem(change)
            b.menu = menu
            stack.addArrangedSubview(b)
            return b
        }
        needsScrollToCurrent = true
        needsLayout = true
    }

    private var needsScrollToCurrent = false

    /// La rangée est centrée dans toute la largeur de la barre quand elle tient (poussée à gauche s'il le faut pour ne
    /// pas passer sous le « + »), sinon elle part de la gauche. Le Space de la fenêtre reste visible quand elle défile.
    override func layout() {
        super.layout()
        let size = stack.fittingSize
        let visible = scroll.contentSize
        let centered = (bounds.width - size.width) / 2 - scroll.frame.minX
        let x = max(0, min(centered, visible.width - size.width)).rounded()
        content.frame = NSRect(x: 0, y: 0, width: max(visible.width, x + size.width), height: visible.height)
        stack.frame = NSRect(x: x, y: ((visible.height - size.height) / 2).rounded(), width: size.width, height: size.height)
        guard needsScrollToCurrent, let b = buttons.first(where: \.isCurrent) else { return }
        needsScrollToCurrent = false
        b.scrollToVisible(b.bounds)
    }

    @objc func spaceClicked(_ sender: SpaceIconButton) {
        if let id = sender.spaceID { onSelect?(id) }
    }

    @objc func changeIconClicked(_ sender: NSMenuItem) {
        guard let b = sender.representedObject as? SpaceIconButton, let id = b.spaceID else { return }
        onChangeIcon?(id, b)
    }
}

/// Le sélecteur d'icône d'un Space : une grille des symboles du catalogue, avec une recherche par nom.
final class SpaceIconPicker: NSViewController, NSSearchFieldDelegate {
    static let columns = 8
    static let cell: CGFloat = 30
    let search = NSSearchField()
    private let grid = FlippedView()
    private(set) var buttons: [SpaceIconButton] = []
    private let current: String
    var onPick: ((String) -> Void)?

    init(current: String) {
        self.current = current
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override func loadView() {
        let width = CGFloat(Self.columns) * Self.cell + 24
        let rows = (SpaceIcons.all.count + Self.columns - 1) / Self.columns
        let root = NSView(frame: NSRect(x: 0, y: 0, width: width, height: CGFloat(rows) * Self.cell + 56))
        root.setAccessibilityIdentifier("SpaceIconPicker")
        search.placeholderString = L("Search Icons")
        search.delegate = self
        search.translatesAutoresizingMaskIntoConstraints = false
        search.setAccessibilityIdentifier("SpaceIconSearch")
        grid.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(search)
        root.addSubview(grid)
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            search.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            search.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            grid.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 10),
            grid.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            grid.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            grid.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
        ])
        view = root
        show(SpaceIcons.all)
    }

    /// La grille ne montre que ces symboles.
    func show(_ names: [String]) {
        for b in buttons { b.removeFromSuperview() }
        buttons = names.enumerated().map { i, name in
            let b = SpaceIconButton(symbol: name, size: Self.cell - 2)
            b.translatesAutoresizingMaskIntoConstraints = true
            b.frame.origin = NSPoint(x: CGFloat(i % Self.columns) * Self.cell + 1, y: CGFloat(i / Self.columns) * Self.cell + 1)
            b.isCurrent = name == current
            b.toolTip = name
            b.setAccessibilityLabel(name)
            b.setAccessibilityIdentifier("SpaceIcon")
            b.target = self
            b.action = #selector(picked(_:))
            grid.addSubview(b)
            return b
        }
    }

    func controlTextDidChange(_ obj: Notification) { show(SpaceIcons.search(search.stringValue)) }

    /// Entrée dans la recherche : le premier symbole trouvé.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)), let first = buttons.first else { return false }
        picked(first)
        return true
    }

    @objc func picked(_ sender: SpaceIconButton) { onPick?(sender.symbolName) }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
