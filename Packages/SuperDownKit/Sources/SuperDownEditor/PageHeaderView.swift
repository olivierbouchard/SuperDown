import AppKit
import SuperDownCore

private func localized(_ key: String) -> String { NSLocalizedString(key, bundle: .module, comment: "") }

/// L'en-tête d'une page, comme sur Notion : l'image de **couverture** en haut (largeur de la page, hauteur fixe,
/// image recadrée), l'**icône** (un emoji en grand) au-dessus du texte, et au survol de la bande du haut les boutons
/// **Add icon** et **Add cover** (sur une icône ou une couverture existante : **Change icon** / **Remove icon** par
/// un clic sur l'icône, **Change cover** / **Remove cover** au survol de la couverture). Tout s'écrit dans l'en-tête
/// YAML du fichier (`EditorController.setPageIcon` et suivants) : un seul pas d'annulation par geste.
///
/// La vue vit dans la zone de texte, au-dessus du texte (elle défile avec lui) ; la page lui laisse sa place avec
/// `EditorController.textView.verticalInset` (`textY` : où commence le texte ; le titre du fichier n'est plus dans la
/// page, seulement dans la barre du haut, décision du propriétaire du 2026-11-10). Elle ne reçoit aucun clic ailleurs que
/// sur ses boutons.
public final class PageHeaderView: NSView {
    public static let coverHeight: CGFloat = 200
    /// Côté de la case de l'icône (emoji de 52 pt).
    public static let iconBox: CGFloat = 64
    /// Sans icône ni couverture : une bande vide de 32 pt au-dessus du texte, où « Add icon » et « Add cover » paraissent
    /// au survol (Q68).
    public static let bandHeight: CGFloat = 32
    /// Le haut de la case de l'icône, sans couverture.
    public static let iconTop: CGFloat = 12
    /// Hauteur de la rangée de boutons, et son écart au texte.
    static let rowHeight: CGFloat = 24
    static let rowGap: CGFloat = 28

    private unowned let editor: EditorController
    let coverView = PageCoverView()
    let iconButton = NSButton()
    let addIconButton = PageHeaderButton(title: localized("Add icon"), symbol: "face.smiling")
    let addCoverButton = PageHeaderButton(title: localized("Add cover"), symbol: "photo")
    let changeCoverButton = PageHeaderButton(title: localized("Change cover"), symbol: nil)
    let removeCoverButton = PageHeaderButton(title: localized("Remove cover"), symbol: nil)
    private var emojiPopover: NSPopover?
    private var hovering = false
    private var tracking: NSTrackingArea?

    /// Où commence le texte (par rapport au haut de la zone de texte).
    public private(set) var textY: CGFloat = PageHeaderView.bandHeight
    /// L'icône et la couverture montrées (rien en mode brut : l'en-tête se voit tel quel).
    public private(set) var icon: String?
    public private(set) var hasCover = false
    /// `textY` a changé : la page doit refaire sa mise en page.
    public var onMetricsChange: (() -> Void)?

