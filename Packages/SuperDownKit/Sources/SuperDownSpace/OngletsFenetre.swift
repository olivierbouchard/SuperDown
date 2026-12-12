import AppKit
import SuperDownCore
import SuperDownEditor

/// Un onglet maison d'une fenêtre de Space (issue #26, Q190). Un seul éditeur sert tous les onglets : un onglet inactif
/// ne garde que ceci, quelques dizaines d'octets plus les adresses de son historique (pas de texte, pas de vue). Son
/// texte est relu du disque quand il redevient actif (il a été mis en sûreté en le quittant, comme en changeant de page).
struct EtatOnglet {
    /// L'historique ← → de l'onglet et la page montrée.
    var history: [URL] = []
    var index = -1
    /// La sélection, et la ligne en haut de la page (le caractère qui la commence et l'écart en points) : retrouvées
    /// au retour, même si le texte a changé de hauteur entre-temps.
    var selection = NSRange(location: 0, length: 0)
    var haut: (location: Int, ecart: CGFloat)?

    init(history: [URL] = [], index: Int = -1) {
        self.history = history
        self.index = index
    }

    var url: URL? { history.indices.contains(index) ? history[index] : nil }
}

/// Une fenêtre qui porte des onglets maison (issue #26, Q190 ; aussi hors Space, Q202) : la liste de ses onglets, et
/// comment en choisir ou en fermer un.
@MainActor protocol PorteOnglets: AnyObject {
    associatedtype Onglet
    var onglets: TabList<Onglet> { get }
    func selectTab(_ i: Int)
    func closeTab(_ i: Int)
}

extension PorteOnglets {
    var nombreOnglets: Int { onglets.count }
    var ongletActif: Int { onglets.active }

    func selectNeighbourTab(forward: Bool) {
        guard onglets.count > 1 else { return }
        selectTab(onglets.index(after: forward))
    }

    /// Une commande du clavier ; faux si elle ne fait rien (la touche continue son chemin).
    func perform(_ commande: TabShortcut.Command) -> Bool {
        switch commande {
        case .next, .previous:
            guard onglets.count > 1 else { return false }
            selectNeighbourTab(forward: commande == .next)
            return true
        case .number(let n):
            guard let i = onglets.index(forNumber: n) else { return false }
            selectTab(i)
            return true
        }
    }
}

/// La fenêtre d'un Space ou de documents hors Space : ses onglets sont ceux de SuperDown, pas ceux de macOS
/// (`tabbingMode = .disallowed`). ⌘W (File › Close) ferme l'onglet, la fenêtre quand c'est le dernier ; le bouton rouge
/// ferme la fenêtre. ⌃Tab / ⌃⇧Tab, ⇧⌘] / ⇧⌘[ et ⌘1 à ⌘9 passent d'un onglet à l'autre (`TabShortcut`), avant les menus.
final class FenetreOnglets: NSWindow {
    weak var tabs: (any PorteOnglets)?

    override func performClose(_ sender: Any?) {
        let boutonRouge = (sender as AnyObject?) === standardWindowButton(.closeButton)
        if let c = tabs, c.nombreOnglets > 1, !boutonRouge {
            c.closeTab(c.ongletActif)
            return
        }
        super.performClose(sender)
    }

    override func selectNextTab(_ sender: Any?) { tabs?.selectNeighbourTab(forward: true) }
    override func selectPreviousTab(_ sender: Any?) { tabs?.selectNeighbourTab(forward: false) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, let c = tabs, let commande = Self.commande(event), c.perform(commande) { return true }
        return super.performKeyEquivalent(with: event)
    }

    static func commande(_ event: NSEvent) -> TabShortcut.Command? {
        let f = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var m: TabShortcut.Modifiers = []
        if f.contains(.command) { m.insert(.command) }
        if f.contains(.shift) { m.insert(.shift) }
        if f.contains(.control) { m.insert(.control) }
        if f.contains(.option) { m.insert(.option) }
        return TabShortcut.command(characters: event.charactersIgnoringModifiers ?? "", modifiers: m)
    }

