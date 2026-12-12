import AppKit
import SuperDownCore
import SuperDownEditor

// MARK: Le document

/// Un fichier ouvert hors de tout Space (Finder, File › Open…, glissé sur l'icône) ou un document neuf (Untitled). Le
/// texte est gardé tel quel : lu en UTF-8 (marque BOM retenue à part), réécrit à l'identique ; un document ouvert puis
/// fermé sans modification n'est jamais réécrit.
///
/// Onglets maison (Q202) : un document est un onglet d'une fenêtre de documents (`DocumentWindowController`). Seul
/// l'onglet actif a l'éditeur de la fenêtre (`attache`) ; un onglet inactif ne garde que son texte (`detache`).
open class DocumentTexte: NSDocument {
    /// Le texte quand le document n'est pas montré ; vide pendant qu'il l'est (l'éditeur a le texte).
    private var texteGarde = ""
    private var hasBOM = false
    /// L'éditeur de la fenêtre, pendant que le document est l'onglet actif.
    public private(set) weak var editor: EditorController?
    /// La fenêtre dont le document est un onglet.
    public internal(set) weak var fenetre: DocumentWindowController?
    /// Les fenêtres de documents où il s'ouvre (`.shared` d'office ; tests).
    public var fenetres: DocumentWindows?
    /// Le document s'ouvre dans sa propre fenêtre (restauration au lancement) au lieu d'un nouvel onglet.
    public var nouvelleFenetre = false
    public private(set) var hasEverBeenEdited = false
    private var autosaveTimer: Timer?

    nonisolated open override class var autosavesInPlace: Bool { true }

    /// Le texte du document, montré ou non.
    public var texte: String { editor?.text ?? texteGarde }

    /// Un onglet de la fenêtre de documents au premier plan, ou une nouvelle fenêtre (`DocumentWindows.place`).
    open override func makeWindowControllers() {
        (fenetres ?? .shared).place(self)
    }

    /// Montré à nouveau (déjà ouvert, rouvert depuis le Finder) : son onglet, au premier plan.
    open override func showWindows() {
        if let fenetre { fenetre.montre(self) } else { super.showWindows() }
    }

    /// Restauration de macOS au lancement : chaque fenêtre retenue revient à part, avec son document actif ; ses autres
    /// onglets suivent (`DocumentWindowController.window(_:didDecodeRestorableState:)`).
    open override func restoreWindow(withIdentifier identifier: NSUserInterfaceItemIdentifier, state: NSCoder,
                                     completionHandler: @escaping @Sendable (NSWindow?, (any Error)?) -> Void) {
        nouvelleFenetre = true
        super.restoreWindow(withIdentifier: identifier, state: state, completionHandler: completionHandler)
    }

    /// Devient l'onglet actif : l'éditeur de la fenêtre montre son texte, ⌘Z va à son historique d'annulation.
    open func attache(_ editor: EditorController) {
        guard self.editor !== editor else { return }
        editor.onChange = nil
        editor.undoManagerProvider = nil
        // Les images se lisent depuis le dossier du fichier, et les images collées se rangent dans `Fichier/`.
        editor.documentURL = fileURL
        let kind = DocumentKind.forOpening(url: fileURL)
        if editor.documentKind != kind { editor.documentKind = kind }
        editor.replaceAll(with: texteGarde)
        editor.textView.setSelectedRange(NSRange(location: 0, length: 0))
        editor.undoManagerProvider = { [weak self] in self?.undoManager }
        editor.onChange = { [weak self] in
            self?.hasEverBeenEdited = true
            self?.scheduleAutosave()
        }
        self.editor = editor
        texteGarde = ""
    }

    /// N'est plus l'onglet actif : garde le texte de l'éditeur. L'historique d'annulation ne survit pas (comme dans un
    /// Space en changeant d'onglet ou de page) : ses actions visent le texte de l'éditeur.
    open func detache(_ editor: EditorController) {
        guard self.editor === editor else { return }
        texteGarde = editor.text
        editor.onChange = nil
        editor.undoManagerProvider = nil
        editor.saveBeforeAddingImages = nil
        self.editor = nil
        undoManager?.removeAllActions()
    }

