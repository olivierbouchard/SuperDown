import AppKit
import SuperDownCore

/// Le réglage du plan du document (Q152, 6/11) : montré ou caché (View › Show Outline), pour toutes les fenêtres,
/// retenu d'un lancement à l'autre. **Montré d'office**, comme le sommaire flottant de Notion (en question pour le
/// propriétaire) : il ne paraît de toute façon qu'avec au moins deux titres et une fenêtre assez large.
public final class OutlineSettings {
    public static let shared = OutlineSettings(defaults: AppDefaults.current)
    /// Posté (objet : les réglages) quand il change.
    public static let changed = Notification.Name("SuperDownOutlineSettingsChanged")
    static let shownKey = "showOutline"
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

/// Le plan du document d'un éditeur (Q152, 6/11), comme le sommaire flottant de Notion : au bord droit de la page, une
/// colonne de petits traits (un par titre, plus court pour un titre plus profond, celui de la section visible plus
/// foncé) ; au survol, la liste des titres ; un clic fait défiler jusqu'au titre (animation courte) et y met le curseur.
///
/// Il ne paraît qu'avec au moins `minimumHeadings` titres, pour une page markdown (ni fichier de code, ni `.txt`), et si
/// la marge à droite du texte est assez large pour ne pas le couvrir (`fits`).
///
/// **Coût** : caché par le réglage, rien du tout (ni vue, ni observateur, ni calcul). Montré, les titres sont relus de
/// l'analyse après une pause dans la frappe (`delay`), jamais à chaque touche ; le défilement ne fait qu'une recherche
/// de la section courante (une recherche dichotomique). La liste du survol n'existe que pendant le survol.
public final class OutlineController: NSObject {
    public let editor: EditorController
    private let settings: OutlineSettings
    /// Les titres de la page au dernier calcul.
    public private(set) var headings: [OutlineHeading] = []
    /// Le titre de la section visible en haut de la page (indice dans `headings`), `nil` avant le premier titre.
    public private(set) var current: Int?
    /// La colonne de traits, créée la première fois que le plan est montré.
    public private(set) var bars: OutlineBarsView?
    /// La liste des titres, seulement pendant le survol.
    public private(set) var panel: OutlinePanelView?
    /// Le saut vers un titre est animé (sauf si « Reduce motion » est demandé dans les réglages d'accessibilité).
    public var animatesJumps = true

    public static let minimumHeadings = 2
    /// Place qu'il faut à droite du texte pour la colonne de traits sans le couvrir.
    static let barsWidth: CGFloat = 32
    static let edgeInset: CGFloat = 14
    static let gap: CGFloat = 10
    /// Le haut de la page visible est cherché un peu plus bas que le bord, pour qu'un titre amené en haut par un saut
    /// (`jumpTopGap` au-dessus de lui) soit bien la section courante.
    static let probeOffset: CGFloat = 40
    static let jumpTopGap: CGFloat = 24

    private var observers: [any NSObjectProtocol] = []
    private var timer: Timer?
    private var closeTimer: Timer?
    private var overBars = false
    /// Le titre choisi au dernier saut, et où la page était alors : il reste la section courante tant que la page ne
    /// bouge pas (une page courte, ou la fin du texte, ne peut pas amener le titre en haut).
    private var pinned: (index: Int, y: CGFloat)?
    private var overPanel = false

    public var isObserving: Bool { !observers.isEmpty }
    /// Une relecture des titres est prévue (après la pause).
    public var isPending: Bool { timer != nil }
    /// La colonne de traits est à l'écran (assez de titres, assez de place, réglage montré).
    public var isVisible: Bool { bars.map { !$0.isHidden } ?? false }