    public init(editor: EditorController) {
        self.editor = editor
        super.init(frame: .zero)
        setAccessibilityElement(false)
        addSubview(coverView)
        for button in [changeCoverButton, removeCoverButton] { addSubview(button) }
        iconButton.isBordered = false
        iconButton.target = self
        iconButton.action = #selector(showIconMenu(_:))
        iconButton.setAccessibilityLabel(localized("Page icon"))
        iconButton.setAccessibilityIdentifier("PageIcon")
        addSubview(iconButton)
        for button in [addIconButton, addCoverButton] { addSubview(button) }
        let actions: [(PageHeaderButton, Selector, String)] = [
            (addIconButton, #selector(chooseIcon(_:)), "AddIcon"), (addCoverButton, #selector(chooseCover(_:)), "AddCover"),
            (changeCoverButton, #selector(chooseCover(_:)), "ChangeCover"), (removeCoverButton, #selector(removeCover(_:)), "RemoveCover"),
        ]
        for (button, action, id) in actions {
            button.target = self
            button.action = action
            button.setAccessibilityIdentifier(id)
        }
        coverView.setAccessibilityLabel(localized("Page cover"))
        refresh()
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    public override var isFlipped: Bool { true }

    public override func accessibilityChildren() -> [Any]? {
        [iconButton, addIconButton, addCoverButton, changeCoverButton, removeCoverButton, coverView].filter { !$0.isHidden }
    }

    // MARK: État

    /// Relit l'icône et la couverture de l'éditeur : montre ou retire l'image, l'emoji et les boutons, et recalcule la
    /// place du texte.
    public func refresh() {
        let raw = editor.isRaw
        icon = raw ? nil : editor.pageIcon
        let location = raw ? nil : editor.pageCoverLocation
        hasCover = !raw && editor.pageCover != nil
        isHidden = raw
        coverView.isHidden = !hasCover
        coverView.set(location: hasCover ? location : nil)
        let title = icon.map { NSAttributedString(string: $0, attributes: [.font: NSFont.systemFont(ofSize: 52)]) }
        iconButton.attributedTitle = title ?? NSAttributedString()
        iconButton.setAccessibilityValue(icon)
        iconButton.isHidden = icon == nil
        addIconButton.isHidden = icon != nil
        addCoverButton.isHidden = hasCover
        changeCoverButton.isHidden = !hasCover
        removeCoverButton.isHidden = !hasCover
        let y = Self.textY(hasIcon: icon != nil, hasCover: hasCover)
        let moved = y != textY
        textY = y
        updateButtonVisibility()
        needsLayout = true
        if moved { onMetricsChange?() }
    }

    /// Où commence le texte : sous la bande de 32 pt sans rien ; sous l'icône et la rangée de boutons ; sous la
    /// couverture de 200 pt, avec l'icône qui la chevauche d'un demi-côté.
    static func textY(hasIcon: Bool, hasCover: Bool) -> CGFloat {
        switch (hasIcon, hasCover) {
        case (false, false): return bandHeight
        case (true, false): return iconTop + iconBox + rowGap
        case (false, true): return coverHeight + 36
        case (true, true): return coverHeight - iconBox / 2 + iconBox + rowGap
        }
    }

    /// Les boutons visibles quand on survole l'en-tête (`Add icon`, `Add cover`) ou la couverture.
    public var visibleButtonTitles: [String] {
        [addIconButton, addCoverButton, changeCoverButton, removeCoverButton].filter { !$0.isHidden }.map(\.title)
    }

    // MARK: Disposition

    /// `inset` : la marge à gauche du texte ; `width` : la largeur de la zone de texte.
    public func layoutHeader(inset: CGFloat, width: CGFloat) {
        frame = NSRect(x: 0, y: 0, width: width, height: textY)
        coverView.frame = NSRect(x: 0, y: 0, width: width, height: Self.coverHeight)
        let x = inset + 2
        let iconY = hasCover ? Self.coverHeight - Self.iconBox / 2 : Self.iconTop
        iconButton.frame = NSRect(x: x, y: iconY, width: Self.iconBox, height: Self.iconBox)
        var cursor = x
        for button in [addIconButton, addCoverButton] where !button.isHidden {
            let size = button.fittingSize
            button.frame = NSRect(x: cursor, y: textY - Self.rowGap, width: size.width, height: Self.rowHeight)
            cursor += size.width + 6
        }
        var right = max(width - inset, 120)
        for button in [removeCoverButton, changeCoverButton] where !button.isHidden {
            let size = button.fittingSize
            right -= size.width
            button.frame = NSRect(x: right, y: Self.coverHeight - Self.rowHeight - 10, width: size.width, height: Self.rowHeight)
            right -= 6
        }
    }

    // MARK: Survol

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    public override func mouseEntered(with event: NSEvent) { setHovering(true) }
    public override func mouseExited(with event: NSEvent) { setHovering(false) }

    private func setHovering(_ value: Bool) {
        hovering = value
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            updateButtonVisibility(animated: true)
        }
    }

    /// Les boutons sont toujours là (l'accessibilité les voit, le banc les presse) mais invisibles tant que le
    /// pointeur n'est pas sur l'en-tête.
    private func updateButtonVisibility(animated: Bool = false) {
        let alpha: CGFloat = hovering ? 1 : 0
        for button in [addIconButton, addCoverButton, changeCoverButton, removeCoverButton] {
            if animated { button.animator().alphaValue = alpha } else { button.alphaValue = alpha }
        }
    }

    /// Un clic ne va qu'aux boutons visibles ; le reste de l'en-tête laisse passer vers le texte.
    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let hit = super.hitTest(point), hit !== self, hit !== coverView, !(hit.superview === coverView) else { return nil }
        if hit is PageHeaderButton, !hovering { return nil }
        return hit
    }

    // MARK: Gestes

    /// Un clic sur l'icône : Change icon, Remove icon.
    func iconMenu() -> NSMenu {
        let menu = NSMenu()
        let change = NSMenuItem(title: localized("Change icon"), action: #selector(chooseIcon(_:)), keyEquivalent: "")
        let remove = NSMenuItem(title: localized("Remove icon"), action: #selector(removeIcon(_:)), keyEquivalent: "")
        for item in [change, remove] {
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    @objc private func showIconMenu(_ sender: Any?) {
        iconMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: iconButton.bounds.height + 4), in: iconButton)
    }

    @objc func chooseIcon(_ sender: Any?) { showEmojiPicker() }
    @objc func removeIcon(_ sender: Any?) { editor.removePageIcon() }
    @objc func chooseCover(_ sender: Any?) { editor.chooseCover() }
    @objc func removeCover(_ sender: Any?) { editor.removePageCover() }

    // MARK: Choisir un emoji

    /// Le premier emoji d'un texte tapé, collé ou posé par la palette de macOS, ou `nil`.
    static func firstEmoji(in text: String) -> String? {
        text.first { ch in
            guard let first = ch.unicodeScalars.first else { return false }
            return first.properties.isEmojiPresentation || (first.properties.isEmoji && first.value > 0x238C)
                || (first.properties.isEmoji && ch.unicodeScalars.contains { $0.value == 0xFE0F })
        }.map(String.init)
    }

    /// Une petite fenêtre avec un champ où la palette d'emoji de macOS (`orderFrontCharacterPalette`) dépose l'emoji
    /// choisi (on peut aussi en taper ou en coller un) : le premier emoji reçu devient l'icône.
    func showEmojiPicker() {
        emojiPopover?.close()
        let picker = EmojiPickerViewController { [weak self] emoji in
            self?.emojiPopover?.close()
            self?.emojiPopover = nil
            self?.editor.setPageIcon(emoji)
        } onCancel: { [weak self] in
            self?.emojiPopover?.close()
            self?.emojiPopover = nil
        }
        let popover = NSPopover()
        // Reste ouverte quand la palette (une autre fenêtre) prend le focus ; se ferme par Échap, un choix ou Retour.
        popover.behavior = .applicationDefined
        popover.contentViewController = picker
        emojiPopover = popover
        let anchor: NSView = icon != nil ? iconButton : (addIconButton.isHidden ? self : addIconButton)
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        picker.view.window?.makeKey()
        picker.view.window?.makeFirstResponder(picker.field)
        NSApp.orderFrontCharacterPalette(nil)
    }
}

/// Le contenu de la fenêtre de choix d'emoji : un champ de texte et des suggestions rapides.
final class EmojiPickerViewController: NSViewController, NSTextFieldDelegate {
    static let quickEmojis = ["⭐️", "🚀", "📝", "💡", "🎯", "🎨"]
    let field = NSTextField()
    private let onPick: (String) -> Void
    private let onCancel: () -> Void

    init(onPick: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.onPick = onPick
        self.onCancel = onCancel
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override func loadView() {
        field.placeholderString = localized("Pick an emoji")
        field.font = .systemFont(ofSize: 20)
        field.alignment = .center
        field.delegate = self
        field.setAccessibilityLabel(localized("Emoji"))
        field.setAccessibilityIdentifier("EmojiField")
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 84))
        field.frame = NSRect(x: 12, y: 44, width: 196, height: 28)
        root.addSubview(field)

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.distribution = .fillEqually
        stack.frame = NSRect(x: 12, y: 10, width: 196, height: 28)
        for emoji in Self.quickEmojis {
            let button = NSButton(title: emoji, target: self, action: #selector(quickPick(_:)))
            button.isBordered = false
            button.font = .systemFont(ofSize: 18)
            button.setAccessibilityTitle(emoji)
            button.setAccessibilityLabel(emoji)
            button.setAccessibilityIdentifier("QuickEmoji-\(emoji)")
            stack.addArrangedSubview(button)
        }
        root.addSubview(stack)
        view = root
    }

    @objc private func quickPick(_ sender: NSButton) {
        onPick(sender.title)
    }

    func controlTextDidChange(_ obj: Notification) {
        if let emoji = PageHeaderView.firstEmoji(in: field.stringValue) { onPick(emoji) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            onCancel()
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            if let emoji = PageHeaderView.firstEmoji(in: field.stringValue) { onPick(emoji) } else { onCancel() }
            return true
        }
        return false
    }
}

/// Un petit bouton arrondi de l'en-tête (« Add icon », « Add cover »…), lisible sur la page comme sur une couverture,
/// en clair comme en sombre.
final class PageHeaderButton: NSButton {
    convenience init(title: String, symbol: String?) {
        self.init(frame: .zero)
        self.title = title
        setAccessibilityTitle(title)
        setAccessibilityLabel(title)
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) }
        imagePosition = symbol == nil ? .noImage : .imageLeading
        isBordered = false
        bezelStyle = .inline
        font = .systemFont(ofSize: 12)
        contentTintColor = .secondaryLabelColor
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 0.5
        setButtonType(.momentaryPushIn)
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    override var fittingSize: NSSize {
        let base = super.fittingSize
        return NSSize(width: base.width + 14, height: PageHeaderView.rowHeight)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// L'image de couverture : recadrée pour remplir la largeur de la page sur une hauteur fixe. Chargée comme les images
/// de la page (`ImageStore` : taille lue dans l'en-tête du fichier, décodage en arrière-plan, réduit à la taille de
/// l'écran, IOSurface purgeable que macOS peut reprendre) : une photo de 12 Mpx ne coûte que ce qu'elle montre.
final class PageCoverView: NSView {
    private(set) var bitmap: Bitmap?
    /// Le côté le plus long (pixels) de l'image montrée.
    private var bitmapSide = 0
    private var location: ImageLocation?
    /// Le cache d'images (le commun ; un à part dans les tests, qui tournent en parallèle).
    var store = ImageStore.shared

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.masksToBounds = true
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    func set(location new: ImageLocation?) {
        guard new != location else { return }
        location = new
        show(nil)
        reload()
    }

    override func updateLayer() {
        guard let layer else { return }
        layer.contents = bitmap?.surface
        layer.contentsGravity = .resizeAspectFill
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        }
    }

    override func layout() {
        super.layout()
        reload()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    /// Hors de la fenêtre (page fermée) : l'image redevient volatile ; elle revient à la prochaine mise en page.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { show(nil) } else { reload() }
    }

    /// Côté le plus long de l'image à préparer : assez pour remplir la couverture (sans en dépasser la taille), par
    /// pas de 64 pixels pour qu'un léger changement de largeur ne la redécode pas.
    func maxPixel(for natural: CGSize?) -> Int {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        guard let natural, natural.width > 0, natural.height > 0 else {
            return max(64, Int((bounds.width * scale / 64).rounded(.up)) * 64)
        }
        let fill = max(bounds.width / natural.width, bounds.height / natural.height)
        let side = max(natural.width, natural.height) * fill * scale
        return max(64, Int((side / 64).rounded(.up)) * 64)
    }

    /// Montre l'image du cache, ou la prépare en arrière-plan.
    func reload() {
        guard let location, bounds.width > 1, window != nil else { return }
        var natural: CGSize?
        switch store.info(for: location) {
        case .size(let size): natural = size
        case .missing:
            show(nil)
            return
        case .unknown: break
        }
        let side = maxPixel(for: natural)
        if let ready = store.bitmap(location, maxPixel: side) {
            show(ready)
            bitmapSide = side
            return
        }
        // La couverture rétrécit (la barre de défilement paraît, la fenêtre se resserre) : l'image déjà prête, plus
        // grande, suffit (réduite à l'affichage). La décoder de nouveau, plus petite, gardait les deux en mémoire (+9 Mo
        // au pic à l'ouverture d'une page à couverture, mesuré le 2026-11-10).
        if let shown = bitmap, bitmapSide >= side {
            show(shown)
            if bitmap != nil { return }
        }
        store.load(location, maxPixel: side) { [weak self] in
            guard let self, self.location == location else { return }
            self.reload()
        }
    }

    /// Montre `new` (ou plus rien) : l'image reste hors d'atteinte de macOS tant qu'elle est montrée.
    func show(_ new: Bitmap?) {
        if new === bitmap {
            if let bitmap, bitmap.isEmpty || (bitmap.isVolatile && !bitmap.show()) {
                bitmap.hide()
                self.bitmap = nil
                bitmapSide = 0
                needsDisplay = true
            }
            return
        }
        bitmap?.hide()
        bitmapSide = 0
        bitmap = new
        needsDisplay = true
        if let new, !new.show() {
            new.hide()
            bitmap = nil
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
