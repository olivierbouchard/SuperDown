import AppKit
import SuperDownCore
import SuperDownEditor

/// Une carte sobre dont les couleurs suivent l'apparence de la fenêtre.
final class Carte: NSView {
    var fond: NSColor = .controlBackgroundColor
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 13
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = fond.cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }
}

/// L'espace entre les deux cartes : il se glisse pour changer la largeur de la carte latérale, avec le curseur de
/// redimensionnement. Le double-clic ne fait rien (comme le séparateur de l'ancienne barre Standard, qui ne repliait pas la barre).
final class PoigneeCartes: NSView {
    /// La nouvelle largeur demandée pendant le glisser, et à la fin (la largeur à retenir).
    var onDrag: ((CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    /// La largeur au début du glisser.
    var currentWidth: () -> CGFloat = { 0 }
    /// Pose une zone de curseur (remplacé dans les tests).
    lazy var addCursor: (NSRect, NSCursor) -> Void = { [unowned self] in self.addCursorRect($0, cursor: $1) }
    private var start: (x: CGFloat, width: CGFloat)?

    override func resetCursorRects() { addCursor(bounds, .resizeLeftRight) }

    override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 1 else { start = nil; return }
        start = (event.locationInWindow.x, currentWidth())
        NSCursor.resizeLeftRight.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        onDrag?(start.width + event.locationInWindow.x - start.x)
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        start = nil
        NSCursor.pop()
        onEnd?()
    }
}

/// La barre en cartes (Settings › Sidebar Style › Cards) : deux cartes, la barre latérale à gauche et la page à droite. La carte latérale est
/// toujours ouverte (décision du propriétaire, 2026-11-05) : ni repli, ni rail d'initiales, ni ouverture au survol. Sa
/// largeur se change en glissant l'espace entre les cartes (2026-11-10), dans les bornes de la barre de Standard.
final class BarreEnCartesController: NSViewController {
    let sidebar: SidebarController
    let page: PageViewController
    let panneau = Carte()
    let cartePage = Carte()
    let poignee = PoigneeCartes()
    /// Les bornes de l'ancienne barre latérale Standard (son `NSSplitViewItem`), et la largeur d'office.
    static let largeurMin: CGFloat = 180
    static let largeurMax: CGFloat = 420
    static let largeurParDefaut: CGFloat = 224
    /// La carte latérale : en clair, la couleur unique (`EditorTheme.lightBackground`) ; en sombre, celle de macOS.
    static let fondCarteLaterale = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .controlBackgroundColor : EditorTheme.lightBackground
    }
    /// La largeur retenue, pour toutes les fenêtres de Space.
    static let largeurKey = "cardsSidebarWidth"
    private let preferences: UserDefaults
    private var largeur: NSLayoutConstraint!
    /// Après chaque mise en page (la fenêtre place la pastille du titre au-dessus de la carte de la page).
    var onLayout: (() -> Void)?

    override func viewDidLayout() {
        super.viewDidLayout()
        onLayout?()
    }

    init(sidebar: SidebarController, page: PageViewController, preferences: UserDefaults = AppDefaults.current) {
        self.sidebar = sidebar
        self.page = page
        self.preferences = preferences
        super.init(nibName: nil, bundle: nil)
        addChild(page)
        addChild(sidebar)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    static func bornee(_ w: CGFloat) -> CGFloat { min(largeurMax, max(largeurMin, w.rounded())) }

    /// La largeur retenue (224 d'office), ramenée dans les bornes.
    private var largeurRetenue: CGFloat {
        let w = preferences.double(forKey: Self.largeurKey)
        return w > 0 ? Self.bornee(w) : Self.largeurParDefaut
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1100, height: 760))
        root.wantsLayer = true
        let pageView = page.view
        pageView.translatesAutoresizingMaskIntoConstraints = false
        cartePage.fond = EditorTheme.pageBackground
        cartePage.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(cartePage)
        cartePage.addSubview(pageView)
        panneau.fond = Self.fondCarteLaterale
        panneau.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(panneau)
        let sidebarView = sidebar.view
        sidebar.outline.backgroundColor = .clear
        // Les résultats de recherche aussi : sans cela, leur liste « source » garde son fond gris sur toute la carte en
        // mode sombre (Q59).
        sidebar.search.table.backgroundColor = .clear
        sidebarView.translatesAutoresizingMaskIntoConstraints = false
        panneau.addSubview(sidebarView)
        poignee.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(poignee)
        poignee.currentWidth = { [unowned self] in largeur.constant }
        poignee.onDrag = { [unowned self] w in
            largeur.constant = Self.bornee(w)
            view.window?.invalidateCursorRects(for: poignee)
        }
        poignee.onEnd = { [unowned self] in preferences.set(Double(largeur.constant), forKey: Self.largeurKey) }
        // Juste sous le requis : dans une fenêtre trop étroite (plein écran partagé…), la carte cède avant la page.
        largeur = panneau.widthAnchor.constraint(equalToConstant: largeurRetenue)
        largeur.priority = .init(999)
        NSLayoutConstraint.activate([
            cartePage.leadingAnchor.constraint(equalTo: panneau.trailingAnchor, constant: 10),
            cartePage.widthAnchor.constraint(greaterThanOrEqualToConstant: 100),
            cartePage.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            cartePage.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 10),
            cartePage.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
            pageView.leadingAnchor.constraint(equalTo: cartePage.leadingAnchor),
            pageView.trailingAnchor.constraint(equalTo: cartePage.trailingAnchor),
            pageView.topAnchor.constraint(equalTo: cartePage.topAnchor),
            pageView.bottomAnchor.constraint(equalTo: cartePage.bottomAnchor),
            panneau.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            panneau.topAnchor.constraint(equalTo: cartePage.topAnchor),
            panneau.bottomAnchor.constraint(equalTo: cartePage.bottomAnchor),
            largeur,
            poignee.leadingAnchor.constraint(equalTo: panneau.trailingAnchor),
            poignee.trailingAnchor.constraint(equalTo: cartePage.leadingAnchor),
            poignee.topAnchor.constraint(equalTo: panneau.topAnchor),
            poignee.bottomAnchor.constraint(equalTo: panneau.bottomAnchor),
            sidebarView.leadingAnchor.constraint(equalTo: panneau.leadingAnchor),
            sidebarView.trailingAnchor.constraint(equalTo: panneau.trailingAnchor),
            sidebarView.topAnchor.constraint(equalTo: panneau.topAnchor),
            sidebarView.bottomAnchor.constraint(equalTo: panneau.bottomAnchor),
        ])
        view = root
    }
}

/// Pourquoi l'alerte d'échec d'enregistrement s'ouvre (ENR-1, Q94).
public enum SaveFailureContext: Sendable {
    /// L'enregistrement automatique a échoué : la personne est prévenue, elle continue d'écrire.
    case autosave
    /// Elle veut quitter la page (autre page, fermeture, Quit) : bloqué tant que le texte n'est pas en sûreté.
    case leaving
}

/// La réponse à l'alerte d'échec : Retry, Save a Copy…, Discard, ou Cancel (rester sur la page).
public enum SaveFailureChoice: Sendable {
    case retry, saveCopy, discard, cancel
}

/// La réponse à « Do you want to save the changes…? » en quittant une page enregistrée par ⌘S (Q93, Q96).
public enum UnsavedChangesChoice: Sendable {
    case save, dontSave, cancel
}

