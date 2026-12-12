import AppKit
import SuperDownCore

/// La rangée des onglets maison dans la barre du haut (issue #26, Q190) : un `NSView` qui coupe ce qui dépasse et
/// défile à l'horizontale (molette ou trackpad) quand les onglets, à leur largeur minimale, ne tiennent plus. Pas de
/// `NSScrollView` : la rangée n'a que quelques vues, placées par `TitreBarre.layout()` avec le décalage.
final class RangeeOnglets: NSView {
    /// Le décalage horizontal (0 : le premier onglet au bord gauche).
    var decalage: CGFloat = 0
    /// La largeur de tout le contenu (posée à chaque mise en page).
    var largeurContenu: CGFloat = 0
    /// Un défilement a eu lieu : la barre replace les onglets.
    var onScroll: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.tabGroup)
        setAccessibilityLabel(L("Tabs"))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override var isFlipped: Bool { false }

    /// Molette verticale ou glissement horizontal : la rangée défile (comme la barre d'onglets de Zed ou de Chrome).
    override func scrollWheel(with event: NSEvent) {
        guard largeurContenu > bounds.width + 0.5 else { return super.scrollWheel(with: event) }
        let d = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? -event.scrollingDeltaX : -event.scrollingDeltaY
        let k: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 8
        let nouveau = TabWidths.clamp(decalage + d * k, room: bounds.width, total: largeurContenu)
        guard nouveau != decalage else { return }
        decalage = nouveau
        onScroll?()
    }
}

/// Un onglet inactif : une petite pastille plus discrète que celle de l'onglet actif (pas de verre, un fond léger, le
/// nom en 12 pt gris). Clic : aller à l'onglet ; clic du milieu : le fermer ; × au survol (à gauche, comme Safari).
final class PastilleOnglet: NSView {
    static let hauteur: CGFloat = 28
    /// La place du nom au repos : il est centré, avec cette marge de chaque côté (`margeCoupe` quand il est coupé).
    static let marge: CGFloat = 24
    static let margeCoupe: CGFloat = 18
    /// Au survol, le × a sa propre place à gauche : le nom glisse après lui, avec cet écart (retour du propriétaire sur la
    /// 0.8.48 : le × était à 2 pt du nom, et dessus quand le nom était coupé). L'onglet garde sa largeur.
    static let xCroix: CGFloat = 6
    static let tailleCroix: CGFloat = 16
    static let ecartCroix: CGFloat = 6
    static let police = NSFont.systemFont(ofSize: 12, weight: .medium)