    /// Enregistré pour la première fois, déplacé ou renommé : l'éditeur suit (chemins des images), l'onglet aussi.
    nonisolated open override var fileURL: URL? {
        didSet {
            let url = fileURL
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let ec = self.editor {
                    ec.documentURL = url
                    if let url {
                        let kind = DocumentKind.forOpening(url: url)
                        if ec.documentKind != kind { ec.documentKind = kind }
                    }
                }
                self.fenetre?.ongletsChanges()
            }
        }
    }

    // AppKit lit les documents sur le fil principal (lecture concurrente non demandée).
    nonisolated open override func read(from data: Data, ofType typeName: String) throws {
        let bom = data.starts(with: [0xEF, 0xBB, 0xBF])
        guard let text = String(data: bom ? data.dropFirst(3) : data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        MainActor.assumeIsolated {
            hasBOM = bom
            // Relecture (fichier changé sur le disque, « Revert ») : l'éditeur reprend le nouveau texte s'il le montre.
            if let editor { editor.replaceAll(with: text) } else { texteGarde = text }
        }
    }

    open override func data(ofType typeName: String) throws -> Data {
        var data = Data(hasBOM ? [0xEF, 0xBB, 0xBF] : [])
        data.append(Data(texte.utf8))
        return data
    }

    /// Enregistrement automatique environ une seconde après la dernière frappe (décision du 2026-10-17) ; pas pour un
    /// document enregistré par ⌘S.
    private func scheduleAutosave() {
        autosaveTimer?.invalidate()
        guard type(of: self).autosavesInPlace else { return }
        autosaveTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isDocumentEdited else { return }
                self.autosave(withImplicitCancellability: false) { _ in }
            }
        }
    }

    /// Fermé (`close`) : plus dans aucun onglet, plus connu de NSDocumentController.
    public private(set) var estFerme = false

    open override func close() {
        autosaveTimer?.invalidate()
        estFerme = true
        // Fermé d'ailleurs que par son onglet : l'onglet part, la fenêtre reste s'il y en a d'autres.
        if let fenetre { fenetre.documentFerme(self) }
        super.close()
    }

    // MARK: Fichier modifié par un autre programme

    /// Sans modification en cours, le document se recharge (décision du 2026-10-17), montré ou non. Avec des
    /// modifications, on garde celles du document : macOS prévient à l'enregistrement que le fichier a changé ailleurs.
    nonisolated open override func presentedItemDidChange() {
        super.presentedItemDidChange()
        DispatchQueue.main.async { [weak self] in self?.reloadIfUnchanged() }
    }

    private func reloadIfUnchanged() {
        guard let url = fileURL, !isDocumentEdited,
              let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              date != fileModificationDate else { return }
        let fallbackType = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType?.identifier) ?? "net.daringfireball.markdown"
        try? revert(toContentsOf: url, ofType: fileType ?? fallbackType)
    }
}

// MARK: La fenêtre

/// Un onglet d'une fenêtre de documents : son document (le texte, l'enregistrement, ⌘Z) et sa position dans la page,
/// retenue quand il devient inactif.
public struct OngletDocument {
    public let document: DocumentTexte
    var selection = NSRange(location: 0, length: 0)
    var haut: (location: Int, ecart: CGFloat)?

    init(document: DocumentTexte) { self.document = document }
}