/// « Do you want to save the changes you made to “…”? » Save / Don't Save / Cancel, en feuille sur `window` : une page
/// d'un Space ou un document hors Space enregistrés par ⌘S, quittés avec des modifications (Q93, Q96, Q200, Q202).
enum QuestionModifications {
    static func pose(nom: String, sur window: NSWindow, _ answer: @escaping (UnsavedChangesChoice) -> Void) {
        let alert = NSAlert()
        alert.messageText = String(format: L("Do you want to save the changes you made to “%@”?"), nom)
        alert.informativeText = L("Your changes will be lost if you don't save them.")
        alert.addButton(withTitle: L("Save"))
        let dont = alert.addButton(withTitle: L("Don't Save"))
        dont.hasDestructiveAction = true
        alert.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
        window.makeKeyAndOrderFront(nil)
        alert.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                switch response {
                case .alertFirstButtonReturn: answer(.save)
                case .alertSecondButtonReturn: answer(.dontSave)
                default: answer(.cancel)
                }
            }
        }
    }
}

/// La réponse à « This page was deleted in another app » (ENR-12, Q122) : enregistrer une copie ailleurs, ou fermer
/// la page (son texte part dans la copie de secours). Le fichier n'est jamais recréé à son ancien chemin.
public enum DeletedPageChoice: Sendable {
    case saveCopy, close
}

/// La réponse à la feuille de conflit (ENR-2, Q95) : dans les deux cas, l'autre version est gardée à côté.
public enum ConflictChoice: Sendable {
    case keepMine, useOther
}

/// Lance `start` ; si sa réponse arrive tout de suite, la rend ; sinon rend `nil`, et `later` la recevra.
@MainActor
func answerNowOrLater(_ start: (@escaping (Bool) -> Void) -> Void, later: @escaping (Bool) -> Void) -> Bool? {
    var now: Bool?
    var waiting = false
    start { ok in
        if waiting { later(ok) } else { now = ok }
    }
    waiting = true
    return now
}

