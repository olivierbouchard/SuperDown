import CoreGraphics

/// Issue #20 (captures floues) : la taille d'une image montrée à 100 % (double-clic, Q178), la fenêtre qui la montre,
/// et quand une image s'affiche pixel pour pixel (sans lissage). La taille dans la page est celle d'avant Q178
/// (Q180) : réduite à la largeur de la colonne si elle est plus large.
public enum ImageScale {
    /// La taille, en points, d'une image de `pixels` montrée à 100 % : 1 pixel d'image pour 1 pixel d'écran (comme
    /// Aperçu, « Actual Size », pour une capture), sur un écran d'échelle `backingScale` (2 sur Retina).
    public static func actualSize(pixels: CGSize, backingScale: CGFloat) -> CGSize {
        let s = max(backingScale, 1)
        return CGSize(width: pixels.width / s, height: pixels.height / s)
    }

    /// Part de l'écran que la fenêtre d'une image à 100 % prend au plus ; au-delà, sa vue défile.
    public static let viewerScreenFraction: CGFloat = 0.85
    /// Taille la plus petite de cette fenêtre (une icône de 16 px resterait sinon une fenêtre minuscule).
    public static let viewerMinimumSize = CGSize(width: 200, height: 100)

    /// La taille du contenu de la fenêtre qui montre une image de `image` points à 100 %, sur un écran dont la place
    /// utile fait `screen` points : l'image entière si elle tient dans 85 % de l'écran, sinon 85 % (la vue défile).
    public static func viewerContentSize(image: CGSize, screen: CGSize) -> CGSize {
        let w = min(image.width, (screen.width * viewerScreenFraction).rounded(.down))
        let h = min(image.height, (screen.height * viewerScreenFraction).rounded(.down))
        return CGSize(width: max(w.rounded(.up), viewerMinimumSize.width), height: max(h.rounded(.up), viewerMinimumSize.height))
    }

    /// L'image de `pixels` montrée sur `points` à l'échelle `scale` tombe-t-elle pixel pour pixel (à un pixel près,
    /// l'arrondi du décodage) ? Alors elle s'affiche sans lissage, qui la flouterait d'un demi-pixel quand elle ne
    /// tombe pas pile sur la grille de l'écran.
    public static func isOneToOne(pixels: CGSize, points: CGSize, scale: CGFloat) -> Bool {
        abs(points.width * scale - pixels.width) < 1 && abs(points.height * scale - pixels.height) < 1
    }
}
