import AppKit
import SuperDownCore

/// La barre du haut d'une fenêtre de Space, de gauche à droite (2026-11-13) : le logo et le nom de SuperDown
/// (`MarqueApp`, à l'ancienne place de ‹ ›), puis, **au bord gauche de la carte de la page**, ‹ › dans leur pastille
/// (`PastilleNavigation`) et, juste après, le titre de la fenêtre dans **sa propre pastille de verre** (décisions du
/// propriétaire Q69, 2026-11-10, et 2026-11-12). Le nom de la page seul, en 13 pt gras (Q72 : plus le Space en sous-titre) ; un
/// nom normal tient en entier, un nom très long finit par « … ». Un double-clic sur la pastille rend le nom modifiable,
/// Entrée renomme le fichier (par le même code que la barre latérale), Échap annule ; un simple clic la tire pour
/// déplacer la fenêtre. Le titre de macOS est caché (`titleVisibility`) ; il reste posé pour le menu Window et Mission
/// Control.
///
/// La vue est l'élément de barre d'outils (sans pastille du système, `isBordered = false`), **extensible** : elle prend
/// toute la place entre les boutons de la fenêtre et le bouton de droite (comme le champ de recherche de Safari), et ‹ ›
/// y sont posées au-dessus de la colonne de l'éditeur. La barre d'outils ne mesure un élément qu'une fois : une largeur qui suivrait
/// la carte latérale n'y serait jamais relue.
final class TitreBarre: NSView, NSTextFieldDelegate {
    /// La hauteur des pastilles de la barre d'outils de macOS 26 (celle de ‹ ›).
    static let hauteur: CGFloat = 36
    static let marge: CGFloat = 14
    /// Entre ‹ › et la pastille du titre : l'écart du système entre deux éléments de la barre d'outils (mesuré entre
    /// l'ancienne pastille ‹ › et l'élément du titre).
    static let ecartPastilles: CGFloat = 8

    let marque = MarqueApp()
    let navigation = PastilleNavigation()
    let pastille = PastilleTitre()
    let verre = NSGlassEffectView()
    let titre = NSTextField(labelWithString: "")
    /// Les onglets maison (issue #26, Q190) : la pastille du titre est l'onglet actif ; les autres, plus discrets, sont
    /// à côté dans la même rangée, qui défile quand ils ne tiennent plus ; puis le bouton +.
    let rangee = RangeeOnglets()
    let plus = BoutonRond(symbole: "plus", taille: PastilleOnglet.hauteur, pointSize: 12, nom: L("New Tab"))
    /// Le × de l'onglet actif, au survol de sa pastille (seulement s'il y a d'autres onglets).
    let fermerActif = BoutonRond(symbole: "xmark", taille: PastilleOnglet.tailleCroix, pointSize: 9, nom: L("Close Tab"))
    /// Les onglets inactifs, dans l'ordre (réutilisés d'une mise à jour à l'autre).
    private(set) var inactifs: [PastilleOnglet] = []
    /// Le nom de chaque onglet, et l'onglet actif (celui de la pastille du titre).
    private(set) var onglets: [String] = [""]
    private(set) var actif = 0
    /// Aller à l'onglet, le fermer, en ouvrir un nouveau (posés par la fenêtre).
    var onSelectTab: (Int) -> Void = { _ in }
    var onCloseTab: (Int) -> Void = { _ in }
    var onNewTab: () -> Void = {}
    /// L'onglet actif a changé : la rangée défile pour le montrer en entier (pas à chaque mise en page : la personne
    /// a pu faire défiler la rangée).
    private var montrerActif = true
    private var survolActif = false
    /// La place du × dans la pastille du titre.
    static let xFermer: CGFloat = 8
    /// La pastille du titre a toujours cette marge de plus de chaque côté, la place du × : le nom commence
    /// `PastilleOnglet.ecartCroix` après lui et reste centré. Retour du propriétaire sur la 0.8.50 : le nom ne bouge plus
    /// quand la souris arrive (avant, il se décalait pour le ×), et la pastille garde sa largeur quand on ferme l'autre
    /// onglet (avant, cette marge n'existait qu'avec d'autres onglets).
    static let margeFermer = xFermer + PastilleOnglet.tailleCroix + PastilleOnglet.ecartCroix - marge
    /// Le champ dépasse son texte de 2 pt de chaque côté (sa marge interne).
    private static let margeChamp = marge + margeFermer - 2
    static let ecartPlus: CGFloat = 6
    private var decalage: NSLayoutConstraint!
    private var largeurChamp: NSLayoutConstraint!
    private var gaucheChamp: NSLayoutConstraint!
    /// Les bords de la colonne de l'éditeur, dans le repère de la fenêtre (posés par la fenêtre à chaque mise en page).
    private var colonne: (minX: CGFloat, maxX: CGFloat)?