/// La fenêtre d'un Space : la barre latérale à gauche, la page ouverte à droite (décision du 2026-10-17).
public final class SpaceWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    /// Le Space montré : il change dans la même fenêtre par la rangée du bas ou ⌃⌘1-9 (issue #11).
    public private(set) var space: Space
    public let sidebar: SidebarController
    public let page: PageViewController
    public let editor: EditorController
    public private(set) var session: PageSession?
    /// L'autre fichier montré à la place de la page (visionneuse), s'il y en a un.
    public private(set) var shownFile: URL?
    /// Le titre de la barre du haut (le nom de la page, modifiable par un double-clic, Q69).
    let titreBarre = TitreBarre()
    /// Où la largeur de la carte latérale est retenue.
    private let preferences: UserDefaults
    private let undo = UndoManager()
    /// Les onglets maison de la fenêtre (issue #26, Q190) : un seul éditeur pour tous ; chaque onglet inactif n'est
    /// qu'un petit état (son historique, sa sélection, sa position), relu quand il redevient actif (`OngletsFenetre`).
    var onglets = TabList(EtatOnglet())
    /// L'historique ⌘[ ⌘] de l'onglet actif.
    var history: [URL] {
        get { onglets.current.history }
        set { onglets.current.history = newValue; majFleches() }
    }
    var historyIndex: Int {
        get { onglets.current.index }
        set { onglets.current.index = newValue; majFleches() }
    }
    /// Les onglets des autres Spaces passés dans cette fenêtre : chacun retrouve les siens (et leur historique) en
    /// revenant.
    var otherTabs: [UUID: TabList<EtatOnglet>] = [:]
    /// Les onglets sont retenus dans le Space (après la réouverture de ceux d'avant : pas avant, pour ne pas les effacer).
    var ongletsRetenus = false
    weak var manager: SpaceWindows?
    /// Les liens mis à jour après un renommage ou un déplacement (Q152, 2/11).
    let linkUpdater = LinkUpdater()
    /// La mise à jour des liens est finie : pages mises à jour, pages qui n'ont pas pu l'être (pour les tests).
    var onLinksUpdated: ((Int, Int) -> Void)?
    /// La recherche ⇧⌘F ouverte (gardée le temps qu'elle est affichée).
    var quickFindController: QuickFindController?
    /// L'alerte d'échec d'enregistrement (remplacée dans les tests, pour ne rien montrer à l'écran).
    var askAboutSaveFailure: ((PageSession, SaveFailureContext, @escaping (SaveFailureChoice) -> Void) -> Void)?
    /// La feuille de conflit (remplacée dans les tests).
    var askAboutConflict: ((PageSession, @escaping (ConflictChoice) -> Void) -> Void)?
    var askToUnlock: ((PageSession, @escaping (Bool) -> Void) -> Void)?
    var unlockFile: ((PageSession) throws -> Void)?
    var showUnlockError: ((Error) -> Void)?
    /// Où enregistrer la copie (Save a Copy…) ; `nil` si la personne renonce (remplacé dans les tests).
    var chooseCopyURL: ((PageSession, @escaping (URL?) -> Void) -> Void)?
    /// La question en quittant une page manuelle avec des modifications (remplacée dans les tests).
    var askAboutUnsavedChanges: ((PageSession, @escaping (UnsavedChangesChoice) -> Void) -> Void)?
    /// La page a été effacée ailleurs avec des modifications : en enregistrer une copie ou la fermer (remplacée dans
    /// les tests).
    var askAboutDeletedPage: ((PageSession, @escaping (DeletedPageChoice) -> Void) -> Void)?
    /// Le réglage d'enregistrement propre à cette fenêtre (tests) ; sinon celui de toutes les fenêtres.
    var savePolicy: SavePolicy? { didSet { applySavePolicy() } }
    /// Dit si un fichier est sur un volume réseau (remplacé dans les tests).
    var isOnNetworkVolume: ((URL) -> Bool)?
    /// L'alerte d'échec est ouverte : une autre demande de quitter la page attend sa réponse.
    private var askingAboutSave = false
    /// La question « page effacée ailleurs » est ouverte.
    private var askingAboutDeletion = false
    private var askingToUnlock = false
    /// La feuille de conflit ouverte, fermée si le conflit se règle autrement (page quittée : on garde les deux).
    private var conflictAlert: NSAlert?
    /// La feuille File › Page History… ouverte (`PageHistory.swift`) ; rien n'est gardé une fois fermée.
    var pageHistorySheet: NSWindow?

    init(space: Space, theme: EditorTheme, preferences: UserDefaults = AppDefaults.current) {
        self.space = space
        self.preferences = preferences
        editor = EditorController(text: "")
        editor.theme = theme
        sidebar = SidebarController(space: space)
        page = PageViewController(editor: editor)
        let window = FenetreOnglets(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: true)
        window.minSize = NSSize(width: 560, height: 360)
        // Plus d'onglets de macOS (leur barre pleine largeur sous la barre du haut, issue #26) : les onglets sont ceux
        // de SuperDown, dans la barre du haut (Q190).
        window.tabbingMode = .disallowed
        super.init(window: window)
        window.tabs = self
        wireSidebar()
        installContent()
        window.setContentSize(NSSize(width: 1100, height: 760))
        window.center()
        if AppDefaults.isApp { window.setFrameAutosaveName("SuperDownSpace-" + space.id.uuidString) }
        window.delegate = self
        installToolbar()
        setTitles(space.name, subtitle: space.name, url: nil)

        editor.spaceRoots = space.locations.map(\.url)
        editor.undoManagerProvider = { [weak self] in self?.undo }
        editor.onChange = { [weak self] in
            self?.session?.textDidChange()
            self?.updateEditedMark()
        }
        editor.onOpenPage = { [weak self] url in self?.open(url) }
        editor.onOpenPageAt = { [weak self] url, anchor in self?.open(url, atHeading: anchor) }
        editor.onViewDiagram = MermaidWindow.showDiagram
        editor.onUnusedEscape = { [weak self] in self?.sidebar.search.endFromPage() ?? false }
        titreBarre.nomAModifier = { [weak self] in
            guard let self, let url = self.session?.url ?? self.shownFile, let node = Library.node(for: url) else { return nil }
            // Une page montre son `.md` (Q197) : seul le nom est choisi, comme dans le Finder ; un autre fichier aussi
            // (comme dans la barre latérale).
            let nom = node.kind == .file ? node.title : url.lastPathComponent
            let stem = (nom as NSString).deletingPathExtension
            let choix = !stem.isEmpty && stem != nom ? stem : nom
            return (nom, (choix as NSString).length)
        }
        titreBarre.onRename = { [weak self] nom in self?.renameFromTitle(nom) ?? false }
        let nav = titreBarre.navigation
        (nav.retour.target, nav.retour.action) = (self, #selector(goBack(_:)))
        (nav.suivant.target, nav.suivant.action) = (self, #selector(goForward(_:)))
        titreBarre.onFinish = { [weak self] in
            guard let self, self.session != nil else { return }
            self.window?.makeFirstResponder(self.editor.textView)
        }
        titreBarre.onSelectTab = { [weak self] i in self?.selectTab(i) }
        titreBarre.onCloseTab = { [weak self] i in self?.closeTab(i) }
        titreBarre.onNewTab = { [weak self] in self?.newTab(nil) }
        page.onNewPage = { [weak self] in self?.newPage(nil) }
        page.backlinks.onOpen = { [weak self] link in self?.openFound(link.page, range: link.range, newTab: false) }
        page.onUnlock = { [weak self] in self?.unlockPage() }
        editor.textView.onReadOnlyInput = { [weak self] in self?.requestUnlock() }
        showEmpty()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    // MARK: Contenu

    /// Les deux cartes : la barre latérale et la page (la seule disposition depuis le 2026-11-10 ; l'ancienne fenêtre
    /// Standard, un `NSSplitViewController`, est retirée).
    private func installContent() {
        let cartes = BarreEnCartesController(sidebar: sidebar, page: page, preferences: preferences)
        // La pastille du titre suit la colonne de l'éditeur (le bord gauche de la carte de la page).
        cartes.onLayout = { [weak self, weak cartes] in
            guard let self, let carte = cartes?.cartePage, carte.window != nil else { return }
            let r = carte.convert(carte.bounds, to: nil)
            self.titreBarre.place(colonneMinX: r.minX, colonneMaxX: r.maxX)
        }
        window?.contentViewController = cartes
    }

    /// La barre d'outils (à gauche, le logo, puis ‹ › et le titre au-dessus de la page, tous dans `titreBarre` ; l'éditeur
    /// brut à droite ; pas de bouton de barre latérale), la barre de titre transparente et un fond sombre plus profond
    /// que les cartes.
    private func installToolbar() {
        guard let window else { return }
        let toolbar = NSToolbar(identifier: "SuperDownSpace")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Self.cardsWindowBackground
        // Le titre de macOS est caché : le nôtre (`titreBarre`) est à sa place, modifiable.
        window.titleVisibility = .hidden
    }

    /// Le titre et le sous-titre de la fenêtre (menu Window, Mission Control) ; la pastille de la barre du haut ne montre
    /// que le titre (Q72). `url` : le fichier montré (`nil` sans page) ; macOS le connaît ainsi (`representedURL`, lu par
    /// l'Accessibilité comme `AXDocument`), titre et fichier changeant toujours ensemble (issue #21).
    private func setTitles(_ title: String, subtitle: String, url: URL?) {
        window?.title = title
        window?.subtitle = subtitle
        // Une copie : macOS lit et garde en cache des attributs du fichier (verrou…) dans l'objet URL reçu ; sur le nôtre,
        // `PageSession` verrait encore le verrou après un déverrouillage.
        window?.representedURL = url.map { URL(fileURLWithPath: $0.path, isDirectory: $0.hasDirectoryPath) }
        titreBarre.set(title: title)
    }

    private static let cardsWindowBackground = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 24 / 255, green: 24 / 255, blue: 24 / 255, alpha: 1)
            : EditorTheme.lightBackground
    }

    /// Les liens entre la barre latérale et la fenêtre.
    private func wireSidebar() {
        sidebar.enabledViewers = { [weak self] in (self?.manager ?? .shared).enabledViewers }
        sidebar.onOpen = { [weak self] url, newTab in
            guard let self else { return }
            if newTab { self.manager?.open(self.space, page: url, newTabFrom: self) } else { self.open(url) }
        }
        sidebar.onOpenFile = { [weak self] url in self?.showFile(url) }
        sidebar.search.onOpen = { [weak self] url, range, newTab in self?.openFound(url, range: range, newTab: newTab) }
        sidebar.onOpenPinned = { [weak self] url in
            guard let self else { return }
            (self.manager ?? .shared).openPinned(url, from: self)
        }
        sidebar.onFileTrashed = { [weak self] url in
            if self?.shownFile?.standardizedFileURL == url.standardizedFileURL { self?.pageDeleted() }
        }
        sidebar.onMoved = { [weak self] old, new in self?.pageMoved(from: old, to: new) }
        sidebar.onNodeMoved = { [weak self] old, new in self?.updateLinks(from: old, to: new) }
        sidebar.onWillTrash = { [weak self] node, done in
            guard let self else { return done(true) }
            self.willTrash(node, done)
        }
        sidebar.spaceMenuProvider = { [weak self] in self?.manager?.spaceMenu?(self!) ?? NSMenu() }
        sidebar.onSelectSpace = { [weak self] s in
            guard let self else { return }
            (self.manager ?? .shared).switchSpace(of: self, to: s)
        }
    }

    // MARK: Ouvrir une page

    /// Ouvre une page du Space dans cette fenêtre, une fois le texte de la page d'avant en sûreté (ENR-1).
    public func open(_ url: URL, record: Bool = true) {
        if session?.url.standardizedFileURL == url.standardizedFileURL { return }
        secureText { [weak self] ok in if ok { self?.openNow(url, record: record) } }
    }

    func openNow(_ url: URL, record: Bool) {
        if session?.url.standardizedFileURL == url.standardizedFileURL { return }
        session?.close()
        session = nil
        shownFile = nil
        do {
            let s = try PageSession(url: url, editor: editor)
            session = s
            s.onMove = { [weak self] old, new in self?.pageMoved(from: old, to: new) }
            s.onDelete = { [weak self] in self?.pageDeleted() }
            s.autosaves = autosaves(url)
            s.onConflict = { [weak self, weak s] in if let s { self?.conflict(s) } }
            s.onSaveFailure = { [weak self, weak s] _ in if let s { self?.autosaveFailed(s) } }
            s.onWriteProtectionChange = { [weak self, weak s] in
                guard let self, let s, self.session === s else { return }
                self.page.showProtection(s.protectionReason)
                self.setTitles(Self.titre(de: s.url), subtitle: self.pageSubtitle, url: s.url)
            }
        } catch {
            showEmpty()
            NSSound.beep()
            return
        }
        undo.removeAllActions()
        if record {
            history = Array(history.prefix(historyIndex + 1)) + [url]
            historyIndex = history.count - 1
        }
        if space.contains(url) {
            space.lastPage = url
            SpaceStore.shared.save()
        }
        sidebar.currentPage = url
        let displayTitle = Self.titre(de: url)
        page.show(page: true)
        page.showProtection(session?.protectionReason)
        page.backlinks.reload(page: url, roots: editor.spaceRoots)
        setTitles(displayTitle, subtitle: pageSubtitle, url: url)
        updateEditedMark()
        window?.makeFirstResponder(editor.textView)
        ongletsChanges()
    }

    /// Ouvre un élément du Space comme d'un clic dans la barre latérale : une page, un fichier texte ou de code dans
    /// l'éditeur ; un dossier se déplie dans la barre ; un autre fichier dans la visionneuse.
    func openItem(_ url: URL) {
        if PinnedItem.isFolder(url) {
            sidebar.reveal(url)
        } else if Library.isPage(url) || DocumentKind(url: url) != nil {
            open(url)
        } else {
            showFile(url)
        }
    }

    /// Passe cette fenêtre à un autre Space, comme Arc : la page ouverte est enregistrée, la barre latérale et la page
    /// passent à ce Space, sur `page` ou sa dernière page (comme à sa réouverture) ; chaque Space garde son historique
    /// ⌘[ ⌘]. Le registre des fenêtres (`SpaceWindows.switchSpace`) tient à jour les Spaces rouverts au lancement.
    public func switchSpace(to newSpace: Space, page pageURL: URL? = nil) {
        guard newSpace.id != space.id else { return }
        secureText { [weak self] ok in if ok { self?.switchSpaceNow(to: newSpace, page: pageURL) } }
    }

    private func switchSpaceNow(to newSpace: Space, page pageURL: URL?) {
        guard newSpace.id != space.id else { return }
        session?.close()
        session = nil
        shownFile = nil
        page.releaseFileViewer()
        undo.removeAllActions()
        otherTabs[space.id] = onglets
        onglets = otherTabs.removeValue(forKey: newSpace.id) ?? TabList(EtatOnglet())
        majFleches()
        space = newSpace
        editor.spaceRoots = newSpace.locations.map(\.url)
        sidebar.setSpace(newSpace)
        if let window, AppDefaults.isApp {
            // Le cadre de la fenêtre est retenu sous le nom du Space montré, sans bouger la fenêtre.
            let name = "SuperDownSpace-" + newSpace.id.uuidString
            window.saveFrame(usingName: name)
            window.setFrameAutosaveName(name)
        }
        SpaceStore.shared.recordUsage(of: newSpace.id)
        let target = pageURL ?? newSpace.lastPage.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        if pageURL == nil, onglets.current.url != nil {
            // Les onglets de ce Space reviennent, chacun à sa place.
            afficheOngletActif()
        } else if let target {
            let shown = history.indices.contains(historyIndex) ? history[historyIndex] : nil
            open(target, record: shown?.standardizedFileURL != target.standardizedFileURL)
        } else {
            showEmpty()
        }
        ongletsChanges()
    }

    /// Montre un autre fichier à la place de la page, en lecture seule : l'aperçu Quick Look si sa famille est cochée
    /// (Settings › Viewers), sinon la page simple. La page d'avant est enregistrée.
    public func showFile(_ url: URL, record: Bool = true) {
        if shownFile?.standardizedFileURL == url.standardizedFileURL, session == nil { return }
        secureText { [weak self] ok in if ok { self?.showFileNow(url, record: record) } }
    }

    func showFileNow(_ url: URL, record: Bool) {
        if shownFile?.standardizedFileURL == url.standardizedFileURL, session == nil { return }
        session?.close()
        session = nil
        shownFile = url
        page.backlinks.reload(page: nil, roots: [])
        undo.removeAllActions()
        if record {
            history = Array(history.prefix(historyIndex + 1)) + [url]
            historyIndex = history.count - 1
        }
        sidebar.currentPage = nil
        sidebar.select(file: url)
        page.showFile(url, choice: ViewerChoice.choice(for: url, enabled: (manager ?? .shared).enabledViewers))
        setTitles(url.lastPathComponent, subtitle: space.name, url: url)
        ongletsChanges()
    }

    /// Les cases de Settings › Viewers ont changé : la barre latérale et le fichier montré prennent la visionneuse qui convient.
    func viewersChanged() {
        sidebar.reload()
        guard let url = shownFile, session == nil else { return }
        page.showFile(url, choice: ViewerChoice.choice(for: url, enabled: (manager ?? .shared).enabledViewers))
    }

    /// Ouvre une entrée de l'historique : une page, ou un autre fichier.
    private func navigate(to url: URL) {
        if Library.isPage(url) || DocumentKind(url: url) != nil { open(url, record: false) } else { showFile(url, record: false) }
    }

    func showEmpty() {
        session?.close()
        session = nil
        window?.isDocumentEdited = false
        shownFile = nil
        sidebar.currentPage = nil
        page.backlinks.reload(page: nil, roots: [])
        page.show(page: false)
        setTitles(space.name, subtitle: "", url: nil)
        ongletsChanges()
        // Sans page, le focus va à la liste de la barre (Q19), pas au champ de recherche ; un champ qui l'a le garde.
        if window?.firstResponder === window || window?.firstResponder === editor.textView { window?.makeFirstResponder(sidebar.outline) }
    }

    /// La page affichée a changé de chemin (renommée ici, dans le Finder ou par un autre programme).
    func pageMoved(from old: URL, to new: URL) {
        if new.path.contains("/.Trash/") {
            pageDeleted()
            return
        }
        history = history.map { $0.standardizedFileURL == old.standardizedFileURL ? new : $0 }
        // Les autres onglets aussi (leur nom dans la barre suit).
        onglets.update { $0.history = $0.history.map { $0.standardizedFileURL == old.standardizedFileURL ? new : $0 } }
        ongletsChanges()
        if let shown = shownFile, shown.standardizedFileURL == old.standardizedFileURL {
            shownFile = new
            sidebar.select(file: new)
            page.showFile(new, choice: ViewerChoice.choice(for: new, enabled: (manager ?? .shared).enabledViewers))
            setTitles(new.lastPathComponent, subtitle: space.name, url: new)
        }
        if session?.url.standardizedFileURL == old.standardizedFileURL || session?.url.standardizedFileURL == new.standardizedFileURL {
            session?.fileMoved(to: new)
            session?.adoptRewrittenLinks(from: old.deletingPathExtension().lastPathComponent, to: new.deletingPathExtension().lastPathComponent)
            if space.contains(new) { space.lastPage = new }
            sidebar.currentPage = new
            page.backlinks.reload(page: new, roots: editor.spaceRoots)
            setTitles(Self.titre(de: new), subtitle: pageSubtitle, url: new)
        }
        space.favoriteMoved(from: old, to: new)
    }

    /// La page (ou l'autre fichier montré) a été effacée ou mise à la Corbeille ailleurs. Avec des modifications pas
    /// enregistrées, la personne choisit (ENR-12, Q122) : « Save a Copy… » écrit son texte où elle veut (panneau
    /// d'enregistrement ; annulé, la question revient), « Close Page » met son texte dans la copie de secours. Dans les
    /// deux cas la page se ferme : le fichier n'est jamais recréé à son ancien chemin.
    func pageDeleted() {
        if let s = session, s.isEdited {
            guard !askingAboutDeletion else { return }
            askingAboutDeletion = true
            askDeleted(s) { [weak self] choice in
                guard let self else { return }
                guard self.session === s else { self.askingAboutDeletion = false; return }
                switch choice {
                case .saveCopy:
                    self.saveCopy(of: s) { ok in
                        self.askingAboutDeletion = false
                        guard self.session === s else { return }
                        if ok { self.closeDeletedPage() } else { self.pageDeleted() }
                    }
                case .close:
                    self.askingAboutDeletion = false
                    self.closeDeletedPage()
                }
            }
            return
        }
        closeDeletedPage()
    }

    private func closeDeletedPage() {
        if let url = session?.url ?? shownFile { history.removeAll { $0.standardizedFileURL == url.standardizedFileURL } }
        historyIndex = min(historyIndex, history.count - 1)
        session?.abandon()
        session = nil
        showEmpty()
        sidebar.reload()
    }

    private func askDeleted(_ s: PageSession, _ answer: @escaping (DeletedPageChoice) -> Void) {
        if let askAboutDeletedPage { return askAboutDeletedPage(s, answer) }
        // Sous `swift test`, rien ne s'ouvre à l'écran : la page se ferme, son texte part dans la copie de secours.
        guard AppDefaults.isApp, let window else { return answer(.close) }
        let alert = NSAlert()
        alert.messageText = L("This page was deleted in another app.")
        alert.informativeText = L("You have changes that aren't saved yet. Save a copy somewhere else, or close the page? If you close it, a backup copy of your text is kept.")
        alert.addButton(withTitle: L("Save a Copy…"))
        alert.addButton(withTitle: L("Close Page"))
        alert.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated { answer(response == .alertFirstButtonReturn ? .saveCopy : .close) }
        }
    }

    /// La barre latérale va mettre à la Corbeille `node` : si c'est la page ouverte (ou son dossier), son texte est
    /// mis en sûreté d'abord comme en quittant la page (une page enregistrée par ⌘S et modifiée demande Save / Don't
    /// Save / Cancel, Q123 ; un échec montre l'alerte d'échec), puis la page se ferme sans attendre l'avis de macOS.
    /// `done(false)` (Cancel) : rien n'est mis à la Corbeille.
    func willTrash(_ node: LibraryNode, _ done: @escaping (Bool) -> Void) {
        guard let s = session else { return done(true) }
        let path = s.url.standardizedFileURL.path
        let inside = [node.file, node.kind == .file ? nil : node.folder].compactMap { $0?.standardizedFileURL.path }
            .contains { path == $0 || path.hasPrefix($0 + "/") }
        guard inside || path == node.url.standardizedFileURL.path else { return done(true) }
        secureText { [weak self] safe in
            guard let self, safe, self.session === s else { return done(false) }
            s.abandon()
            self.session = nil
            self.showEmpty()
            done(true)
        }
    }

    // MARK: Enregistrement automatique ou ⌘S (Q93, Q96)

    private var policy: SavePolicy { savePolicy ?? (manager ?? .shared).savePolicy }

    /// Vrai si la page `url` s'enregistre toute seule ; sinon ⌘S.
    private func autosaves(_ url: URL) -> Bool {
        let network = (isOnNetworkVolume ?? SavePolicy.isOnNetworkVolume)(url)
        return policy.autosaves(kind: DocumentKind(url: url), onNetworkVolume: network)
    }

    /// Le réglage a changé : la page ouverte le suit tout de suite.
    func applySavePolicy() {
        guard let s = session else { return }
        s.autosaves = autosaves(s.url)
        if s.autosaves, s.isEdited { s.textDidChange() }
        setTitles(Self.titre(de: s.url), subtitle: pageSubtitle, url: s.url)
        updateEditedMark()
    }

    /// Sous le titre : le Space, et « Save with ⌘S » quand c'est le cas.
    private var pageSubtitle: String {
        guard let s = session else { return space.name }
        if !s.autosaves { return space.name + " — " + L("Save with ⌘S") }
        return space.name
    }

    private func requestUnlock() {
        guard let s = session, s.protectionReason == .finderLocked, !askingToUnlock else { return }
        askingToUnlock = true
        let answer: (Bool) -> Void = { [weak self, weak s] accepted in
            guard let self else { return }
            self.askingToUnlock = false
            guard let s, self.session === s, accepted else { return }
            self.unlockPage()
        }
        if let askToUnlock { askToUnlock(s, answer); return }
        guard AppDefaults.isApp, let window else { answer(false); return }
        let alert = NSAlert()
        alert.messageText = L("This page is locked in the Finder.")
        alert.informativeText = L("Unlock this page to edit it?")
        alert.addButton(withTitle: L("Unlock"))
        let cancel = alert.addButton(withTitle: L("Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated { answer(response == .alertFirstButtonReturn) }
        }
    }

    private func unlockPage() {
        guard let s = session, s.protectionReason == .finderLocked else { return }
        do {
            if let unlockFile { try unlockFile(s) } else { try s.unlock() }
        } catch {
            s.refreshWriteProtection()
            if let showUnlockError { showUnlockError(error); return }
            guard AppDefaults.isApp, let window else { return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("This page couldn't be unlocked.")
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: L("OK"))
            alert.beginSheetModal(for: window)
        }
    }

    /// Le point dans le bouton de fermeture : une page manuelle avec des modifications pas enregistrées.
    func updateEditedMark() {
        window?.isDocumentEdited = session.map { !$0.autosaves && $0.isEdited } ?? false
    }

    /// File › Save (⌘S) : enregistre la page maintenant ; un échec est toujours montré.
    @objc(saveDocument:) public func saveDocument(_ sender: Any?) {
        guard let s = session else { return }
        if s.save(notify: false) == .failed { autosaveFailed(s) }
        updateEditedMark()
    }

    // MARK: Texte en sûreté (ENR-1, ENR-2)

    /// Met le texte de la page en sûreté avant de la quitter (autre page, autre Space, fermeture, Quit) : `done(true)`
    /// tout de suite s'il l'est. Un conflit ouvert se règle en gardant les deux versions (Q95). Si l'enregistrement
    /// échoue, l'alerte Retry / Save a Copy… / Discard / Cancel bloque jusqu'à ce que le texte soit en sûreté ou
    /// abandonné (Q94) ; `done(false)` : on reste sur la page.
    public func secureText(_ done: @escaping (Bool) -> Void) {
        guard let s = session else { return done(true) }
        guard !askingAboutSave else { return done(false) }
        // Une page enregistrée par ⌘S : la personne décide si ses modifications partent sur le disque.
        if !s.autosaves, s.isEdited, !s.hasConflict, !s.isReadOnly, s.saveError == nil {
            askingAboutSave = true
            askUnsaved(s) { [weak self] choice in
                guard let self else { return }
                self.askingAboutSave = false
                guard self.session === s else { return done(false) }
                switch choice {
                case .save: self.secureSaving(s, done)
                case .dontSave:
                    s.discardChanges()
                    self.updateEditedMark()
                    done(true)
                case .cancel: done(false)
                }
            }
            return
        }
        secureSaving(s, done)
    }

    private func askUnsaved(_ s: PageSession, _ answer: @escaping (UnsavedChangesChoice) -> Void) {
        if let askAboutUnsavedChanges { return askAboutUnsavedChanges(s, answer) }
        guard AppDefaults.isApp, let window else { return answer(.cancel) }
        QuestionModifications.pose(nom: DocumentKind.displayName(for: s.url), sur: window, answer)
    }

    /// Enregistre la page avant de la quitter ; en cas d'échec, l'alerte Retry / Save a Copy… / Discard / Cancel.
    private func secureSaving(_ s: PageSession, _ done: @escaping (Bool) -> Void) {
        // Sans l'avis d'échec de l'enregistrement automatique : l'alerte qui suit le montre déjà.
        var result = s.hasConflict ? s.resolveConflict(keepMine: true, notify: false) : s.save(notify: false)
        if result == .conflict { result = s.resolveConflict(keepMine: true, notify: false) }
        if !s.hasConflict { closeConflictAlert() }
        if s.isSafe { return done(true) }
        askingAboutSave = true
        ask(s, .leaving) { [weak self] choice in
            guard let self else { return }
            self.askingAboutSave = false
            guard self.session === s else { return done(false) }
            switch choice {
            case .retry: self.secureSaving(s, done)
            case .saveCopy: self.saveCopy(of: s) { ok in if ok { done(true) } else { self.secureSaving(s, done) } }
            case .discard:
                s.discardChanges()
                self.closeConflictAlert()
                done(true)
            case .cancel: done(false)
            }
        }
    }

    /// L'enregistrement automatique a échoué (le premier échec d'une série) : l'erreur est montrée, pas seulement
    /// journalisée. La personne peut réessayer, enregistrer une copie, ou continuer d'écrire.
    func autosaveFailed(_ s: PageSession) {
        guard session === s, !askingAboutSave else { return }
        askingAboutSave = true
        ask(s, .autosave) { [weak self] choice in
            guard let self else { return }
            self.askingAboutSave = false
            guard self.session === s else { return }
            switch choice {
            case .retry: if s.save() == .failed { self.autosaveFailed(s) }
            case .saveCopy: self.saveCopy(of: s) { _ in }
            case .discard: s.discardChanges()
            case .cancel: break
            }
        }
    }

    private func saveCopy(of s: PageSession, _ done: @escaping (Bool) -> Void) {
        let choose = chooseCopyURL ?? { [weak self] s, give in self?.chooseCopyWithPanel(s, give) ?? give(nil) }
        choose(s) { url in
            guard let url else { return done(false) }
            do {
                try s.saveCopy(to: url)
                done(true)
            } catch {
                NSLog("SuperDown : copie impossible : %@", error.localizedDescription)
                done(false)
            }
        }
    }

    private func ask(_ s: PageSession, _ context: SaveFailureContext, _ answer: @escaping (SaveFailureChoice) -> Void) {
        if let askAboutSaveFailure { return askAboutSaveFailure(s, context, answer) }
        // Sous `swift test`, rien ne s'ouvre à l'écran : la page reste ouverte.
        guard AppDefaults.isApp, let window else { return answer(.cancel) }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = L("This page couldn't be saved.")
        var info = s.saveError?.localizedDescription ?? ""
        if let r = s.recoveryURL {
            info += "\n\n" + String(format: L("A backup copy is in %@."), (r.path as NSString).abbreviatingWithTildeInPath)
        } else {
            info += "\n\n" + L("No backup copy could be made.")
        }
        alert.informativeText = info
        alert.addButton(withTitle: L("Retry"))
        alert.addButton(withTitle: L("Save a Copy…"))
        var choices: [SaveFailureChoice] = [.retry, .saveCopy]
        if context == .leaving {
            let discard = alert.addButton(withTitle: L("Discard"))
            discard.hasDestructiveAction = true
            choices.append(.discard)
        }
        let cancel = alert.addButton(withTitle: context == .leaving ? L("Cancel") : L("OK"))
        cancel.keyEquivalent = "\u{1b}"
        choices.append(.cancel)
        if context == .leaving { window.makeKeyAndOrderFront(nil) }
        alert.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                let i = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
                answer(choices.indices.contains(i) ? choices[i] : .cancel)
            }
        }
    }

    private func chooseCopyWithPanel(_ s: PageSession, _ give: @escaping (URL?) -> Void) {
        guard AppDefaults.isApp, let window else { return give(nil) }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = s.url.lastPathComponent
        panel.isExtensionHidden = false
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated { give(response == .OK ? panel.url : nil) }
        }
    }

    /// Le fichier a changé ailleurs pendant une modification (Q95) : rien n'est écrit tant que la feuille est
    /// ouverte ; « Keep My Version » met l'autre version dans un fichier « conflit » à côté, « Use the Other
    /// Version » y met la nôtre.
    func conflict(_ s: PageSession) {
        guard session === s, conflictAlert == nil else { return }
        let resolve: (ConflictChoice) -> Void = { [weak self] choice in
            guard let self else { return }
            self.conflictAlert = nil
            guard self.session === s, s.hasConflict else { return }
            s.resolveConflict(keepMine: choice == .keepMine)
        }
        if let askAboutConflict { return askAboutConflict(s, resolve) }
        guard AppDefaults.isApp, let window else { return }
        let alert = NSAlert()
        alert.messageText = L("This page was changed in another app.")
        alert.informativeText = L("You have changes that aren't saved yet. Keep yours, or use the version on disk?") + "\n\n"
            + String(format: L("The version you don't keep is saved next to this page as “%@”."), s.conflictCopyName)
        alert.addButton(withTitle: L("Keep My Version"))
        alert.addButton(withTitle: L("Use the Other Version"))
        conflictAlert = alert
        alert.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                guard response == .alertFirstButtonReturn || response == .alertSecondButtonReturn else {
                    self.conflictAlert = nil
                    return
                }
                resolve(response == .alertFirstButtonReturn ? .keepMine : .useOther)
            }
        }
    }

    /// Le conflit s'est réglé sans la feuille (page quittée) : elle se ferme.
    private func closeConflictAlert() {
        guard let alert = conflictAlert else { return }
        conflictAlert = nil
        window?.endSheet(alert.window, returnCode: .abort)
    }

    /// Le titre de la barre du haut a été modifié : la page (et son dossier de sous-pages) ou l'autre fichier est
    /// renommé par le code de la barre latérale (mêmes règles, mêmes erreurs) ; la page est d'abord enregistrée, pour
    /// que ses liens d'images réécrits partent du texte tapé.
    func renameFromTitle(_ name: String) -> Bool {
        guard let url = session?.url ?? shownFile, let node = Library.node(for: url) else { return false }
        var nom = name
        // Une page : son extension est montrée dans le titre (Q197) mais la barre latérale renomme sans elle (elle la
        // garde) ; tapée ou non, `.md` reste une seule fois.
        if node.kind != .file, !url.pathExtension.isEmpty, nom.lowercased().hasSuffix("." + url.pathExtension.lowercased()) {
            nom = String(nom.dropLast(url.pathExtension.count + 1))
            guard !nom.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        }
        session?.save()
        return sidebar.rename(node, to: nom)
    }

    /// Le titre d'une page ou d'un fichier dans la barre du haut, ses onglets et le titre de la fenêtre : le nom du
    /// fichier avec son extension, `.md` compris (Q197, comme `app.py`).
    static func titre(de url: URL) -> String { url.lastPathComponent }

    // MARK: Commandes

    /// ⌘N : une nouvelle page à côté de celle ouverte (sinon à la racine du Space), ou toujours à la racine selon
    /// Réglages › Spaces. Elle garde le nom « Untitled » (à renommer plus tard, Q67) ; le curseur va dans son texte
    /// (`open`).
    @objc public func newPage(_ sender: Any?) {
        secureText { [weak self] ok in if ok { self?.newPageNow() } }
    }

    private func newPageNow() {
        let beside = (manager ?? SpaceWindows.shared).newPagePlacement == .besideOpenPage
        let currentInSpace = session.map { space.contains($0.url) } ?? false
        let folder = (beside && currentInSpace ? session?.url.deletingLastPathComponent() : nil) ?? space.root.url
        guard let url = try? LibraryOperations.createPage(in: folder) else {
            NSSound.beep()
            return
        }
        sidebar.reload()
        open(url)
    }

    /// ‹ › ne sont actifs que s'il y a où aller (comme Back et Forward du menu Go).
    func majFleches() {
        titreBarre.navigation.retour.isEnabled = historyIndex > 0
        titreBarre.navigation.suivant.isEnabled = historyIndex + 1 < history.count
    }

    @objc public func goBack(_ sender: Any?) {
        guard historyIndex > 0 else { return }
        secureText { [weak self] ok in
            guard ok, let self, self.historyIndex > 0 else { return }
            self.historyIndex -= 1
            self.navigate(to: self.history[self.historyIndex])
        }
    }

    @objc public func goForward(_ sender: Any?) {
        guard historyIndex + 1 < history.count else { return }
        secureText { [weak self] ok in
            guard ok, let self, self.historyIndex + 1 < self.history.count else { return }
            self.historyIndex += 1
            self.navigate(to: self.history[self.historyIndex])
        }
    }

    @objc public func toggleRawMarkdown(_ sender: Any?) {
        guard session != nil else { return }
        editor.isRaw.toggle()
    }

    /// View › Show Other Files : les fichiers qui ne sont pas des `.md` paraissent dans la barre latérale du Space.
    @objc public func toggleShowOtherFiles(_ sender: Any?) { setShowOtherFiles(!space.showOtherFiles) }

    /// View › Show Hidden Files (⇧⌘.) : les fichiers et dossiers cachés paraissent aussi.
    @objc public func toggleShowHiddenFiles(_ sender: Any?) { setShowHiddenFiles(!space.showHiddenFiles) }

    public func setShowOtherFiles(_ on: Bool) {
        space.showOtherFiles = on
        filterChanged()
    }

    public func setShowHiddenFiles(_ on: Bool) {
        space.showHiddenFiles = on
        filterChanged()
    }

    /// Le réglage est retenu pour le Space ; toutes ses fenêtres relisent leur barre latérale.
    private func filterChanged() {
        SpaceStore.shared.save()
        sidebar.reload()
        for c in (manager ?? .shared).controllers where c !== self && c.space.id == space.id { c.sidebar.reload() }
    }

    /// Le réglage par défaut a changé dans Settings : les Spaces qui n'ont pas leur propre choix suivent.
    public func defaultFilterChanged() {
        if space.customShowOtherFiles == nil || space.customShowHiddenFiles == nil {
            sidebar.reload()
        }
    }

    @objc public func toggleFavorite(_ sender: Any?) {
        guard let url = session?.url, space.contains(url) else { return }
        try? space.setFavorite(url, !space.isFavorite(url))
        sidebar.reload()
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(goBack(_:)): return historyIndex > 0
        case #selector(goForward(_:)): return historyIndex + 1 < history.count
        case #selector(toggleRawMarkdown(_:)):
            item.state = editor.isRaw ? .on : .off
            return session != nil
        case #selector(toggleShowOtherFiles(_:)):
            item.state = space.showOtherFiles ? .on : .off
            return true
        case #selector(toggleShowHiddenFiles(_:)):
            item.state = space.showHiddenFiles ? .on : .off
            return true
        case #selector(saveDocument(_:)):
            return session.map { !$0.isReadOnly } ?? false
        case #selector(printDocument(_:)), #selector(saveDocumentToPDF(_:)):
            return session != nil
        case #selector(showPageHistory(_:)):
            return validatePageHistory(item)
        case #selector(toggleFavorite(_:)):
            item.title = session.map { space.isFavorite($0.url) } == true ? L("Remove from Favorites") : L("Add to Favorites")
            return session != nil && (session.map { space.contains($0.url) } ?? false)
        default: return true
        }
    }

    // MARK: Fenêtre

    /// Fermer la fenêtre attend que le texte de la page soit en sûreté (Q94) ; la réponse venue plus tard la ferme.
    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        answerNowOrLater({ secureText($0) }, later: { [weak self] ok in if ok { self?.window?.close() } }) ?? false
    }

    public func windowWillClose(_ notification: Notification) {
        sidebar.close()
        session?.close()
        session = nil
        shownFile = nil
        page.releaseFileViewer()
        manager?.closed(self)
    }

    public func windowDidResignKey(_ notification: Notification) {
        // Une page enregistrée par ⌘S n'est pas écrite en changeant de fenêtre.
        if session?.autosaves == true { session?.save() }
    }

    public func windowDidBecomeKey(_ notification: Notification) {
        session?.refreshWriteProtection()
        SpaceStore.shared.recordUsage(of: space.id)
        // Liens entrants recalculés au retour au premier plan (d'autres pages ont pu changer), pas à chaque frappe.
        if let url = session?.url { page.backlinks.reload(page: url, roots: editor.spaceRoots) }
    }

    // MARK: Barre d'outils

    private static let raw = NSToolbarItem.Identifier("RawMarkdown")
    private static let pageTitle = NSToolbarItem.Identifier("PageTitle")

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        // Pas d'espace flexible : l'élément du titre, extensible, prend la place libre depuis les boutons de la fenêtre
        // (il porte le logo, ‹ › et la pastille du titre, posées au-dessus de la colonne de l'éditeur). Plus de ‹ › du
        // système (2026-11-13) : macOS les mettait au-dessus de la barre latérale.
        [Self.pageTitle, Self.raw]
    }

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    public func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                        willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if id == Self.pageTitle {
            let item = NSToolbarItem(itemIdentifier: id)
            // Un élément ordinaire, sans la pastille du système : le titre a la sienne, au-dessus de la colonne de
            // l'éditeur (2026-11-12) ; « de navigation », macOS le mettait dans la pastille de ‹ ›, où il était coupé.
            item.view = titreBarre
            item.isNavigational = false
            item.isBordered = false
            item.label = L("Title")
            return item
        }
        let item = NSToolbarItem(itemIdentifier: id)
        item.isBordered = true
        switch id {
        case Self.raw:
            item.label = L("Raw Markdown")
            item.image = NSImage(systemSymbolName: "chevron.left.forwardslash.chevron.right", accessibilityDescription: L("Raw Markdown"))
            item.action = #selector(toggleRawMarkdown(_:))
        default:
            return nil
        }
        item.target = self
        return item
    }
}