/// Une fenêtre de documents hors Space, avec les onglets maison des fenêtres de Space (Q202) : la pastille du titre
/// est l'onglet actif (double-clic : renommer le fichier), les autres sont de petites pastilles à côté, puis le bouton
/// + ; mêmes gestes et raccourcis (`FenetreOnglets`, `PorteOnglets`). Plus de barre d'onglets de macOS
/// (`tabbingMode = .disallowed`). **Un seul éditeur pour la fenêtre** : il est prêté au document de l'onglet actif, qui
/// est aussi le document de la fenêtre (`document` : menus File, point de modification, titre) ; un onglet inactif
/// n'est qu'un document sans fenêtre, avec son texte.
public final class DocumentWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, PorteOnglets {
    public let editor: EditorController
    /// Le nombre de mots en bas à droite (Q152), caché d'office.
    public let wordCount: WordCountController
    /// Le plan du document au bord droit (Q152, 6/11), montré d'office.
    public let outline: OutlineController
    /// La barre de mise en forme sur la sélection (Q152, 4/11), montrée d'office.
    public let formattingBar: FormattingBarController
    /// La barre du haut des fenêtres de Space, sans ‹ ›.
    let titreBarre = TitreBarre(avecNavigation: false)
    var onglets: TabList<OngletDocument>
    weak var manager: DocumentWindows?
    /// La question en quittant un document enregistré par ⌘S et modifié (remplacée dans les tests).
    var askAboutUnsavedChanges: ((DocumentTexte, @escaping (UnsavedChangesChoice) -> Void) -> Void)?
    /// Une question est ouverte : un autre changement d'onglet attend.
    private var enQuestion = false
    /// Les rappels de `canClose` en attente (gardés jusqu'à la réponse).
    private var rappels: [RappelFermeture] = []

    init(document: DocumentTexte, manager: DocumentWindows) {
        self.manager = manager
        editor = EditorController(text: "", kind: DocumentKind.forOpening(url: document.fileURL))
        editor.theme = manager.theme
        editor.onViewDiagram = MermaidWindow.showDiagram
        wordCount = WordCountController(editor: editor)
        outline = OutlineController(editor: editor)
        formattingBar = FormattingBarController(editor: editor)
        onglets = TabList(OngletDocument(document: document))
        let window = FenetreOnglets(contentRect: NSRect(x: 0, y: 0, width: 960, height: 760),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                    backing: .buffered, defer: true)
        window.minSize = NSSize(width: 420, height: 300)
        window.contentView = editor.scrollView
        window.initialFirstResponder = editor.textView
        // Plus d'onglets de macOS (leur barre pleine largeur sous la barre du haut) : ceux de SuperDown (Q202).
        window.tabbingMode = .disallowed
        window.center()
        super.init(window: window)
        window.tabs = self
        window.delegate = self
        shouldCascadeWindows = true
        if AppDefaults.isApp { window.setFrameAutosaveName("SuperDownDocument") }
        let toolbar = NSToolbar(identifier: "SuperDownDocument")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        // Le titre de macOS est caché : la pastille du titre est à sa place (il reste posé pour le menu Window).
        window.titleVisibility = .hidden
        titreBarre.nomAModifier = { [weak self] in
            guard let url = self?.onglets.current.document.fileURL else { return nil }
            let nom = url.lastPathComponent
            let stem = (nom as NSString).deletingPathExtension
            let choix = !stem.isEmpty && stem != nom ? stem : nom
            return (nom, (choix as NSString).length)
        }
        titreBarre.onRename = { [weak self] nom in self?.renomme(nom) ?? false }
        titreBarre.onFinish = { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.editor.textView)
        }
        titreBarre.onSelectTab = { [weak self] i in self?.selectTab(i) }
        titreBarre.onCloseTab = { [weak self] i in self?.closeTab(i) }
        titreBarre.onNewTab = { [weak self] in self?.newTab(nil) }
        afficheOngletActif()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    /// Le nom d'un onglet : le fichier avec son extension (Q197), ou le nom de macOS d'un document neuf (« Untitled »).
    static func nom(_ d: NSDocument) -> String {
        d.fileURL.map { SpaceWindowController.titre(de: $0) } ?? d.displayName
    }

    /// Le titre de la fenêtre (menu Window, Mission Control) garde `.md` (Q197).
    public override func windowTitle(forDocumentDisplayName displayName: String) -> String {
        (document as? NSDocument).map { Self.nom($0) } ?? displayName
    }

    private func indice(_ d: DocumentTexte) -> Int? { onglets.items.firstIndex { $0.document === d } }

    // MARK: Ouvrir, choisir, fermer

    /// File › New Tab (⌘T) et le bouton + : un document neuf, sans fichier (Untitled), juste après l'onglet actif.
    @objc public func newTab(_ sender: Any?) {
        guard let d = (manager ?? .shared).nouveauDocument?() else { return }
        ajoute(d)
    }