    /// Le nom à modifier et la longueur à choisir (sans l'extension d'un autre fichier), ou nil : rien à renommer.
    var nomAModifier: () -> (nom: String, choix: Int)? = { nil }
    /// Renomme ; rend faux si le nom est refusé (le titre revient alors à l'ancien).
    var onRename: (String) -> Bool = { _ in false }
    /// La modification est finie (renommée ou non) : le clavier retourne à la page.
    var onFinish: () -> Void = {}
    private var ancien: String?
    /// Avec ‹ › (fenêtre de Space). Sans (fenêtre de documents hors Space, Q202 : un document n'a pas d'historique), la
    /// pastille du titre suit le logo et le nom de SuperDown.
    let avecNavigation: Bool

    init(avecNavigation: Bool = true) {
        self.avecNavigation = avecNavigation
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: Self.hauteur))
        pastille.barre = self
        ContourPastille.applique(pastille)
        verre.cornerRadius = Self.hauteur / 2
        let contenu = NSView()
        verre.contentView = contenu
        titre.font = .systemFont(ofSize: 13, weight: .bold)
        titre.textColor = .labelColor
        titre.alignment = .center
        titre.lineBreakMode = .byTruncatingTail
        titre.cell?.usesSingleLineMode = true
        titre.focusRingType = .none
        titre.delegate = self
        titre.setAccessibilityIdentifier("PageTitle")
        // Le nom se coupe (par « … ») avant que la pastille ne dépasse sa largeur permise.
        titre.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for v in [verre, contenu, titre] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false }
        navigation.translatesAutoresizingMaskIntoConstraints = false
        addSubview(marque)
        addSubview(navigation)
        // La rangée, la pastille et les onglets sont placés à la main (`layout`) : leur place dépend de la colonne de
        // l'éditeur et du nombre d'onglets.
        addSubview(rangee)
        rangee.addSubview(pastille)
        addSubview(plus)
        pastille.addSubview(verre)
        contenu.addSubview(titre)
        pastille.addSubview(fermerActif)
        fermerActif.isHidden = true
        fermerActif.onClick = { [weak self] in guard let self else { return }; self.onCloseTab(self.actif) }
        plus.onClick = { [weak self] in self?.onNewTab() }
        plus.setAccessibilityIdentifier("NewTab")
        rangee.onScroll = { [weak self] in self?.placeOnglets() }
        decalage = navigation.leadingAnchor.constraint(equalTo: leadingAnchor)
        // Le champ à la largeur de son texte, sans dépasser les marges de la pastille.
        largeurChamp = titre.widthAnchor.constraint(equalToConstant: 100)
        largeurChamp.priority = .defaultHigh
        // Le centrage cède à la largeur du nom : il se décale avant de se couper.
        gaucheChamp = titre.leadingAnchor.constraint(greaterThanOrEqualTo: contenu.leadingAnchor, constant: Self.margeChamp)
        let centre = titre.centerXAnchor.constraint(equalTo: contenu.centerXAnchor)
        centre.priority = .defaultHigh - 1
        NSLayoutConstraint.activate([
            decalage,
            navigation.centerYAnchor.constraint(equalTo: centerYAnchor),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
            heightAnchor.constraint(equalToConstant: Self.hauteur),
            verre.leadingAnchor.constraint(equalTo: pastille.leadingAnchor),
            verre.trailingAnchor.constraint(equalTo: pastille.trailingAnchor),
            verre.topAnchor.constraint(equalTo: pastille.topAnchor),
            verre.bottomAnchor.constraint(equalTo: pastille.bottomAnchor),
            contenu.leadingAnchor.constraint(equalTo: verre.leadingAnchor),
            contenu.trailingAnchor.constraint(equalTo: verre.trailingAnchor),
            contenu.topAnchor.constraint(equalTo: verre.topAnchor),
            contenu.bottomAnchor.constraint(equalTo: verre.bottomAnchor),
            // Centré dans la pastille (2026-11-12) : avant, le champ, plus large que son texte d'environ 5 pt (sa marge
            // interne et sa marge d'alignement), le portait à gauche, et toute la place en trop était à droite (14 pt à
            // gauche, 19,5 à droite, mesuré sur la capture du propriétaire). Le champ ne dépasse pas les marges.
            centre,
            gaucheChamp,
            titre.trailingAnchor.constraint(lessThanOrEqualTo: contenu.trailingAnchor, constant: -Self.margeChamp),
            largeurChamp,
            titre.centerYAnchor.constraint(equalTo: contenu.centerYAnchor),
        ])
        // Sans ‹ › : retirées de la barre (cachées seulement, la capture du verre les montrait encore). Le décalage reste
        // un simple nombre lu par `placeOnglets`.
        if !avecNavigation { navigation.removeFromSuperview() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    func set(title: String) {
        guard ancien == nil else { return }
        titre.stringValue = title
        titre.setAccessibilityLabel(title)
        needsLayout = true
    }

    /// Extensible en largeur (la barre d'outils lui donne la place libre), de la hauteur des pastilles.
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: Self.hauteur) }

    /// La colonne de l'éditeur a bougé (carte latérale élargie, fenêtre redimensionnée) : ‹ › et le titre la suivent.
    func place(colonneMinX: CGFloat, colonneMaxX: CGFloat) {
        guard colonne?.minX != colonneMinX || colonne?.maxX != colonneMaxX else { return }
        colonne = (colonneMinX, colonneMaxX)
        needsLayout = true
    }

    /// Le nom affiché : pendant la modification, le texte tapé.
    private var nomAffiche: String { titre.currentEditor()?.string ?? titre.stringValue }

    /// La largeur que le nom demande pour se dessiner dans le champ : celle de sa cellule (la largeur intrinsèque du
    /// champ est plus petite de quelques points, et n'existe pas pendant la modification : la pastille retombait alors à
    /// ses marges) ; elle comprend la marge interne du champ, qui laisse aussi la place du curseur.
    func largeurDuNom() -> CGFloat {
        guard let mesure = titre.cell?.copy() as? NSCell else { return 0 }
        mesure.stringValue = nomAffiche
        return mesure.cellSize.width
    }

    /// La largeur du texte seul (sans la marge interne du champ) : la pastille en a la largeur, plus `marge` de chaque
    /// côté.
    func largeurDuTexte() -> CGFloat {
        NSAttributedString(string: nomAffiche, attributes: [.font: titre.font ?? .systemFont(ofSize: 13, weight: .bold)]).size().width
    }

    /// Le décalage et la largeur se calculent ici : la place de l'élément dans la barre d'outils n'est connue qu'une
    /// fois la barre mise en page. La pastille a la largeur du nom ; seule la place libre jusqu'au bouton + la limite, et
    /// seulement là le nom finit par « … » (ou défile pendant la modification). Avec d'autres onglets, la pastille est
    /// plafonnée et les onglets inactifs rapetissent, puis la rangée défile (`TabWidths`).
    override func layout() {
        super.layout()
        guard let window else { return }
        placeMarque(dans: window)
        if !avecNavigation {
            // Sans ‹ › : la pastille à `marge` du nom de SuperDown.
            let x = (marque.convert(marque.bounds, to: nil).maxX + Self.marge).rounded()
            if colonne?.minX != x { colonne = (x, x) }
        }
        guard let colonne else { return }
        let x0 = convert(NSPoint.zero, to: nil).x
        let voulu = max(0, (colonne.minX - x0).rounded())
        let champ = Self.paire(largeurDuNom())
        if abs(decalage.constant - voulu) > 0.5 || abs(largeurChamp.constant - champ) > 0.5 {
            decalage.constant = voulu
            largeurChamp.constant = champ
            // Tout de suite : marquer la vue pour plus tard la laissait à l'ancienne place jusqu'au prochain événement.
            super.layout()
        }
        placeOnglets()
    }

    /// Des largeurs paires : l'éditeur du champ arrondit au point entier la place du texte centré, et le champ est
    /// centré dans la pastille ; une largeur impaire décalait le nom d'un demi-point, voire d'un point.
    static func paire(_ w: CGFloat) -> CGFloat { (w / 2).rounded(.up) * 2 }

    /// La largeur que la pastille du titre voudrait : le nom et ses marges, la place du × comprise (même avec un seul
    /// onglet : la pastille ne change pas de taille quand on ferme l'autre).
    var largeurActif: CGFloat {
        Self.paire(largeurDuTexte()) + 2 * (Self.marge + Self.margeFermer)
    }

    /// Place la rangée (juste après ‹ ›), ses onglets selon leur largeur et le décalage, puis le bouton +.
    func placeOnglets() {
        guard colonne != nil else { return }
        let debut = decalage.constant
            + (avecNavigation ? PastilleNavigation.largeurs.retour + PastilleNavigation.largeurs.suivant + Self.ecartPastilles : 0)
        let place = max(0, bounds.width - debut - Self.ecartPlus - plus.frame.width)
        let naturelles = inactifs.map { PastilleOnglet.largeurNaturelle($0.titre) }
        let l = TabWidths.layout(active: largeurActif, inactive: naturelles, room: place)
        let visible = min(l.total, place)
        rangee.largeurContenu = l.total
        let cadreRangee = NSRect(x: debut, y: 0, width: visible, height: bounds.height)
        if rangee.frame != cadreRangee { rangee.frame = cadreRangee }
        // Les positions dans la rangée, avant le décalage.
        var x: CGFloat = 0
        var cadres: [ClosedRange<CGFloat>] = []
        var k = 0
        for i in onglets.indices {
            let w = i == actif ? l.active : l.inactive[k]
            if i != actif { k += 1 }
            cadres.append(x...(x + w))
            x += w + TabWidths.gap
        }
        if montrerActif, cadres.indices.contains(actif) {
            rangee.decalage = TabWidths.offset(showing: cadres[actif], current: rangee.decalage, room: visible, total: l.total)
            montrerActif = false
        }
        rangee.decalage = TabWidths.clamp(rangee.decalage, room: visible, total: l.total)
        k = 0
        for (i, c) in cadres.enumerated() {
            let gauche = c.lowerBound - rangee.decalage
            if i == actif {
                let f = NSRect(x: gauche, y: 0, width: c.upperBound - c.lowerBound, height: Self.hauteur)
                if pastille.frame != f { pastille.frame = f }
            } else {
                let v = inactifs[k]
                k += 1
                let f = NSRect(x: gauche, y: ((Self.hauteur - PastilleOnglet.hauteur) / 2).rounded(), width: c.upperBound - c.lowerBound, height: PastilleOnglet.hauteur)
                if v.frame != f { v.frame = f }
                // Hors de la partie visible de la rangée : cachée, elle n'est pas dessinée (pas de mémoire d'affichage).
                let dehors = f.maxX <= 0 || f.minX >= visible
                if v.isHidden != dehors { v.isHidden = dehors }
            }
        }
        let p = NSRect(x: rangee.frame.maxX + Self.ecartPlus, y: ((bounds.height - plus.frame.height) / 2).rounded(),
                       width: plus.frame.width, height: plus.frame.height)
        if plus.frame != p { plus.frame = p }
        let f = fermerActif.frame.size
        fermerActif.frame = NSRect(x: Self.xFermer, y: ((Self.hauteur - f.height) / 2).rounded(), width: f.width, height: f.height)
        majFermerActif()
    }

    /// Les onglets de la fenêtre : le nom de chacun (celui de l'onglet actif est le titre, posé par `set(title:)`) et
    /// l'onglet actif.
    func setTabs(_ noms: [String], actif nouvelActif: Int) {
        guard !noms.isEmpty else { return }
        let actifChange = nouvelActif != actif || noms.count != onglets.count
        onglets = noms
        actif = min(max(0, nouvelActif), noms.count - 1)
        let n = noms.count - 1
        while inactifs.count > n { inactifs.removeLast().removeFromSuperview() }
        while inactifs.count < n {
            let v = PastilleOnglet()
            rangee.addSubview(v, positioned: .below, relativeTo: pastille)
            inactifs.append(v)
        }
        var k = 0
        for (i, nom) in noms.enumerated() where i != actif {
            let v = inactifs[k]
            k += 1
            v.titre = nom
            v.onSelect = { [weak self] in self?.onSelectTab(i) }
            v.onClose = { [weak self] in self?.onCloseTab(i) }
        }
        if actifChange { montrerActif = true }
        majFermerActif()
        needsLayout = true
    }

    /// La souris entre ou sort de la pastille du titre.
    func survolePastille(_ oui: Bool) {
        survolActif = oui
        majFermerActif()
    }

    private func majFermerActif() {
        let montre = survolActif && onglets.count > 1 && !isEditing
        if fermerActif.isHidden == montre { fermerActif.isHidden = !montre }
    }

    /// Le logo 8 pt après le bouton vert, au milieu des boutons de la fenêtre (comme LowBrowser), au pixel près.
    private func placeMarque(dans window: NSWindow) {
        let milieu: CGFloat
        if let b = window.standardWindowButton(.closeButton), b.superview != nil {
            milieu = b.convert(NSPoint(x: 0, y: b.bounds.midY), to: self).y
        } else {
            milieu = bounds.midY
        }
        var x = MarqueApp.xSansBoutons
        if let vert = window.standardWindowButton(.zoomButton), vert.superview != nil, !vert.isHidden {
            x = vert.convert(vert.bounds, to: nil).maxX + MarqueApp.ecartBoutons
        }
        let gauche = convert(NSPoint(x: x, y: 0), from: nil).x
        let cadre = NSRect(x: gauche, y: milieu - MarqueApp.tailleLogo / 2, width: marque.frame.width, height: marque.frame.height)
        let aligne = backingAlignedRect(cadre, options: .alignAllEdgesNearest)
        if marque.frame != aligne { marque.frame = aligne }
    }

    var isEditing: Bool { ancien != nil }

    /// Double-clic : le nom devient modifiable, choisi en entier (sans l'extension d'un autre fichier).
    func beginEditing() {
        guard ancien == nil, let (nom, choix) = nomAModifier(), let window else { return }
        ancien = titre.stringValue
        majFermerActif()
        titre.stringValue = nom
        titre.isEditable = true
        titre.isSelectable = true
        window.makeFirstResponder(titre)
        titre.currentEditor()?.selectedRange = NSRange(location: 0, length: choix)
    }

    /// Fin de la modification : `rename` vrai pour renommer (Entrée, clic ailleurs), faux pour annuler (Échap).
    func endEditing(rename: Bool) {
        guard let avant = ancien else { return }
        let tape = titre.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        ancien = nil
        majFermerActif()
        titre.isEditable = false
        titre.isSelectable = false
        titre.abortEditing()
        titre.stringValue = avant
        if rename, let (nom, _) = nomAModifier(), !tape.isEmpty, tape != nom {
            _ = onRename(tape)
        }
        onFinish()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): endEditing(rename: true); return true
        case #selector(NSResponder.cancelOperation(_:)): endEditing(rename: false); return true
        default: return false
        }
    }

    /// Chaque caractère tapé : la pastille prend la largeur du nouveau texte, tout de suite.
    func controlTextDidChange(_ obj: Notification) {
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    /// Clic ailleurs : comme dans la barre latérale, le nom tapé est gardé.
    func controlTextDidEndEditing(_ obj: Notification) {
        if isEditing { endEditing(rename: true) }
    }
}