    public init(editor: EditorController, settings: OutlineSettings = .shared) {
        self.editor = editor
        self.settings = settings
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged(_:)), name: OutlineSettings.changed, object: settings)
        apply()
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
        for o in observers { NotificationCenter.default.removeObserver(o) }
        timer?.invalidate()
        closeTimer?.invalidate()
        panel?.removeFromSuperview()
        bars?.removeFromSuperview()
    }

    /// L'attente avant de relire les titres après la frappe : plus longue pour un gros fichier.
    public static func delay(forLength length: Int) -> TimeInterval {
        length < 200_000 ? 0.3 : 1.0
    }

    @objc private func settingsChanged(_ note: Notification) { apply() }

    private func apply() {
        if settings.isShown {
            if bars == nil { makeBars() }
            if observers.isEmpty { startObserving() }
            refresh()
        } else {
            stopObserving()
            closePanel()
            bars?.removeFromSuperview()
            bars = nil
            headings = []
            current = nil
        }
    }

    private func makeBars() {
        let v = OutlineBarsView(controller: self)
        v.isHidden = true
        // Dans la zone de la page (document seul ou page d'un Space) : caché avec elle.
        editor.scrollView.addSubview(v)
        bars = v
    }

    private func startObserving() {
        let center = NotificationCenter.default
        let scroll = editor.scrollView
        scroll.postsFrameChangedNotifications = true
        scroll.contentView.postsBoundsChangedNotifications = true
        observers = [
            center.addObserver(forName: NSText.didChangeNotification, object: editor.textView, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedule() }
            },
            center.addObserver(forName: EditorController.documentKindDidChange, object: editor, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            },
            center.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateCurrent() }
            },
            center.addObserver(forName: NSView.frameDidChangeNotification, object: scroll, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.layout() }
            },
            // Le texte change de largeur (Full Width, taille de la fenêtre) : la marge aussi.
            center.addObserver(forName: NSView.frameDidChangeNotification, object: editor.textView, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.layout() }
            },
        ]
    }

    private func stopObserving() {
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        timer?.invalidate()
        timer = nil
    }

    /// Prévoit la relecture des titres après une pause : chaque frappe la repousse.
    private func schedule() {
        timer?.invalidate()
        let length = editor.textView.textStorage?.length ?? 0
        timer = Timer.scheduledTimer(withTimeInterval: Self.delay(forLength: length), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }

    /// Fait tout de suite la relecture prévue.
    public func flush() {
        timer?.invalidate()
        timer = nil
        refresh()
    }

    /// Relit les titres de l'analyse (page markdown seulement, pas en mode d'analyse en retard sur le texte).
    func refresh() {
        guard settings.isShown else { return }
        let length = editor.textView.textStorage?.length ?? 0
        if editor.documentKind.isMarkdown, editor.analysis.string.length == length {
            headings = Outline.headings(editor.analysis)
        } else {
            headings = []
        }
        current = nil
        pinned = nil
        updateCurrent(force: true)
        layout()
    }

    // MARK: Place

    /// Le bord droit de la colonne de texte, dans la zone de la page.
    private var columnRight: CGFloat {
        let tv = editor.textView
        let right = tv.textContainerOrigin.x + (tv.textContainer?.size.width ?? 0) - (tv.textContainer?.lineFragmentPadding ?? 0)
        return editor.scrollView.convert(NSPoint(x: min(right, tv.bounds.maxX), y: 0), from: tv).x
    }

    /// Assez de place à droite du texte pour la colonne de traits, sans le couvrir.
    public var fits: Bool {
        let clip = editor.scrollView.contentView.frame
        return clip.maxX - columnRight >= Self.barsWidth + Self.edgeInset + Self.gap
    }

    /// Montre ou cache la colonne de traits et la place : au bord droit, centrée en hauteur dans la page visible.
    func layout() {
        guard let bars else { return }
        let show = headings.count >= Self.minimumHeadings && fits
        bars.isHidden = !show
        guard show else {
            closePanel()
            return
        }
        let clip = editor.scrollView.contentView.frame
        bars.update(headings: headings, current: current, maxHeight: max(40, clip.height * 0.7))
        let h = bars.contentHeight
        bars.frame = NSRect(x: clip.maxX - Self.edgeInset - Self.barsWidth, y: clip.midY - h / 2, width: Self.barsWidth, height: h)
        bars.needsDisplay = true
        if panel != nil { placePanel() }
    }

    // MARK: Section courante

    /// Cherche la section visible en haut de la page : le caractère sous le haut de la page (un peu plus bas que le
    /// bord), puis le dernier titre qui commence avant lui.
    func updateCurrent(force: Bool = false) {
        if let pin = pinned {
            if headings.indices.contains(pin.index), abs(editor.scrollView.contentView.bounds.origin.y - pin.y) < 1 {
                if current != pin.index || force { setCurrent(pin.index) }
                return
            }
            pinned = nil
        }
        guard !headings.isEmpty, let p = topCharacter() else {
            if current != nil || force { setCurrent(nil) }
            return
        }
        let c = Outline.section(at: p, in: headings)
        if c != current || force { setCurrent(c) }
    }

    private func setCurrent(_ c: Int?) {
        current = c
        bars?.current = c
        bars?.needsDisplay = true
        panel?.list.current = c
        panel?.list.needsDisplay = true
    }

    /// La position du texte sous le haut de la page visible.
    func topCharacter() -> Int? {
        let tv = editor.textView
        guard let lm = tv.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage else { return nil }
        let visible = editor.scrollView.documentVisibleRect
        let y = visible.minY + Self.probeOffset - tv.textContainerOrigin.y
        let fragment = lm.textLayoutFragment(for: CGPoint(x: 1, y: max(0, y)))
        guard let fragment else {
            // Sous la fin du texte : la dernière section.
            return y > 0 ? (tv.textStorage?.length ?? 0) : nil
        }
        return cs.offset(from: cs.documentRange.location, to: fragment.rangeInElement.location)
    }

    // MARK: Saut

    /// Fait défiler jusqu'au titre `index` (en haut de la page, un peu d'air au-dessus) et y met le curseur.
    public func jump(to index: Int, animated: Bool? = nil) {
        guard headings.indices.contains(index) else { return }
        let h = headings[index]
        let tv = editor.textView
        let length = tv.textStorage?.length ?? 0
        guard h.textStart <= length else { return }
        tv.setSelectedRange(NSRange(location: h.textStart, length: 0))
        if let window = tv.window, window.firstResponder !== tv { window.makeFirstResponder(tv) }
        guard let lm = tv.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage,
              let loc = cs.location(cs.documentRange.location, offsetBy: h.lineStart) else { return }
        let big = length >= 200_000
        if big {
            // Gros fichier : TextKit estime la hauteur de ce qui n'est pas mis en page ; il corrige en montrant le
            // titre, puis on le met en haut, sans animation.
            tv.scrollRangeToVisible(NSRange(location: h.lineStart, length: 0))
            lm.ensureLayout(for: NSTextRange(location: loc))
        } else if let range = NSTextRange(location: cs.documentRange.location, end: loc) {
            lm.ensureLayout(for: range)
            lm.ensureLayout(for: NSTextRange(location: loc))
        }
        guard let fragment = lm.textLayoutFragment(for: loc) else { return }
        let clip = editor.scrollView.contentView
        let top = fragment.layoutFragmentFrame.minY + tv.textContainerOrigin.y - Self.jumpTopGap
        let maxY = max(0, tv.frame.height - clip.bounds.height)
        let target = NSPoint(x: clip.bounds.origin.x, y: min(max(0, top), maxY))
        let animate = (animated ?? animatesJumps) && !big && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && tv.window?.isVisible == true
        if animate {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                clip.animator().setBoundsOrigin(target)
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.editor.scrollView.reflectScrolledClipView(clip)
                    self.pin(index)
                }
            })
        } else {
            clip.setBoundsOrigin(target)
            editor.scrollView.reflectScrolledClipView(clip)
            pin(index)
        }
    }

    private func pin(_ index: Int) {
        guard headings.indices.contains(index) else { return }
        pinned = (index, editor.scrollView.contentView.bounds.origin.y)
        setCurrent(index)
    }

    // MARK: Survol

    /// La souris entre sur la colonne de traits ou la liste, ou en sort. La liste s'ouvre à l'entrée et se ferme peu
    /// après la sortie des deux.
    func hover(bars inside: Bool) {
        overBars = inside
        hoverChanged()
    }

    func hover(panel inside: Bool) {
        overPanel = inside
        hoverChanged()
    }

    private func hoverChanged() {
        closeTimer?.invalidate()
        closeTimer = nil
        if overBars || overPanel {
            openPanel()
        } else if panel != nil {
            closeTimer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.overBars, !self.overPanel else { return }
                    self.closePanel()
                }
            }
        }
    }

    /// Ouvre la liste des titres (aussi pour les tests : un survol simulé).
    public func openPanel() {
        guard isVisible, panel == nil else { return }
        let p = OutlinePanelView(controller: self)
        p.list.headings = headings
        p.list.current = current
        editor.scrollView.addSubview(p, positioned: .above, relativeTo: bars)
        panel = p
        placePanel()
        NSAccessibility.post(element: p.list, notification: .created)
    }

    public func closePanel() {
        closeTimer?.invalidate()
        closeTimer = nil
        overPanel = false
        panel?.removeFromSuperview()
        panel = nil
    }

    /// La liste, au même bord droit que les traits, son haut au niveau du leur, dans la page visible.
    private func placePanel() {
        guard let panel, let bars else { return }
        let clip = editor.scrollView.contentView.frame
        panel.list.headings = headings
        let width = min(OutlinePanelView.preferredWidth, clip.width - 2 * Self.edgeInset)
        let height = min(panel.contentHeight, clip.height - 2 * Self.edgeInset)
        let right = bars.frame.maxX + 6
        // Centrée sur les traits, sans sortir de la page.
        var y = bars.frame.midY - height / 2
        y = min(max(y, clip.minY + Self.edgeInset), clip.maxY - Self.edgeInset - height)
        panel.frame = NSRect(x: right - width, y: y, width: width, height: height)
        panel.layoutList()
        if let c = current { panel.list.scrollRowToVisible(c) }
    }

    fileprivate func localized(_ key: String) -> String { NSLocalizedString(key, bundle: .module, comment: "") }
}