    /// Un document dans un nouvel onglet, juste après l'onglet actif (ou son onglet s'il y est déjà). L'onglet quitté
    /// est mis en sûreté sans question (un document enregistré par ⌘S garde ses modifications en mémoire : macOS les
    /// demandera à la fermeture) ; le document qui arrive n'attend jamais.
    public func ajoute(_ d: DocumentTexte) {
        if let i = indice(d) { return selectTab(i) }
        enregistreSiAutomatique(onglets.current.document)
        laisseActif()
        d.fenetre = self
        d.fenetres = manager
        onglets.insertAfterActive(OngletDocument(document: d))
        afficheOngletActif()
    }

    /// Le document au premier plan : son onglet, et la fenêtre devant.
    func montre(_ d: DocumentTexte) {
        if let i = indice(d) { selectTab(i) }
        (manager ?? .shared).bringToFront(self)
    }

    /// Va à l'onglet `i` : le document quitté est mis en sûreté (comme une page d'un Space), sa sélection et sa
    /// position retenues ; l'onglet retrouve les siennes.
    public func selectTab(_ i: Int) {
        guard onglets.items.indices.contains(i), i != onglets.active else { return }
        metEnSurete { [weak self] ok in
            guard ok, let self, self.onglets.items.indices.contains(i), i != self.onglets.active else { return }
            self.laisseActif()
            self.onglets.active = i
            self.afficheOngletActif()
        }
    }

    /// Ferme l'onglet `i` (×, clic du milieu, ⌘W pour l'onglet actif) comme macOS ferme un document : enregistré tout
    /// seul, ou la question Save / Don't Save de macOS pour un document enregistré par ⌘S ou jamais enregistré. Le
    /// dernier onglet ferme la fenêtre. L'onglet de droite, à défaut celui de gauche, devient actif.
    public func closeTab(_ i: Int) {
        guard onglets.items.indices.contains(i) else { return }
        guard onglets.count > 1 else {
            window?.performClose(nil)
            return
        }
        let d = onglets[i].document
        demandeFermeture(d) { [weak self] ok in
            guard ok, let self else { return }
            self.retire(d)
        }
    }

    /// Retire l'onglet du document et ferme le document (sans fenêtre à lui, il ne ferme pas la nôtre).
    private func retire(_ d: DocumentTexte, ferme: Bool = true) {
        guard let j = indice(d), onglets.count > 1 else { return }
        if j == onglets.active {
            laisseActif()
            onglets.remove(at: j)
            afficheOngletActif()
        } else {
            onglets.remove(at: j)
            ongletsChanges()
        }
        d.fenetre = nil
        if ferme { d.close() }
    }

    /// Un document fermé sans passer par son onglet : il le quitte sans question (il a déjà répondu à macOS).
    func documentFerme(_ d: DocumentTexte) {
        guard onglets.count > 1 else { return }
        retire(d, ferme: false)
    }

    /// Le document actif rend l'éditeur et la fenêtre : sa position est retenue, son texte gardé.
    private func laisseActif() {
        let d = onglets.current.document
        if d.editor === editor {
            onglets.current.selection = editor.textView.selectedRange()
            onglets.current.haut = editor.ligneDuHaut()
        }
        d.detache(editor)
        if d.windowControllers.contains(where: { $0 === self }) { d.removeWindowController(self) }
    }

    /// Montre l'onglet actif : son document devient celui de la fenêtre, avec son texte, sa sélection, sa position.
    func afficheOngletActif() {
        let o = onglets.current
        o.document.fenetre = self
        o.document.attache(editor)
        if !o.document.windowControllers.contains(where: { $0 === self }) { o.document.addWindowController(self) }
        editor.restaurePosition(selection: o.selection, haut: o.haut)
        ongletsChanges()
    }

    /// Les onglets ont changé (ouverts, fermés, choisis, fichier renommé) : la barre du haut et le titre suivent.
    func ongletsChanges() {
        let noms = onglets.items.enumerated().map { i, o in i == onglets.active ? "" : Self.nom(o.document) }
        titreBarre.setTabs(noms, actif: onglets.active)
        synchronizeWindowTitleWithDocumentName()
        window?.invalidateRestorableState()
    }

