import AppKit
import SuperDownCore

/// Les deux réglages du nombre de mots (Q152), retenus d'un lancement à l'autre : montré ou caché (View › Show Word
/// Count, caché d'office), et mots ou caractères (un clic sur l'étiquette). Toutes les fenêtres suivent.
public final class WordCountSettings {
    public static let shared = WordCountSettings(defaults: AppDefaults.current)
    /// Posté (objet : les réglages) quand l'un des deux change.
    public static let changed = Notification.Name("SuperDownWordCountSettingsChanged")
    static let shownKey = "showWordCount"
    static let charactersKey = "wordCountShowsCharacters"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults) { self.defaults = defaults }

    public var isShown: Bool {
        get { defaults.bool(forKey: Self.shownKey) }
        set {
            defaults.set(newValue, forKey: Self.shownKey)
            NotificationCenter.default.post(name: Self.changed, object: self)
        }
    }

    public var showsCharacters: Bool {
        get { defaults.bool(forKey: Self.charactersKey) }
        set {
            defaults.set(newValue, forKey: Self.charactersKey)
            NotificationCenter.default.post(name: Self.changed, object: self)
        }
    }
}

/// La petite étiquette en bas à droite de la page : « 1,234 words », « 12 of 1,234 words » avec une sélection. Un clic
/// passe des mots aux caractères.
public final class WordCountLabel: NSButton {
    override public func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }

    func updateBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = EditorTheme.pageBackground.withAlphaComponent(0.92).cgColor
        }
    }

    /// Le texte, en petit et en gris.
    func show(_ text: String) {
        attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        setAccessibilityLabel(text)
        place()
    }

    /// En bas à droite de la zone de la page, à sa taille. À la main, et refait quand la zone change de taille :
    /// `NSScrollView` ne place ni par l'auto layout ni par le masque de redimensionnement les vues qu'on lui ajoute (il
    /// ne range que les siennes) ; l'étiquette restait dans un coin, tronquée.
    func place() {
        guard let parent = superview else { return }
        let size = NSSize(width: ceil(intrinsicContentSize.width), height: 20)
        let x = parent.bounds.maxX - size.width - 18
        let y = parent.isFlipped ? parent.bounds.maxY - size.height - 8 : parent.bounds.minY + 8
        frame = NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// Un peu d'air de chaque côté du texte, sur le fond arrondi.
    override public var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        return NSSize(width: size.width + 12, height: size.height)
    }
}

/// Le nombre de mots d'un éditeur (Q152). Caché, il ne coûte rien : ni vue (créée à la première apparition), ni
/// observateur, ni calcul. Montré, il se recalcule après une pause dans la frappe ou la sélection (`delay`), jamais à
/// chaque touche : le total de la page n'est refait qu'après une modification du texte, la sélection seule ne compte
/// que son passage. Le compte est celui du texte visible (`WordCount.visible`) pour une page markdown, du texte tel quel
/// pour un fichier de code ou un `.txt`.
public final class WordCountController: NSObject {
    public let editor: EditorController
    private let settings: WordCountSettings
    /// L'étiquette, créée la première fois que le nombre de mots est montré.
    public private(set) var label: WordCountLabel?
    /// Pour séparer les milliers (« 1,234 », « 1 234 »).
    public var locale = Locale.autoupdatingCurrent
    private var observers: [any NSObjectProtocol] = []
    private var timer: Timer?
    /// Le total de la page au dernier calcul ; `nil` après une modification du texte.
    private var total: WordCount?

    public var isObserving: Bool { !observers.isEmpty }
    /// Un calcul est prévu (après la pause).
    public var isPending: Bool { timer != nil }

