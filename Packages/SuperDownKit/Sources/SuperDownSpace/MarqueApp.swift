import AppKit

/// Le logo de SuperDown et son nom, à gauche de la barre du haut, après les boutons de la fenêtre (demande du
/// propriétaire, 2026-11-13 : « comme le LowBrowser »). Mesuré sur LowBrowser : le logo de l'app en 16 pt à 103 pt du
/// bord de la fenêtre, 6 pt d'écart, puis le nom en lettres de pixels (`MotPixel`) en cases de 1 pt, dans la couleur
/// du texte, sans ombre ni effet ; tout au milieu des boutons de la fenêtre. Les clics passent à la barre (ils
/// déplacent la fenêtre).
///
/// Plus gros que la 0.8.9 (retour du propriétaire : « tu as du lousse » entre les boutons de la fenêtre et le logo) :
/// le logo 8 pt après le bouton vert (au lieu de 24), en 18 pt, et les lettres à la taille de « LOW ». Avec la barre
/// latérale à 180 pt, le nom finit 8 pt avant ‹ ›, l'écart entre ‹ › et le titre : c'est la plus grande taille qui
/// tient (des cases de 0,875 pt feraient des traits de 3 ou 4 pixels, pas nets).
final class MarqueApp: NSView {
    /// Entre le bouton vert de la fenêtre et le bord du logo (l'image du logo a sa propre marge transparente : l'écart
    /// qui se voit est proche des 9 pt entre les boutons de la fenêtre).
    static let ecartBoutons: CGFloat = 8
    /// Le bord gauche du logo quand la fenêtre n'a pas ses boutons (plein écran) : 79 + 8.
    static let xSansBoutons: CGFloat = 87
    static let tailleLogo: CGFloat = 18
    static let ecart: CGFloat = 6

    let logo = NSImageView()
    let mot = MotPixel(texte: "SuperDown")