    /// macOS l'appelle quand le document de la fenêtre change de nom (renommé, déplacé, enregistré la première fois) :
    /// la pastille du titre suit.
    public override func synchronizeWindowTitleWithDocumentName() {
        super.synchronizeWindowTitleWithDocumentName()
        // Pas d'icône de document de macOS entre les boutons de la fenêtre et le logo : le fichier reste connu de macOS
        // (`representedURL`, Accessibilité) ; la pastille du titre en tient lieu.
        window?.standardWindowButton(.documentIconButton)?.isHidden = true
        let d = onglets.current.document
        if d.editor === editor, editor.documentURL != d.fileURL { editor.documentURL = d.fileURL }
        titreBarre.set(title: Self.nom(onglets.current.document))
    }

    // MARK: Mise en sûreté

    /// Un document qui s'enregistre tout seul et qui est modifié : enregistré maintenant.
    private func enregistreSiAutomatique(_ d: DocumentTexte) {
        guard d.isDocumentEdited, d.fileURL != nil, type(of: d).autosavesInPlace else { return }
        d.autosave(withImplicitCancellability: false) { _ in }
    }

    /// Met en sûreté le document actif avant de le quitter (Q200) : enregistré s'il s'enregistre tout seul ; un
    /// document enregistré par ⌘S et modifié pose la question Save / Don't Save / Cancel ; un document jamais enregistré
    /// garde son texte en mémoire. `done(false)` : on reste sur l'onglet.
    func metEnSurete(_ done: @escaping (Bool) -> Void) {
        let d = onglets.current.document
        guard !enQuestion else { return done(false) }
        guard d.isDocumentEdited, let url = d.fileURL else { return done(true) }
        if type(of: d).autosavesInPlace {
            enregistreSiAutomatique(d)
            return done(true)
        }
        enQuestion = true
        demandeModifications(d) { [weak self] choix in
            guard let self else { return }
            self.enQuestion = false
            guard self.onglets.current.document === d else { return done(false) }
            switch choix {
            case .save:
                d.save(to: url, ofType: d.fileType ?? "net.daringfireball.markdown", for: .saveOperation) { erreur in
                    if let erreur, AppDefaults.isApp { d.presentError(erreur) }
                    done(erreur == nil)
                }
            case .dontSave:
                // Les modifications sont abandonnées : le texte du disque revient.
                do {
                    try d.revert(toContentsOf: url, ofType: d.fileType ?? "net.daringfireball.markdown")
                    done(true)
                } catch {
                    if AppDefaults.isApp { d.presentError(error) }
                    done(false)
                }
            case .cancel: done(false)
            }
        }
    }

    private func demandeModifications(_ d: DocumentTexte, _ answer: @escaping (UnsavedChangesChoice) -> Void) {
        if let askAboutUnsavedChanges { return askAboutUnsavedChanges(d, answer) }
        guard AppDefaults.isApp, let window else { return answer(.cancel) }
        QuestionModifications.pose(nom: d.displayName, sur: window, answer)
    }