/// Où ⌘N crée la page (Réglages › Spaces › New pages go).
public enum NewPagePlacement: String, Sendable {
    case besideOpenPage, top
}

/// Les fenêtres de Space ouvertes.
public final class SpaceWindows {
    public static let shared = SpaceWindows()
    public private(set) var controllers: [SpaceWindowController] = []
    public var theme = EditorTheme()
    public var newPagePlacement = NewPagePlacement.besideOpenPage
    /// Quand les pages s'enregistrent toutes seules (Settings › Editor › Saving, Q93 et Q96).
    public var savePolicy = SavePolicy() {
        didSet { if savePolicy != oldValue { for c in controllers { c.applySavePolicy() } } }
    }
    /// Spaces › Update links when pages are renamed or moved (Q152, 2/11) : oui d'office.
    public var updatesLinks = true
    /// Les familles de fichiers montrées par Quick Look (Settings › Viewers) ; les autres ont la page simple.
    public var enabledViewers = Set(ViewerFamily.allCases) {
        didSet { if enabledViewers != oldValue { for c in controllers { c.viewersChanged() } } }
    }
    /// Préférences générales modifiées : relit la barre latérale des Spaces sans choix propre.
    public func defaultFilterChanged() {
        for c in controllers { c.defaultFilterChanged() }
    }
    /// Le menu du sélecteur de Space (fourni par l'app).
    public var spaceMenu: ((SpaceWindowController) -> NSMenu)?
    /// Montre une fenêtre ou la ramène au premier plan (remplacé dans les tests, pour ne rien montrer à l'écran).
    var bringToFront: (SpaceWindowController) -> Void = { $0.showWindow(nil) }
    /// Ouvre un élément épinglé qui n'est dans aucun Space, comme un fichier hors Space ouvert depuis le Finder ; un
    /// dossier se montre dans le Finder (remplacé dans les tests).
    var openOutsideSpaces: (URL) -> Void = { url in
        if PinnedItem.isFolder(url) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
        }
    }
    /// Ferme automatiquement toute fenêtre de page « Untitled » vide et jamais touchée.
    public var closeCleanUntitledDocuments: (() -> Void)?
    /// L'app se ferme : les fenêtres qui se ferment restent « ouvertes » pour le prochain lancement.
    public var isTerminating = false

    /// Ouvre (ou ramène devant) la fenêtre d'un Space, sur `page` ou sur sa dernière page. `newTabFrom` : dans un
    /// nouvel onglet de cette fenêtre (⌘-clic).
    @discardableResult
    public func open(_ space: Space, page: URL? = nil, newTabFrom: SpaceWindowController? = nil) -> SpaceWindowController {
        closeCleanUntitledDocuments?()
        SpaceStore.shared.recordUsage(of: space.id)
        // Un nouvel onglet maison dans cette fenêtre (⌘-clic, fichier ouvert depuis le Finder ; Q190).
        if let from = newTabFrom, controllers.contains(where: { $0 === from }) {
            bringToFront(from)
            from.openInNewTab(page)
            return from
        }
        if let c = controllers.first(where: { $0.space.id == space.id }) {
            bringToFront(c)
            if let page { c.open(page) }
            return c
        }
        let c = SpaceWindowController(space: space, theme: theme)
        register(c)
        bringToFront(c)
        let target = page ?? space.lastPage.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        // Les onglets laissés ouverts la dernière fois reviennent (comme Safari, Zed ou Notion) ; `page` y est montrée.
        if c.restoreTabs(showing: page) {
        } else if let target {
            c.open(target)
        } else {
            c.showEmpty()
        }
        var ids = SpaceStore.shared.openSpaceIDs
        if !ids.contains(space.id) { ids.append(space.id) }
        SpaceStore.shared.openSpaceIDs = ids
        return c
    }

    /// Une fenêtre de Space rejoint le registre.
    func register(_ c: SpaceWindowController) {
        c.manager = self
        controllers.append(c)
    }

    /// Montre `space` dans la fenêtre `controller` (issue #11, comme Arc). Si ce Space est déjà affiché dans une autre
    /// fenêtre, celle-ci passe au premier plan au lieu d'en avoir deux. Sans fenêtre de Space, en ouvre une. Rend la
    /// fenêtre qui montre maintenant le Space.
    /// `page` : la page à ouvrir dans ce Space (sa dernière page sinon).
    @discardableResult
    public func switchSpace(of controller: SpaceWindowController?, to space: Space, page: URL? = nil) -> SpaceWindowController {
        guard let controller, controllers.contains(where: { $0 === controller }) else { return open(space, page: page) }
        if let other = controllers.first(where: { $0.space.id == space.id }) {
            SpaceStore.shared.recordUsage(of: space.id)
            bringToFront(other)
            if let page { other.open(page) }
            return other
        }
        controller.secureText { [weak self] ok in
            guard ok, let self else { return }
            self.switchSpaceNow(of: controller, to: space, page: page)
        }
        return controller
    }

    private func switchSpaceNow(of controller: SpaceWindowController, to space: Space, page: URL?) {
        let old = controller.space.id
        controller.switchSpace(to: space, page: page)
        var ids = SpaceStore.shared.openSpaceIDs
        let oldStillShown = controllers.contains { $0.space.id == old }
        if !oldStillShown, let i = ids.firstIndex(of: old), !ids.contains(space.id) {
            ids[i] = space.id
        } else {
            if !oldStillShown { ids.removeAll { $0 == old } }
            if !ids.contains(space.id) { ids.append(space.id) }
        }
        SpaceStore.shared.openSpaceIDs = ids
    }

    /// Un clic sur un élément épinglé (issue #10) depuis la fenêtre `controller`. Dans un Space, il s'ouvre comme
    /// depuis ce Space : si c'est un autre Space, la fenêtre y passe, ou celle qui le montre déjà passe devant (#11).
    /// Hors de tout Space, il s'ouvre comme un fichier hors Space.
    public func openPinned(_ url: URL, from controller: SpaceWindowController) {
        let store = controller.space.store ?? .shared
        guard let space = controller.space.contains(url) ? controller.space : store.space(containing: url) else {
            openOutsideSpaces(url)
            return
        }
        let editable = Library.isPage(url) || DocumentKind(url: url) != nil
        let c = space.id == controller.space.id ? controller : switchSpace(of: controller, to: space, page: editable ? url : nil)
        c.openItem(url)
    }

    func closed(_ c: SpaceWindowController) {
        controllers.removeAll { $0 === c }
        guard !isTerminating, !controllers.contains(where: { $0.space.id == c.space.id }) else { return }
        SpaceStore.shared.openSpaceIDs.removeAll { $0 == c.space.id }
    }

    public func applyTheme(_ theme: EditorTheme) {
        self.theme = theme
        for c in controllers { c.editor.theme = theme }
    }

    /// Le nom ou les emplacements d'un Space ont changé (réglages) : ses fenêtres se mettent à jour.
    public func spaceChanged(_ space: Space) {
        for c in controllers where c.space.id == space.id {
            c.sidebar.spaceChanged()
            c.editor.spaceRoots = space.locations.map(\.url)
        }
    }

    /// Met en sûreté le texte de toutes les pages ouvertes, fenêtre par fenêtre (avant de quitter) ; `done(false)`
    /// si la personne a choisi de rester sur une page.
    public func secureAll(_ done: @escaping (Bool) -> Void) {
        let list = controllers
        func next(_ i: Int) {
            guard i < list.count else {
                // Avant de quitter : le texte final de chaque page écrite est gardé comme version (Q152 10/11).
                for c in list { c.session?.keepVersionOnLeave() }
                return done(true)
            }
            list[i].secureText { ok in if ok { next(i + 1) } else { done(false) } }
        }
        next(0)
    }

    /// Quitter (`applicationShouldTerminate`) : tout de suite si tout est en sûreté ; sinon l'app attend la réponse
    /// des alertes (`replyLater`, à passer à `NSApp.reply(toApplicationShouldTerminate:)`), ou ne quitte pas (Q94).
    public func shouldTerminate(replyLater: @escaping (Bool) -> Void) -> NSApplication.TerminateReply {
        isTerminating = true
        let now = answerNowOrLater({ secureAll($0) }, later: { [weak self] ok in
            if !ok { self?.isTerminating = false }
            replyLater(ok)
        })
        guard let now else { return .terminateLater }
        if !now { isTerminating = false }
        return now ? .terminateNow : .terminateCancel
    }
}