    init() {
        super.init(frame: .zero)
        logo.image = NSApp.applicationIconImage
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.setAccessibilityElement(false)
        addSubview(logo)
        addSubview(mot)
        let taille = mot.intrinsicContentSize
        setFrameSize(NSSize(width: Self.tailleLogo + Self.ecart + taille.width, height: Self.tailleLogo))
        logo.frame = NSRect(x: 0, y: 0, width: Self.tailleLogo, height: Self.tailleLogo)
        // Au demi-point près (un pixel à @2x) : les cases tombent alors sur les pixels.
        let y = ((Self.tailleLogo - taille.height) / 2 * 2).rounded(.down) / 2
        mot.frame = NSRect(x: Self.tailleLogo + Self.ecart, y: y, width: taille.width, height: taille.height)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Un mot en lettres de pixels, comme « LOW » dans LowBrowser (l'idée reprise, le dessin refait ici) : des capitales de
/// 7 × 9 cases (le M et le W de 9), des traits de deux cases, des coins biseautés, deux cases entre les lettres. Les
/// cases font 1 pt, comme dans LowBrowser (0,75 pt dans la 0.8.9). Chaque bord de case est arrondi au pixel : un trait
/// de deux cases fait 4 pixels à @2x.
final class MotPixel: NSView {
    static let cote: CGFloat = 1
    static let glyphes: [Character: [String]] = {
        let m = ["##.....##", "###...###", "####.####", "##.###.##", "##..#..##", "##.....##", "##.....##", "##.....##", "##.....##"]
        return [
            "S": [".######", "#######", "##.....", "######.", ".######", ".....##", ".....##", "#######", "######."],
            "U": ["##...##", "##...##", "##...##", "##...##", "##...##", "##...##", "##...##", "#######", ".#####."],
            "P": ["######.", "#######", "##...##", "#######", "######.", "##.....", "##.....", "##.....", "##....."],
            "E": ["#######", "#######", "##.....", "#####..", "#####..", "##.....", "##.....", "#######", "#######"],
            "R": ["######.", "#######", "##...##", "#######", "######.", "##.##..", "##..##.", "##...##", "##...##"],
            "D": ["######.", "#######", "##...##", "##...##", "##...##", "##...##", "##...##", "#######", "######."],
            "O": [".#####.", "#######", "##...##", "##...##", "##...##", "##...##", "##...##", "#######", ".#####."],
            "N": ["##...##", "###..##", "####.##", "##.####", "##..###", "##...##", "##...##", "##...##", "##...##"],
            "L": ["##.....", "##.....", "##.....", "##.....", "##.....", "##.....", "##.....", "#######", "#######"],
            "M": m,
            "W": m.reversed(),
        ]
    }()

    /// Les cases pleines d'un mot, depuis le coin haut gauche.
    struct Lettres: Equatable {
        struct Case: Hashable { let x: Int, y: Int }
        static let espace = 2
        let cases: Set<Case>
        let colonnes: Int
        let rangees = 9

        init(texte: String) {
            var cases = Set<Case>(), x = 0
            for dessin in texte.uppercased().compactMap({ MotPixel.glyphes[$0] }) {
                for (y, rangee) in dessin.enumerated() {
                    for (dx, c) in rangee.enumerated() where c == "#" { cases.insert(Case(x: x + dx, y: y)) }
                }
                x += dessin[0].count + Self.espace
            }
            self.cases = cases
            colonnes = max(0, x - Self.espace)
        }
    }

    let lettres: Lettres

    init(texte: String) {
        lettres = Lettres(texte: texte)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(texte)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override var isFlipped: Bool { true }
    /// La taille des lettres, arrondie au demi-point (un pixel à @2x) : le haut de la vue tombe alors sur un pixel, comme
    /// les bords des cases (6,75 pt de haut décalait tout d'un pixel).
    override var intrinsicContentSize: NSSize {
        func auDemiPoint(_ v: CGFloat) -> CGFloat { (v * 2).rounded(.up) / 2 }
        return NSSize(width: auDemiPoint(CGFloat(lettres.colonnes) * Self.cote), height: auDemiPoint(CGFloat(lettres.rangees) * Self.cote))
    }

    override func draw(_ dirtyRect: NSRect) {
        // La couleur du texte : blanc pur en sombre, noir en clair (mesuré sur « LOW » : 255, 255, 255).
        NSColor.textColor.setFill()
        let echelle = window?.backingScaleFactor ?? 2
        func auPixel(_ v: CGFloat) -> CGFloat { (v * echelle).rounded() / echelle }
        for c in lettres.cases {
            let x0 = auPixel(CGFloat(c.x) * Self.cote), x1 = auPixel(CGFloat(c.x + 1) * Self.cote)
            let y0 = auPixel(CGFloat(c.y) * Self.cote), y1 = auPixel(CGFloat(c.y + 1) * Self.cote)
            NSRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0).fill()
        }
    }
}

/// ‹ › dans leur propre pastille de verre, au bord gauche de la carte de la page (2026-11-13). Faite ici et non par la
/// barre d'outils : macOS place ses éléments « de navigation » juste après les boutons de la fenêtre, et ne relit pas la
/// largeur d'un élément, qui ne pourrait donc pas suivre la carte. Mêmes mesures que celle du système : 36 pt de haut,
/// ‹ sur 36 pt et › sur 37, le symbole en 17 pt moyen.
final class PastilleNavigation: NSView {
    static let largeurs: (retour: CGFloat, suivant: CGFloat) = (36, 37)
    static let symbole = NSImage.SymbolConfiguration(pointSize: 17, weight: .medium, scale: .medium)

    let verre = NSGlassEffectView()
    let retour: NSButton
    let suivant: NSButton

    init() {
        func bouton(_ symbole: String, _ nom: String) -> NSButton {
            let b = NSButton(image: NSImage(systemSymbolName: symbole, accessibilityDescription: nom) ?? NSImage(), target: nil, action: nil)
            b.isBordered = false
            b.imagePosition = .imageOnly
            b.symbolConfiguration = Self.symbole
            b.toolTip = nom
            b.setAccessibilityLabel(nom)
            b.isEnabled = false
            return b
        }
        retour = bouton("chevron.left", L("Back"))
        suivant = bouton("chevron.right", L("Forward"))
        super.init(frame: NSRect(x: 0, y: 0, width: Self.largeurs.retour + Self.largeurs.suivant, height: TitreBarre.hauteur))
        ContourPastille.applique(self)
        verre.cornerRadius = TitreBarre.hauteur / 2
        let contenu = NSView()
        verre.contentView = contenu
        for v in [verre, contenu, retour, suivant] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(verre)
        contenu.addSubview(retour)
        contenu.addSubview(suivant)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.largeurs.retour + Self.largeurs.suivant),
            heightAnchor.constraint(equalToConstant: TitreBarre.hauteur),
            verre.leadingAnchor.constraint(equalTo: leadingAnchor),
            verre.trailingAnchor.constraint(equalTo: trailingAnchor),
            verre.topAnchor.constraint(equalTo: topAnchor),
            verre.bottomAnchor.constraint(equalTo: bottomAnchor),
            contenu.leadingAnchor.constraint(equalTo: verre.leadingAnchor),
            contenu.trailingAnchor.constraint(equalTo: verre.trailingAnchor),
            contenu.topAnchor.constraint(equalTo: verre.topAnchor),
            contenu.bottomAnchor.constraint(equalTo: verre.bottomAnchor),
            retour.leadingAnchor.constraint(equalTo: contenu.leadingAnchor),
            retour.widthAnchor.constraint(equalToConstant: Self.largeurs.retour),
            suivant.leadingAnchor.constraint(equalTo: retour.trailingAnchor),
            suivant.widthAnchor.constraint(equalToConstant: Self.largeurs.suivant),
            retour.topAnchor.constraint(equalTo: contenu.topAnchor),
            retour.bottomAnchor.constraint(equalTo: contenu.bottomAnchor),
            suivant.topAnchor.constraint(equalTo: contenu.topAnchor),
            suivant.bottomAnchor.constraint(equalTo: contenu.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        ContourPastille.applique(self)
    }
}

/// Le contour des pastilles de la barre du haut, en mode clair seulement (2026-11-14) : sur la couleur unique du mode
/// clair (#F8F8F7, Q85), le verre de macOS ne se distinguait presque plus (3 sur 255 hors écran). Un trait fin (un
/// pixel à @2x) de la couleur du bord des cartes, posé sur notre vue autour du verre : le verre lui-même n'est pas
/// touché. En sombre, pas de contour.
enum ContourPastille {
    static func applique(_ v: NSView) {
        v.wantsLayer = true
        guard let couche = v.layer else { return }
        couche.cornerRadius = TitreBarre.hauteur / 2
        let sombre = v.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        couche.borderWidth = sombre ? 0 : 0.5
        v.effectiveAppearance.performAsCurrentDrawingAppearance { couche.borderColor = NSColor.separatorColor.cgColor }
    }
}