    /// `canClose` de macOS (enregistrement ou question), réponse par `done`.
    private func demandeFermeture(_ d: DocumentTexte, _ done: @escaping (Bool) -> Void) {
        let r = RappelFermeture()
        rappels.append(r)
        r.done = { [weak self, weak r] ok in
            self?.rappels.removeAll { $0 === r }
            done(ok)
        }
        d.canClose(withDelegate: r, shouldClose: #selector(RappelFermeture.document(_:shouldClose:contextInfo:)), contextInfo: nil)
    }

    // MARK: Renommer

    /// Le nom tapé dans la pastille : `.md` (l'extension du fichier) est gardé s'il n'est pas tapé, jamais doublé (Q197).
    func renomme(_ tape: String) -> Bool {
        let d = onglets.current.document
        guard let url = d.fileURL else { return false }
        var nom = tape
        let ext = url.pathExtension
        if !ext.isEmpty, !nom.lowercased().hasSuffix("." + ext.lowercased()) { nom += "." + ext }
        guard !nom.contains("/"), !nom.hasPrefix("."), nom != url.lastPathComponent else { return false }
        let cible = url.deletingLastPathComponent().appendingPathComponent(nom)
        let memeFichier = cible.path.lowercased() == url.path.lowercased()
        guard memeFichier || !FileManager.default.fileExists(atPath: cible.path) else {
            NSSound.beep()
            return false
        }
        d.move(to: cible) { erreur in
            if let erreur, AppDefaults.isApp { d.presentError(erreur) }
        }
        return true
    }

    // MARK: Mode brut

    @objc public func toggleRawMarkdown(_ sender: Any?) {
        guard editor.documentKind.isMarkdown else { return }
        editor.isRaw.toggle()
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleRawMarkdown(_:)):
            item.state = editor.isRaw ? .on : .off
            return editor.documentKind.isMarkdown
        default: return true
        }
    }

    // MARK: Fenêtre

    /// Le bouton rouge (ou ⌘W sur le dernier onglet) : chaque autre onglet se ferme d'abord comme un document (macOS
    /// pose ses questions) ; le dernier, celui de la fenêtre, se ferme par le chemin ordinaire de macOS.
    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let autre = onglets.items.first(where: { $0.document !== onglets.current.document })?.document else { return true }
        demandeFermeture(autre) { [weak self] ok in
            guard ok, let self else { return }
            self.retire(autre)
            // Après ce retour (la fenêtre attend notre réponse) : la suite des onglets, jusqu'au dernier.
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    self?.window?.performClose(self?.window?.standardWindowButton(.closeButton))
                }
            }
        }
        return false
    }

    public func windowWillClose(_ notification: Notification) {
        let d = onglets.current.document
        d.detache(editor)
        for o in onglets.items { o.document.fenetre = nil }
        (manager ?? .shared).closed(self)
    }

    /// Ferme la fenêtre et ses documents sans rien demander ni enregistrer (tests).
    func fermeSansQuestion() {
        for o in onglets.items where o.document !== onglets.current.document {
            o.document.fenetre = nil
            o.document.close()
        }
        let d = onglets.current.document
        d.close()
        if d.windowControllers.contains(where: { $0 === self }) { d.removeWindowController(self) }
        window?.close()
        (manager ?? .shared).closed(self)
    }

    // MARK: Relance

    /// Les fichiers des onglets, retenus avec la fenêtre (les documents jamais enregistrés n'en ont pas), et la place
    /// de l'onglet actif parmi eux.
    var etatRetenu: (fichiers: [URL], actif: Int) {
        let urls = onglets.items.map(\.document.fileURL)
        return (urls.compactMap { $0 }, urls.prefix(onglets.active).compactMap { $0 }.count)
    }

    private static let cleFichiers = "SuperDownOnglets"
    private static let cleActif = "SuperDownOngletActif"

    public func window(_ window: NSWindow, willEncodeRestorableState state: NSCoder) {
        let e = etatRetenu
        state.encode(e.fichiers.map(\.path) as NSArray, forKey: Self.cleFichiers)
        state.encode(e.actif, forKey: Self.cleActif)
    }

    /// La fenêtre rouverte par macOS avec son document actif : ses autres onglets reviennent autour de lui, dans
    /// l'ordre d'avant ; un fichier disparu (ou déjà ouvert ailleurs) est sauté.
    public func window(_ window: NSWindow, didDecodeRestorableState state: NSCoder) {
        guard let chemins = state.decodeArrayOfObjects(ofClass: NSString.self, forKey: Self.cleFichiers) as? [String] else { return }
        restaure(fichiers: chemins.map { URL(fileURLWithPath: $0) }, actif: state.decodeInteger(forKey: Self.cleActif))
    }

    func restaure(fichiers: [URL], actif: Int) {
        guard onglets.count == 1 else { return }
        let present = onglets.current
        let chemin = present.document.fileURL?.standardizedFileURL
        var liste: [OngletDocument] = []
        var indiceActif: Int?
        for url in fichiers {
            if url.standardizedFileURL == chemin {
                if indiceActif == nil { indiceActif = liste.count; liste.append(present) }
                continue
            }
            guard FileManager.default.fileExists(atPath: url.path),
                  let d = (manager ?? .shared).ouvrirFichier?(url), d.fenetre == nil else { continue }
            d.fenetre = self
            d.fenetres = manager
            liste.append(OngletDocument(document: d))
        }
        if indiceActif == nil {
            // Un document actif sans fichier retenu (Untitled) : à sa place d'avant.
            let k = min(max(0, actif), liste.count)
            liste.insert(present, at: k)
            indiceActif = k
        }
        var tabs = TabList(liste[0])
        for o in liste.dropFirst() { tabs.append(o) }
        tabs.active = indiceActif ?? 0
        onglets = tabs
        ongletsChanges()
    }

    // MARK: Barre d'outils

    private static let raw = NSToolbarItem.Identifier("RawMarkdown")
    private static let pageTitle = NSToolbarItem.Identifier("PageTitle")

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.pageTitle, Self.raw] }
    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }

    public func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                        willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        switch id {
        case Self.pageTitle:
            // Comme dans un Space : l'élément extensible porte le logo, la pastille du titre et les onglets.
            item.view = titreBarre
            item.isNavigational = false
            item.isBordered = false
            item.label = L("Title")
        case Self.raw:
            item.label = L("Raw Markdown")
            item.toolTip = L("Show the Markdown text as it is in the file (⌃⌘M)")
            item.image = NSImage(systemSymbolName: "chevron.left.forwardslash.chevron.right", accessibilityDescription: L("Raw Markdown"))
            item.action = #selector(toggleRawMarkdown(_:))
            item.target = self
            item.isBordered = true
        default:
            return nil
        }
        return item
    }
}