/// La pastille du titre. Au repos, elle reçoit elle-même les clics (le champ ne les voit pas) : un double-clic rend le
/// nom modifiable ; un simple clic la tire pour déplacer la fenêtre, comme le titre de macOS (le double-clic n'est donc
/// pas pris pour celui de la barre de titre, qui agrandirait la fenêtre). Pendant la modification, les clics vont au
/// champ.
final class PastilleTitre: NSView {
    weak var barre: TitreBarre?
    private var suivi: NSTrackingArea?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        ContourPastille.applique(self)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if barre?.isEditing == true { return super.hitTest(point) }
        guard frame.contains(point) else { return nil }
        if let fermer = barre?.fermerActif, !fermer.isHidden, fermer.frame.contains(convert(point, from: superview)) { return fermer }
        return self
    }

    /// Le × de l'onglet actif paraît au survol de la pastille.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let suivi { removeTrackingArea(suivi) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(a)
        suivi = a
    }

    override func mouseEntered(with event: NSEvent) { barre?.survolePastille(true) }
    override func mouseExited(with event: NSEvent) { barre?.survolePastille(false) }

    /// Le clic du milieu ferme l'onglet (comme les onglets inactifs).
    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2, let barre, barre.onglets.count > 1, !barre.isEditing else { return super.otherMouseDown(with: event) }
        barre.onCloseTab(barre.actif)
    }

    override func mouseDown(with event: NSEvent) {
        if barre?.isEditing == true { return super.mouseDown(with: event) }
        if event.clickCount >= 2 {
            barre?.beginEditing()
        } else if let window, window.isVisible {
            window.performDrag(with: event)
        }
    }
}
