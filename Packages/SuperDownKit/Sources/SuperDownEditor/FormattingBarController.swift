import AppKit
import SuperDownCore

/// Le réglage de la barre de mise en forme (Q152, 4/11) : montrée ou cachée (View › Show Formatting Bar), pour toutes
/// les fenêtres, retenu d'un lancement à l'autre. **Montrée d'office**, comme dans Notion (en question pour le
/// propriétaire).
public final class FormattingBarSettings {
    public static let shared = FormattingBarSettings(defaults: AppDefaults.current)
    /// Posté (objet : les réglages) quand il change.
    public static let changed = Notification.Name("SuperDownFormattingBarSettingsChanged")
    static let shownKey = "showFormattingBar"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults) { self.defaults = defaults }

    public var isShown: Bool {
        get { defaults.object(forKey: Self.shownKey) as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: Self.shownKey)
            NotificationCenter.default.post(name: Self.changed, object: self)
        }
    }
}

/// Un bouton de la barre : la mise en forme, son icône, son nom et la commande de toujours qu'il appelle.
public enum FormattingBarButton: Int, CaseIterable, Sendable {
    case bold, italic, underline, strikethrough, code, highlight, link

    /// Le style en ligne du bouton (`nil` : le lien, enfoncé selon `FormattingBar.hasLink`).
    var style: InlineStyle? {
        switch self {
        case .bold: .strong
        case .italic: .emphasis
        case .underline: .underline
        case .strikethrough: .strike
        case .code: .code
        case .highlight: .highlight
        case .link: nil
        }
    }

    var symbol: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .strikethrough: "strikethrough"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .highlight: "highlighter"
        case .link: "link"
        }
    }

    /// Le raccourci du menu Format, montré dans la bulle d'aide.
    var shortcut: String {
        switch self {
        case .bold: "⌘B"
        case .italic: "⌘I"
        case .underline: "⌘U"
        case .strikethrough: "⇧⌘S"
        case .code: "⌘E"
        case .highlight: "⇧⌘H"
        case .link: "⌘K"
        }
    }

    /// La commande du menu Format (la même méthode de la zone de texte).
    var action: Selector {
        switch self {
        case .bold: #selector(MarkdownTextView.toggleBoldMarkdown(_:))
        case .italic: #selector(MarkdownTextView.toggleItalicMarkdown(_:))
        case .underline: #selector(MarkdownTextView.toggleUnderlineMarkdown(_:))
        case .strikethrough: #selector(MarkdownTextView.toggleStrikethroughMarkdown(_:))
        case .code: #selector(MarkdownTextView.toggleCodeMarkdown(_:))
        case .highlight: #selector(MarkdownTextView.toggleHighlightMarkdown(_:))
        case .link: #selector(MarkdownTextView.editLinkMarkdown(_:))
        }
    }

    @MainActor func title(_ c: EditorController) -> String {
        switch self {
        case .bold: c.localized("Bold")
        case .italic: c.localized("Italic")
        case .underline: c.localized("Underline")
        case .strikethrough: c.localized("Strikethrough")
        case .code: c.localized("Inline code")
        case .highlight: c.localized("Highlight")
        case .link: c.localized("Link")
        }
    }
}

/// La barre de mise en forme sur la sélection (Q152, 4/11), comme celle de Notion : une sélection non vide (souris ou
/// ⇧+flèches), après une courte pause (`delay`, rien pendant un glisser), fait paraître au-dessus d'elle (dessous s'il
/// n'y a pas la place) une petite barre : gras, italique, souligné, barré, code, surlignage, lien et « Turn into ».
/// Chaque bouton appelle la commande du menu Format (`FormattingBarButton.action`, `EditorController.setBlockType`) :
/// aucun autre chemin d'écriture. Elle part à la frappe, quand la sélection se vide, à Échap, quand la zone de texte
/// perd la main et quand la sélection sort de la vue.
///
/// Jamais en mode brut, dans un fichier de code ou un `.txt`, dans une page en lecture seule, ni sur une sélection qui
/// touche un bloc de code, une équation, une image seule ou l'en-tête (`FormattingBar.allows`).
///
/// **Coût** : sans sélection, un seul test de longueur par changement de sélection ; la vue n'est créée qu'à la
/// première apparition ; les observateurs du défilement n'existent que pendant qu'elle est montrée.
public final class FormattingBarController: NSObject {
    public enum Placement: Sendable { case above, below, pinned }