// MARK: - La colonne de traits

/// Un trait par titre, aligné à droite, plus court pour un titre plus profond ; le trait de la section courante est
/// plus foncé. Pour VoiceOver, c'est une liste « Outline » dont chaque titre est un bouton (sans survol).
public final class OutlineBarsView: NSView {
    weak var controller: OutlineController?
    /// Les titres dessinés (indices dans `headings`) : tous, sauf sur une très longue page où les plus profonds sont
    /// omis pour garder un pas lisible.
    private(set) var shown: [Int] = []
    private var levels: [Int] = []
    private var pitch: CGFloat = 10
    var current: Int?
    static let padding: CGFloat = 8
    private var accessibilityItems: [OutlineAccessibilityItem] = []

    init(controller: OutlineController) {
        self.controller = controller
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel(controller.localized("Outline"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var contentHeight: CGFloat { CGFloat(shown.count) * pitch + 2 * Self.padding }

    /// Longueur du trait selon le niveau.
    static func barWidth(level: Int) -> CGFloat {
        switch level {
        case 1: 20
        case 2: 15
        case 3: 11
        default: 8
        }
    }

    func update(headings: [OutlineHeading], current: Int?, maxHeight: CGFloat) {
        self.current = current
        levels = headings.map(\.level)
        let room = maxHeight - 2 * Self.padding
        var indices = Array(headings.indices)
        // Trop de titres pour un pas de 4 points : on omet les niveaux les plus profonds, tant qu'il en reste deux.
        var deepest = headings.map(\.level).max() ?? 1
        let shallowest = headings.map(\.level).min() ?? 1
        while CGFloat(indices.count) * 4 > room, deepest > shallowest {
            indices = indices.filter { headings[$0].level < deepest }
            deepest -= 1
        }
        if CGFloat(indices.count) * 2 > room { indices = Array(indices.prefix(Int(room / 2))) }
        shown = indices
        pitch = max(2, min(10, room / CGFloat(max(1, indices.count))))
        accessibilityItems = headings.indices.map { i in
            OutlineAccessibilityItem(controller: controller, index: i, heading: headings[i], parent: self)
        }
        for i in shown.indices { accessibilityItems[shown[i]].frameInParent = barRect(i) }
    }

    /// Le cadre du `k`-ième trait dessiné.
    func barRect(_ k: Int) -> NSRect {
        let level = levels[shown[k]]
        let w = Self.barWidth(level: level)
        let h: CGFloat = pitch >= 4 ? 2 : 1
        let fromTop = Self.padding + CGFloat(k) * pitch + (pitch - h) / 2
        let y = isFlipped ? fromTop : bounds.height - fromTop - h
        return NSRect(x: bounds.maxX - 6 - w, y: y, width: w, height: h)
    }

    /// Le trait à surligner : celui de la section courante, ou du titre dessiné qui la précède.
    private var highlighted: Int? {
        guard let current else { return nil }
        return shown.lastIndex { $0 <= current }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let hi = highlighted
        for k in shown.indices {
            let color = k == hi ? NSColor.labelColor : NSColor.tertiaryLabelColor
            color.setFill()
            let r = barRect(k)
            NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
        }
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override public func mouseEntered(with event: NSEvent) { controller?.hover(bars: true) }
    override public func mouseExited(with event: NSEvent) { controller?.hover(bars: false) }
    override public func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    /// Un clic sur un trait sans attendre la liste : on saute au titre le plus proche.
    override public func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard !shown.isEmpty else { return }
        let fromTop = isFlipped ? p.y : bounds.height - p.y
        let k = min(shown.count - 1, max(0, Int((fromTop - Self.padding) / pitch)))
        controller?.jump(to: shown[k])
    }

    override public func accessibilityChildren() -> [Any]? { accessibilityItems }
}

// MARK: - La liste du survol

/// La carte qui s'ouvre au survol : la liste des titres, avec une barre de défilement si elle est plus haute que la page.
public final class OutlinePanelView: NSView {
    static let preferredWidth: CGFloat = 260
    weak var controller: OutlineController?
    let list: OutlineListView
    private let scroll = NSScrollView()

    init(controller: OutlineController) {
        self.controller = controller
        list = OutlineListView(controller: controller)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        layer?.shadowOpacity = 0.14
        layer?.shadowRadius = 10
        layer?.shadowOffset = NSSize(width: 0, height: -3)
        updateColors()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = list
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 10
        scroll.layer?.masksToBounds = true
        addSubview(scroll)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var contentHeight: CGFloat { list.contentHeight }

    func layoutList() {
        scroll.frame = bounds
        list.frame = NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: max(list.contentHeight, scroll.contentSize.height))
        list.needsDisplay = true
    }

    override public func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = EditorTheme.pageBackground.cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
            layer?.shadowColor = NSColor.black.cgColor
        }
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override public func mouseEntered(with event: NSEvent) { controller?.hover(panel: true) }
    override public func mouseExited(with event: NSEvent) { controller?.hover(panel: false) }
}

/// Les titres, une ligne chacun, décalés selon le niveau ; celui de la section courante dans la couleur d'accent, celui
/// sous la souris sur un fond léger. Une seule vue dessinée (pas une vue par titre). Un clic saute au titre.
public final class OutlineListView: NSView {
    weak var controller: OutlineController?
    var headings: [OutlineHeading] = [] {
        didSet {
            guard headings != oldValue else { return }
            hovered = nil
            rebuildAccessibility()
            needsDisplay = true
        }
    }
    var current: Int?
    private(set) var hovered: Int?
    static let rowHeight: CGFloat = 26
    static let padding: CGFloat = 6
    static let indent: CGFloat = 12
    private var accessibilityItems: [OutlineAccessibilityItem] = []

    init(controller: OutlineController) {
        self.controller = controller
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel(controller.localized("Outline"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override public var isFlipped: Bool { true }

    var contentHeight: CGFloat { CGFloat(headings.count) * Self.rowHeight + 2 * Self.padding }

    private var minLevel: Int { headings.map(\.level).min() ?? 1 }

    func rowRect(_ i: Int) -> NSRect {
        NSRect(x: Self.padding, y: Self.padding + CGFloat(i) * Self.rowHeight, width: bounds.width - 2 * Self.padding, height: Self.rowHeight)
    }

    func row(at p: NSPoint) -> Int? {
        let i = Int(floor((p.y - Self.padding) / Self.rowHeight))
        return headings.indices.contains(i) && p.y >= Self.padding ? i : nil
    }

    func scrollRowToVisible(_ i: Int) {
        guard headings.indices.contains(i) else { return }
        scrollToVisible(rowRect(i).insetBy(dx: 0, dy: -Self.rowHeight))
    }

    private func rebuildAccessibility() {
        accessibilityItems = headings.indices.map { i in
            let item = OutlineAccessibilityItem(controller: controller, index: i, heading: headings[i], parent: self)
            item.frameInParent = rowRect(i)
            return item
        }
    }

    override public func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        for (i, item) in accessibilityItems.enumerated() { item.frameInParent = rowRect(i) }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let base = minLevel
        for i in headings.indices {
            let r = rowRect(i)
            guard r.intersects(dirtyRect) else { continue }
            if i == hovered {
                NSColor.quaternaryLabelColor.setFill()
                NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
            }
            let h = headings[i]
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            let isCurrent = i == current
            let color = isCurrent ? NSColor.controlAccentColor : NSColor.secondaryLabelColor
            let font = NSFont.systemFont(ofSize: 13, weight: isCurrent ? .medium : .regular)
            let text = NSAttributedString(string: h.title, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
            let x = r.minX + 8 + CGFloat(min(h.level - base, 4)) * Self.indent
            let textHeight = ceil(font.ascender - font.descender)
            let textRect = NSRect(x: x, y: r.minY + (r.height - textHeight) / 2, width: max(10, r.maxX - 8 - x), height: textHeight)
            text.draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override public func mouseMoved(with event: NSEvent) { setHovered(row(at: convert(event.locationInWindow, from: nil))) }
    override public func mouseExited(with event: NSEvent) { setHovered(nil) }

    func setHovered(_ i: Int?) {
        guard i != hovered else { return }
        hovered = i
        needsDisplay = true
    }

    override public func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override public func mouseUp(with event: NSEvent) {
        guard let i = row(at: convert(event.locationInWindow, from: nil)) else { return }
        controller?.jump(to: i)
    }

    override public func mouseDown(with event: NSEvent) {}

    override public func accessibilityChildren() -> [Any]? { accessibilityItems }
}

/// Un titre pour VoiceOver : un bouton nommé du titre, « Heading level 2 » en aide ; « appuyer » y saute. Son cadre
/// est donné dans la vue parente (`accessibilityFrameInParentSpace`).
/// `NSAccessibilityElement` n'est pas lié au fil principal : l'action est une fermeture du fil principal, appelée par
/// AppKit sur ce fil (`assumeIsolated`).
nonisolated final class OutlineAccessibilityItem: NSAccessibilityElement, @unchecked Sendable {
    private let press: @MainActor @Sendable () -> Void

    @MainActor init(controller: OutlineController?, index: Int, heading: OutlineHeading, parent: NSView) {
        press = { [weak controller] in controller?.jump(to: index) }
        super.init()
        setAccessibilityRole(.button)
        setAccessibilityLabel(heading.title)
        let format = controller?.localized("Heading level %d") ?? "Heading level %d"
        setAccessibilityHelp(String(format: format, heading.level))
        setAccessibilityParent(parent)
    }

    @MainActor var frameInParent: NSRect {
        get { accessibilityFrameInParentSpace() }
        set { setAccessibilityFrameInParentSpace(newValue) }
    }

    override func accessibilityPerformPress() -> Bool {
        let press = self.press
        MainActor.assumeIsolated { press() }
        return true
    }
}