    /// Les commandes d'onglets de macOS (Window › Show Next Tab…) passent à nos onglets ; celles qui n'ont pas
    /// d'équivalent (Merge All Windows, Show All Tabs, Show Tab Bar, Move Tab to New Window) restent grisées.
    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(selectNextTab(_:)), #selector(selectPreviousTab(_:)): return (tabs?.nombreOnglets ?? 1) > 1
        case #selector(mergeAllWindows(_:)), #selector(toggleTabOverview(_:)), #selector(toggleTabBar(_:)),
             #selector(moveTabToNewWindow(_:)): return false
        default: return super.validateMenuItem(item)
        }
    }
}

extension SpaceWindowController: PorteOnglets {}

extension SpaceWindowController {
    // MARK: Ouvrir, choisir, fermer

    /// File › New Tab (⌘T) et le bouton + : un onglet sans page, juste après l'onglet actif (la page d'accueil du
    /// Space : « No page open » et New Page ; le clavier va à la barre latérale).
    @objc public func newTab(_ sender: Any?) { openInNewTab(nil) }

    /// Un nouvel onglet après l'onglet actif, sur `url` (une page, un fichier texte ou un autre fichier) ou vide. La
    /// page quittée est d'abord mise en sûreté, comme en changeant de page.
    public func openInNewTab(_ url: URL?) {
        secureText { [weak self] ok in
            guard ok, let self else { return }
            self.retientPosition()
            self.onglets.insertAfterActive(EtatOnglet())
            self.majFleches()
            if let url {
                self.navigateNow(url, record: true)
                // La même page que l'onglet d'avant : rien n'a été rouvert, l'historique part d'elle.
                if self.history.isEmpty, self.session?.url.standardizedFileURL == url.standardizedFileURL
                    || self.shownFile?.standardizedFileURL == url.standardizedFileURL {
                    self.history = [url]
                    self.historyIndex = 0
                }
            } else {
                self.showEmpty()
                if let w = self.window, w.firstResponder !== self.sidebar.outline { w.makeFirstResponder(self.sidebar.outline) }
            }
            self.ongletsChanges()
        }
    }

    /// Montre `url` dans un onglet : celui qui la montre déjà, sinon un nouveau (un `.md` ouvert depuis le Finder).
    public func showInTab(_ url: URL) {
        if let i = onglets.items.firstIndex(where: { $0.url?.standardizedFileURL == url.standardizedFileURL }) {
            selectTab(i)
        } else {
            openInNewTab(url)
        }
    }

    /// Va à l'onglet `i` : la page quittée est mise en sûreté (comme en changeant de page), sa sélection et sa position
    /// retenues ; l'onglet retrouve les siennes.
    public func selectTab(_ i: Int) {
        guard onglets.items.indices.contains(i), i != onglets.active else { return }
        secureText { [weak self] ok in
            guard ok, let self, self.onglets.items.indices.contains(i), i != self.onglets.active else { return }
            self.retientPosition()
            self.onglets.active = i
            self.afficheOngletActif()
        }
    }

    /// Ferme l'onglet `i` (× au survol, clic du milieu, ⌘W pour l'onglet actif). Le dernier ferme la fenêtre. Fermer
    /// l'onglet actif met d'abord sa page en sûreté (une page enregistrée par ⌘S et modifiée pose la question Save /
    /// Don't Save / Cancel) ; l'onglet de droite, à défaut celui de gauche, devient actif.
    public func closeTab(_ i: Int) {
        guard onglets.items.indices.contains(i) else { return }
        guard onglets.count > 1 else {
            window?.performClose(nil)
            return
        }
        guard i == onglets.active else {
            onglets.remove(at: i)
            ongletsChanges()
            return
        }
        secureText { [weak self] ok in
            guard ok, let self, self.onglets.count > 1, i == self.onglets.active else { return }
            self.onglets.remove(at: i)
            self.afficheOngletActif()
        }
    }