    public init(editor: EditorController, settings: WordCountSettings = .shared) {
        self.editor = editor
        self.settings = settings
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged(_:)), name: WordCountSettings.changed, object: settings)
        apply()
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
        for o in observers { NotificationCenter.default.removeObserver(o) }
        timer?.invalidate()
    }

    /// L'attente avant de recompter : courte pour une page ordinaire, plus longue pour un gros fichier (le total y est
    /// refait au plus une fois par pause de la frappe ; environ 10 ms pour 2 Mo).
    public static func delay(forLength length: Int) -> TimeInterval {
        length < 200_000 ? 0.15 : 0.6
    }

    @objc private func settingsChanged(_ note: Notification) { apply() }

    private func apply() {
        if settings.isShown {
            let label = self.label ?? makeLabel()
            label.isHidden = false
            if observers.isEmpty { startObserving() }
            total = nil
            update()
        } else {
            label?.isHidden = true
            stopObserving()
            total = nil
        }
    }

    private func makeLabel() -> WordCountLabel {
        let label = WordCountLabel(title: "", target: self, action: #selector(toggleUnit(_:)))
        label.isBordered = false
        label.wantsLayer = true
        label.layer?.cornerRadius = 5
        label.updateBackground()
        label.toolTip = localized("Click to switch between words and characters")
        // Dans la zone de la page (document seul ou page d'un Space) : cachée avec elle quand un autre fichier est
        // montré ou qu'aucune page n'est ouverte.
        let scroll = editor.scrollView
        scroll.addSubview(label)
        label.place()
        scroll.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(pageResized(_:)), name: NSView.frameDidChangeNotification, object: scroll)
        self.label = label
        return label
    }

    @objc private func pageResized(_ note: Notification) { label?.place() }

    @objc private func toggleUnit(_ sender: Any?) {
        settings.showsCharacters.toggle()
    }

    private func startObserving() {
        let tv = editor.textView
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSText.didChangeNotification, object: tv, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.textChanged() }
            },
            center.addObserver(forName: NSTextView.didChangeSelectionNotification, object: tv, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedule() }
            },
        ]
    }

    private func stopObserving() {
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        timer?.invalidate()
        timer = nil
    }

    private func textChanged() {
        total = nil
        schedule()
    }

    /// Prévoit le calcul après une pause : chaque frappe ou mouvement de la sélection le repousse.
    private func schedule() {
        timer?.invalidate()
        let length = editor.textView.textStorage?.length ?? 0
        let wait = total == nil ? Self.delay(forLength: length) : 0.1
        timer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }

    /// Fait tout de suite le calcul prévu.
    public func flush() {
        timer?.invalidate()
        timer = nil
        update()
    }

    private func update() {
        guard let label, settings.isShown else { return }
        let selection = editor.textView.selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
        let whole = total ?? count(nil)
        total = whole
        var part: WordCount?
        if !selection.isEmpty {
            part = selection.reduce(WordCount.zero) { sum, r in
                let c = count(r)
                return WordCount(words: sum.words + c.words, characters: sum.characters + c.characters)
            }
        }
        label.show(Self.text(total: whole, selection: part, characters: settings.showsCharacters, locale: locale))
    }

    /// Le compte de toute la page (`range` nul) ou d'un passage.
    private func count(_ range: NSRange?) -> WordCount {
        let storage = editor.textView.textStorage
        let length = storage?.length ?? 0
        if editor.documentKind.isMarkdown, editor.analysis.string.length == length {
            return WordCount.visible(editor.analysis, in: range)
        }
        let s: NSString = storage?.mutableString ?? ""
        return WordCount.count(s, in: range ?? NSRange(location: 0, length: s.length))
    }

    static func text(total: WordCount, selection: WordCount?, characters: Bool, locale: Locale) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = locale
        let n = characters ? total.characters : total.words
        let all = f.string(from: NSNumber(value: n)) ?? "\(n)"
        let one = n == 1
        guard let selection else {
            let format = characters ? (one ? localized("%@ character") : localized("%@ characters"))
                                    : (one ? localized("%@ word") : localized("%@ words"))
            return String(format: format, all)
        }
        let m = characters ? selection.characters : selection.words
        let part = f.string(from: NSNumber(value: m)) ?? "\(m)"
        let format = characters ? (one ? localized("%1$@ of %2$@ character") : localized("%1$@ of %2$@ characters"))
                                : (one ? localized("%1$@ of %2$@ word") : localized("%1$@ of %2$@ words"))
        return String(format: format, part, all)
    }

    private func localized(_ key: String) -> String { NSLocalizedString(key, bundle: .module, comment: "") }
    private static func localized(_ key: String) -> String { NSLocalizedString(key, bundle: .module, comment: "") }
}