    public let editor: EditorController
    private let settings: FormattingBarSettings
    /// La barre, créée à sa première apparition. Dans la vue de défilement, au-dessus de la page (comme la liste du
    /// plan) : elle ne défile pas avec le texte, elle est replacée à chaque défilement.
    public private(set) var bar: FormattingBarView?
    /// Où elle est par rapport à la sélection (`pinned` : la sélection prend toute la vue, elle reste en haut).
    public private(set) var placement: Placement = .above
    /// Le cadre de la barre dans la zone de texte (là où sont la sélection et la page visible).
    public private(set) var frameInTextView = NSRect.zero
    /// Le bouton de la souris est enfoncé (glisser en cours) : les tests le remplacent.
    public var isMouseDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }

    /// La pause avant l'apparition.
    public static let delay: TimeInterval = 0.25
    static let gap: CGFloat = 6
    static let margin: CGFloat = 8

    private var timer: Timer?
    private var observers: [any NSObjectProtocol] = []
    /// Un bouton de la barre agit : la modification qu'il fait ne la ferme pas.
    private var performing = false

    public var isPending: Bool { timer != nil }
    public var isVisible: Bool { bar.map { !$0.isHidden && $0.superview != nil } ?? false }

    public init(editor: EditorController, settings: FormattingBarSettings = .shared) {
        self.editor = editor
        self.settings = settings
        super.init()
        editor.formattingBar = self
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged(_:)), name: FormattingBarSettings.changed,
                                               object: settings)
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
        for o in observers { NotificationCenter.default.removeObserver(o) }
        timer?.invalidate()
        bar?.removeFromSuperview()
    }

    @objc private func settingsChanged(_ note: Notification) {
        guard !settings.isShown else { return }
        dismiss()
        bar?.removeFromSuperview()
        bar = nil
    }

    // MARK: Apparition et disparition

    /// La sélection a changé (appelé par l'éditeur), ou le mode brut, ou le genre du document.
    func selectionChanged() {
        // L'effet d'un bouton : `perform` remet la barre à jour une fois la modification finie.
        guard settings.isShown, !performing else { return }
        let r = editor.textView.selectedRange()
        guard r.length > 0, allows(r) else {
            dismiss()
            return
        }
        if isVisible {
            // ⇧+flèche, ou l'effet d'un bouton : la barre suit tout de suite.
            update()
        } else {
            schedule()
        }
    }

    /// Le texte a changé : la frappe la ferme (pas l'effet d'un de ses boutons).
    func textChanged() {
        guard !performing, isVisible || isPending else { return }
        dismiss()
    }

    /// Échap : ferme la barre (et rien d'autre). `false` si elle n'était pas montrée.
    func handles(_ selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        timer?.invalidate()
        timer = nil
        guard isVisible else { return false }
        dismiss()
        return true
    }

    /// Ferme la barre et oublie l'apparition prévue.
    public func dismiss() {
        timer?.invalidate()
        timer = nil
        bar?.isHidden = true
        stopObserving()
    }

    /// Montre tout de suite la barre prévue (les tests ; l'app attend la minuterie).
    public func flush() {
        guard timer != nil else { return }
        fire()
    }

    private func allows(_ r: NSRange) -> Bool {
        let tv = editor.textView
        let a = editor.analysis
        return editor.documentKind.isMarkdown && !editor.isRaw && tv.isEditable && tv.selectedRanges.count == 1
            && !tv.hasMarkedText() && a.lines.length == (tv.string as NSString).length && FormattingBar.allows(r, in: a)
    }

    private func schedule() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Self.delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.fire() }
        }
    }

    private func fire() {
        timer?.invalidate()
        timer = nil
        let r = editor.textView.selectedRange()
        guard settings.isShown, r.length > 0, allows(r) else { return }
        if isMouseDown() {
            schedule()
            return
        }
        show()
    }

    private func show() {
        let scroll = editor.scrollView
        let v = bar ?? FormattingBarView(controller: self)
        bar = v
        if scroll.subviews.last !== v { scroll.addSubview(v, positioned: .above, relativeTo: nil) }
        v.isHidden = false
        startObserving()
        update()
    }

    private func startObserving() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let clip = editor.scrollView.contentView
        clip.postsBoundsChangedNotifications = true
        editor.textView.postsFrameChangedNotifications = true
        observers = [
            center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            },
            center.addObserver(forName: NSView.frameDidChangeNotification, object: editor.textView, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            },
        ]
    }

    private func stopObserving() {
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
    }

    // MARK: Place et état

    /// Remet la barre à sa place et ses boutons dans l'état de la sélection ; la ferme si la sélection est sortie de
    /// la vue.
    private func update() {
        guard let bar, !bar.isHidden else { return }
        let tv = editor.textView
        let r = tv.selectedRange()
        let rects = editor.segmentRects(r).filter { $0.height > 0 }
        let visible = tv.visibleRect
        guard r.length > 0, let first = rects.first,
              case let all = rects.dropFirst().reduce(first, { $0.union($1) }), all.intersects(visible) else {
            dismiss()
            return
        }
        updateStates(r)
        let size = bar.fittingSize
        // Centrée sur la partie sélectionnée de la première ligne.
        let firstLine = rects.filter { abs($0.minY - first.minY) < 1 }.reduce(first) { $0.union($1) }
        var x = (firstLine.midX - size.width / 2).rounded()
        x = min(max(x, visible.minX + Self.margin), max(visible.minX + Self.margin, visible.maxX - Self.margin - size.width))
        let above = all.minY - Self.gap - size.height
        let below = all.maxY + Self.gap
        let y: CGFloat
        if above >= visible.minY + Self.margin / 2 {
            placement = .above
            y = above
        } else if below + size.height <= visible.maxY - Self.margin / 2 {
            placement = .below
            y = below
        } else {
            placement = .pinned
            y = visible.minY + Self.margin
        }
        // Calculée dans la zone de texte (la page visible, la sélection), posée dans la vue de défilement.
        frameInTextView = NSRect(x: x, y: y.rounded(), width: size.width, height: size.height)
        bar.frame = editor.scrollView.convert(frameInTextView, from: tv)
    }

    private func updateStates(_ r: NSRange) {
        guard let bar else { return }
        let a = editor.analysis
        for b in bar.buttons {
            guard let kind = FormattingBarButton(rawValue: b.tag) else { continue }
            let on = kind.style.map { FormattingBar.isActive($0, selection: r, in: a) } ?? FormattingBar.hasLink(selection: r, in: a)
            b.state = on ? .on : .off
            b.contentTintColor = on ? .controlAccentColor : nil
        }
        bar.showBlockType(FormattingBar.blockType(at: r.location, in: a))
    }

    // MARK: Actions

    @objc func buttonPressed(_ sender: NSButton) {
        guard let kind = FormattingBarButton(rawValue: sender.tag) else { return }
        if kind == .link {
            // La bulle de ⌘K prend la place de la barre.
            dismiss()
            editor.textView.editLinkMarkdown(sender)
            return
        }
        perform { _ = self.editor.textView.perform(kind.action, with: sender) }
    }

    @objc func turnInto(_ sender: NSPopUpButton) {
        let i = sender.indexOfSelectedItem - 1
        guard FormattingBar.turnIntoTypes.indices.contains(i) else { return }
        perform { self.editor.setBlockType(FormattingBar.turnIntoTypes[i]) }
    }

    private func perform(_ body: () -> Void) {
        performing = true
        defer { performing = false }
        body()
        let r = editor.textView.selectedRange()
        if isVisible, r.length > 0, allows(r) { update() } else { dismiss() }
    }
}