    /// Montre l'onglet actif : sa page (sans l'ajouter à son historique), sa sélection, sa position.
    func afficheOngletActif() {
        majFleches()
        let etat = onglets.current
        if let url = etat.url { navigateNow(url, record: false) } else { showEmpty() }
        restaurePosition(etat)
        ongletsChanges()
    }

    /// Ouvre une page ou un autre fichier tout de suite (le texte d'avant est déjà en sûreté).
    func navigateNow(_ url: URL, record: Bool) {
        if Library.isPage(url) || DocumentKind(url: url) != nil { openNow(url, record: record) } else { showFileNow(url, record: record) }
    }

    // MARK: Position dans la page

    /// Retient la sélection et la ligne en haut de la page de l'onglet actif.
    func retientPosition() {
        guard session != nil else { return }
        onglets.current.selection = editor.textView.selectedRange()
        onglets.current.haut = editor.ligneDuHaut()
    }

    /// Remet la sélection et la ligne du haut retenues (ramenées dans le texte s'il a raccourci).
    func restaurePosition(_ etat: EtatOnglet) {
        guard session != nil else { return }
        editor.restaurePosition(selection: etat.selection, haut: etat.haut)
    }

    // MARK: Barre et mémoire

    /// Le nom d'un onglet : sa page ou son fichier, avec l'extension (Q197), ou le Space pour un onglet vide.
    func nomOnglet(_ etat: EtatOnglet) -> String {
        guard let url = etat.url else { return space.name }
        return SpaceWindowController.titre(de: url)
    }

    /// Les onglets ont changé (ouverts, fermés, choisis, page changée ou renommée) : la barre du haut et la mémoire des
    /// onglets du Space suivent.
    func ongletsChanges() {
        let noms = onglets.items.enumerated().map { i, etat in i == onglets.active ? "" : nomOnglet(etat) }
        titreBarre.setTabs(noms, actif: onglets.active)
        retientOnglets()
    }

    /// Retient les pages des onglets dans le Space (rouverts avec la fenêtre), sans écrire si rien n'a changé.
    func retientOnglets() {
        guard ongletsRetenus else { return }
        let urls = onglets.items.map(\.url)
        let ouverts = urls.compactMap { $0 }
        let actif = urls.prefix(onglets.active).compactMap { $0 }.count
        guard ouverts != space.openTabs || actif != space.activeTab else { return }
        space.openTabs = ouverts
        space.activeTab = actif
        (space.store ?? .shared).save()
    }

    /// Rouvre les onglets retenus pour ce Space (ceux dont le fichier existe encore), sur l'onglet actif d'alors ;
    /// `page` est montrée dans son onglet, sinon dans un nouvel onglet. Faux s'il n'y avait pas d'onglets retenus.
    func restoreTabs(showing page: URL?) -> Bool {
        ongletsRetenus = true
        let retenus = space.openTabs
        let urls = retenus.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard let premier = urls.first else { return false }
        var liste = TabList(EtatOnglet(history: [premier], index: 0))
        for u in urls.dropFirst() { liste.append(EtatOnglet(history: [u], index: 0)) }
        if retenus.indices.contains(space.activeTab), let i = urls.firstIndex(of: retenus[space.activeTab]) { liste.active = i }
        if let page {
            if let i = urls.firstIndex(where: { $0.standardizedFileURL == page.standardizedFileURL }) {
                liste.active = i
            } else {
                liste.insertAfterActive(EtatOnglet(history: [page], index: 0))
            }
        }
        onglets = liste
        afficheOngletActif()
        return true
    }
}

extension SpaceWindows {
    /// Montre `page` dans un onglet de la fenêtre de `space` (celui qui la montre déjà, sinon un nouveau), en ouvrant
    /// la fenêtre s'il le faut : un `.md` du Space ouvert depuis le Finder (Q190).
    @discardableResult
    public func openInTab(_ space: Space, page: URL) -> SpaceWindowController {
        guard let c = controllers.first(where: { $0.space.id == space.id }) else { return open(space, page: page) }
        closeCleanUntitledDocuments?()
        SpaceStore.shared.recordUsage(of: space.id)
        bringToFront(c)
        c.showInTab(page)
        return c
    }
}