    /// Le ×, créé au premier survol seulement (la plupart des onglets ne sont jamais survolés : RAM).
    private(set) var croix: BoutonRond?
    var fermer: BoutonRond {
        if let croix { return croix }
        let b = BoutonRond(symbole: "xmark", taille: Self.tailleCroix, pointSize: 9, nom: L("Close Tab"))
        b.onClick = { [weak self] in self?.onClose?() }
        b.isHidden = true
        addSubview(b)
        croix = b
        needsLayout = true
        return b
    }
    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?
    private(set) var survol = false {
        didSet { if survol != oldValue { majSurvol() } }
    }
    private var suivi: NSTrackingArea?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: Self.hauteur))
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.cornerRadius = Self.hauteur / 2
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityIdentifier("Tab")
        majCouleurs()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    /// Le nom de l'onglet, dessiné par la vue elle-même (pas de champ de texte : quelques Ko de moins par onglet).
    var titre = "" {
        didSet {
            guard titre != oldValue else { return }
            toolTip = titre
            setAccessibilityLabel(titre)
            needsDisplay = true
        }
    }

    /// La place du nom dans la largeur : entre les marges au repos, après le × au survol. Les deux ont la même largeur :
    /// le nom glisse sans perdre une lettre, même à la largeur minimale.
    private var placeDuNom: (x: CGFloat, largeur: CGFloat) {
        (survol ? Self.xCroix + Self.tailleCroix + Self.ecartCroix : Self.margeCoupe, max(0, bounds.width - 2 * Self.margeCoupe))
    }

    /// Le nom centré, en gris (au survol : en couleur du texte, juste après le ×), fini par « … » s'il ne tient pas.
    override func draw(_ dirtyRect: NSRect) {
        let style = NSMutableParagraphStyle()
        style.alignment = survol ? .left : .center
        style.lineBreakMode = .byTruncatingTail
        let attributs: [NSAttributedString.Key: Any] = [.font: Self.police, .paragraphStyle: style,
                                                         .foregroundColor: survol ? NSColor.labelColor : NSColor.secondaryLabelColor]
        let texte = NSAttributedString(string: titre, attributes: attributs)
        let h = ceil(texte.size().height)
        let place = placeDuNom
        texte.draw(with: NSRect(x: place.x, y: ((bounds.height - h) / 2).rounded(), width: place.largeur, height: h),
                   options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    /// La largeur que l'onglet voudrait : son nom en entier, avec ses marges.
    static func largeurNaturelle(_ titre: String) -> CGFloat {
        let w = NSAttributedString(string: titre, attributes: [.font: police]).size().width
        return (w / 2).rounded(.up) * 2 + 2 * marge
    }

    override func layout() {
        super.layout()
        if let croix {
            let f = croix.frame.size
            croix.frame = NSRect(x: Self.xCroix, y: ((bounds.height - f.height) / 2).rounded(), width: f.width, height: f.height)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let suivi { removeTrackingArea(suivi) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(a)
        suivi = a
    }

    override func mouseEntered(with event: NSEvent) { survol = true }
    override func mouseExited(with event: NSEvent) { survol = false }

    /// Montre l'état de survol (aussi pour les rendus hors écran).
    func montreSurvol(_ oui: Bool) { survol = oui }

    private func majSurvol() {
        if survol { fermer.isHidden = false } else { croix?.isHidden = true }
        needsDisplay = true
        majCouleurs()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        majCouleurs()
        needsDisplay = true
    }

    private func majCouleurs() {
        let sombre = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let alpha: CGFloat = sombre ? (survol ? 0.14 : 0.08) : (survol ? 0.10 : 0.05)
        layer?.backgroundColor = (sombre ? NSColor.white : NSColor.black).withAlphaComponent(alpha).cgColor
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        if let croix, !croix.isHidden, croix.frame.contains(convert(point, from: superview)) { return croix }
        return self
    }

    override func mouseDown(with event: NSEvent) { onSelect?() }

    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2 { onClose?() } else { super.otherMouseDown(with: event) }
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?()
        return true
    }
}

/// Un petit bouton rond sans bordure (× d'un onglet, + de la rangée) : le symbole, et un fond léger au survol.
final class BoutonRond: NSView {
    let image = NSImageView()
    var onClick: (() -> Void)?
    private var survol = false {
        didSet { if survol != oldValue { majCouleurs() } }
    }
    private var suivi: NSTrackingArea?

    init(symbole: String, taille: CGFloat, pointSize: CGFloat, nom: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: taille, height: taille))
        wantsLayer = true
        layer?.cornerRadius = taille / 2
        image.image = NSImage(systemSymbolName: symbole, accessibilityDescription: nom)
        image.symbolConfiguration = .init(pointSize: pointSize, weight: .semibold)
        image.contentTintColor = .secondaryLabelColor
        image.frame = bounds
        image.autoresizingMask = [.width, .height]
        addSubview(image)
        toolTip = nom
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(nom)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let suivi { removeTrackingArea(suivi) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(a)
        suivi = a
    }

    override func mouseEntered(with event: NSEvent) { survol = true }
    override func mouseExited(with event: NSEvent) { survol = false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        majCouleurs()
    }

    private func majCouleurs() {
        let sombre = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        layer?.backgroundColor = survol ? (sombre ? NSColor.white : NSColor.black).withAlphaComponent(sombre ? 0.16 : 0.10).cgColor : nil
        image.contentTintColor = survol ? .labelColor : .secondaryLabelColor
    }

    override func hitTest(_ point: NSPoint) -> NSView? { isHidden || !frame.contains(point) ? nil : self }
    override func mouseDown(with event: NSEvent) {}
    /// Comme un bouton : l'action au relâchement, si la souris est encore dessus.
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }
}