/// La barre elle-même : un fond flouté du système aux coins arrondis, les boutons, un trait, le menu « Turn into ».
/// Pour VoiceOver, une barre d'outils « Formatting » dont les boutons portent le nom de la mise en forme.
public final class FormattingBarView: NSView {
    weak var controller: FormattingBarController?
    public private(set) var buttons: [NSButton] = []
    public let turnInto = NSPopUpButton(frame: .zero, pullsDown: true)
    private let effect = NSVisualEffectView()
    /// Un voile sur le flou : la barre reste lisible au-dessus d'un texte chargé.
    private let tint = BarTintView()
    private let stack = NSStackView()
    private var titles: [BlockType: String] = [:]

    init(controller: FormattingBarController) {
        self.controller = controller
        super.init(frame: .zero)
        let editor = controller.editor
        wantsLayer = true
        layer?.shadowOpacity = 0.16
        layer?.shadowRadius = 8
        layer?.shadowOffset = NSSize(width: 0, height: -2)
        effect.material = .popover
        effect.blendingMode = .withinWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 8
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effect)
        tint.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(tint)

        for kind in FormattingBarButton.allCases {
            let title = kind.title(editor)
            let image = NSImage(systemSymbolName: kind.symbol, accessibilityDescription: title) ?? NSImage()
            let b = NSButton(image: image, target: controller, action: #selector(FormattingBarController.buttonPressed(_:)))
            b.tag = kind.rawValue
            b.setButtonType(.pushOnPushOff)
            b.bezelStyle = .accessoryBarAction
            // Le fond seulement au survol, ou enfoncé (`state` à `.on`) : sinon chaque bouton paraissait enfoncé.
            b.showsBorderOnlyWhileMouseInside = true
            b.imagePosition = .imageOnly
            b.imageScaling = .scaleProportionallyDown
            b.toolTip = "\(title) (\(kind.shortcut))"
            b.setAccessibilityLabel(title)
            // Un clic ne prend pas la main à la zone de texte (sinon la sélection perdrait la barre).
            b.refusesFirstResponder = true
            b.translatesAutoresizingMaskIntoConstraints = false
            b.widthAnchor.constraint(equalToConstant: 28).isActive = true
            buttons.append(b)
        }

        let names: [BlockType: String] = [.text: editor.localized("Text"), .heading1: editor.localized("Heading 1"),
            .heading2: editor.localized("Heading 2"), .heading3: editor.localized("Heading 3"),
            .bulleted: editor.localized("Bulleted list"), .numbered: editor.localized("Numbered list"),
            .todo: editor.localized("To-do list"), .quote: editor.localized("Quote"),
            // Montrés en titre seulement (pas proposés) : le bloc de la sélection en est un.
            .heading4: editor.localized("Heading 4"), .heading5: editor.localized("Heading 5"),
            .heading6: editor.localized("Heading 6"), .toggle: editor.localized("Toggle List")]
        titles = names
        // Par le menu : `addItem(withTitle:)` retire l'article qui a déjà ce titre (le titre « Text » et le choix
        // « Text » n'en faisaient plus qu'un).
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: names[.text] ?? "", action: nil, keyEquivalent: ""))
        for t in FormattingBar.turnIntoTypes { menu.addItem(NSMenuItem(title: names[t] ?? "", action: nil, keyEquivalent: "")) }
        turnInto.menu = menu
        turnInto.bezelStyle = .accessoryBarAction
        turnInto.controlSize = .small
        turnInto.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        turnInto.target = controller
        turnInto.action = #selector(FormattingBarController.turnInto(_:))
        turnInto.toolTip = editor.localized("Turn into")
        turnInto.setAccessibilityLabel(editor.localized("Turn into"))
        turnInto.refusesFirstResponder = true

        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 18).isActive = true

        stack.orientation = .horizontal
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 5, bottom: 4, right: 5)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for v in [turnInto as NSView, line] + buttons { stack.addArrangedSubview(v) }
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            effect.leadingAnchor.constraint(equalTo: leadingAnchor), effect.trailingAnchor.constraint(equalTo: trailingAnchor),
            effect.topAnchor.constraint(equalTo: topAnchor), effect.bottomAnchor.constraint(equalTo: bottomAnchor),
            tint.leadingAnchor.constraint(equalTo: effect.leadingAnchor), tint.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            tint.topAnchor.constraint(equalTo: effect.topAnchor), tint.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor), stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            stack.topAnchor.constraint(equalTo: effect.topAnchor), stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel(editor.localized("Formatting"))
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Placée à la main dans la zone de texte : le cadre n'est jamais redimensionné par ses contraintes.
    public override var translatesAutoresizingMaskIntoConstraints: Bool {
        get { true }
        set {}
    }

    /// Le titre du menu « Turn into » : le type du bloc de la sélection, coché dans la liste.
    func showBlockType(_ type: BlockType) {
        let name = titles[type] ?? titles[.text] ?? ""
        turnInto.item(at: 0)?.title = name
        for (i, t) in FormattingBar.turnIntoTypes.enumerated() {
            turnInto.item(at: i + 1)?.state = t == type ? .on : .off
        }
    }

    public override func layout() {
        super.layout()
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 8, cornerHeight: 8, transform: nil)
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            effect.layer?.borderColor = NSColor.separatorColor.cgColor
            layer?.shadowColor = NSColor.black.cgColor
        }
    }

    /// Le curseur flèche sur la barre (pas le curseur texte de la page dessous).
    public override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }
}

/// Le voile de la barre, dessiné par `draw(_:)` : le fond de la page à 94 %, qui suit le clair et le sombre. Le flou du
/// système ne se dessine pas dans un rendu hors écran ; le voile garde la barre lisible au-dessus d'un texte chargé.
final class BarTintView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        EditorTheme.pageBackground.withAlphaComponent(0.94).setFill()
        dirtyRect.fill()
    }
}