/// Reçoit la réponse de `canClose(withDelegate:…)` de NSDocument.
private final class RappelFermeture: NSObject {
    var done: (Bool) -> Void = { _ in }
    @objc func document(_ document: NSDocument, shouldClose: Bool, contextInfo: UnsafeMutableRawPointer?) {
        done(shouldClose)
    }
}

// MARK: Les fenêtres

/// Les fenêtres de documents hors Space ouvertes.
public final class DocumentWindows {
    public static let shared = DocumentWindows()
    public private(set) var controllers: [DocumentWindowController] = []
    /// Le thème de l'éditeur de chaque fenêtre (Réglages).
    public var theme = EditorTheme() {
        didSet { for c in controllers { c.editor.theme = theme } }
    }
    /// Met une fenêtre au premier plan (remplacé dans les tests : rien ne s'affiche).
    public var bringToFront: (DocumentWindowController) -> Void = { $0.showWindow(nil) }
    /// Un document neuf sans fichier, pour ⌘T et le bouton + (posé par l'app : un document Untitled de NSDocumentController).
    public var nouveauDocument: (() -> DocumentTexte?)?
    /// Le document d'un fichier, pour les onglets rouverts au lancement (posé par l'app) ; `nil` s'il est déjà ouvert.
    public var ouvrirFichier: ((URL) -> DocumentTexte?)?

    public init() {}

    /// La fenêtre de documents au premier plan.
    var frontController: DocumentWindowController? {
        for w in NSApp.orderedWindows {
            if let c = controllers.first(where: { $0.window === w }) { return c }
        }
        return controllers.last
    }

    /// Place un document qui s'ouvre (fichier hors Space, ⌘N, Untitled) : un nouvel onglet de la fenêtre de documents
    /// au premier plan, comme macOS le faisait avec ses onglets (`.preferred`) ; sinon (ou s'il le demande) une
    /// nouvelle fenêtre.
    public func place(_ d: DocumentTexte) {
        d.fenetres = self
        if let c = d.fenetre { return c.montre(d) }
        if !d.nouvelleFenetre, let c = frontController {
            c.ajoute(d)
            return
        }
        d.nouvelleFenetre = false
        controllers.append(DocumentWindowController(document: d, manager: self))
    }

    func closed(_ c: DocumentWindowController) {
        controllers.removeAll { $0 === c }
    }
}
