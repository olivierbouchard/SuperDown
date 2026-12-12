import Foundation

/// Le défilement horizontal d'un tableau plus large que la colonne (issue #9) : le tableau glisse sous la colonne,
/// le reste de la page ne bouge pas. Le décalage est la largeur du tableau cachée à gauche ; rien n'est écrit dans
/// le texte.
public enum TableScroll {
    /// Le décalage permis : de 0 à la largeur du tableau moins la largeur visible (0 pour un tableau qui tient).
    public static func clamp(_ offset: CGFloat, content: CGFloat, visible: CGFloat) -> CGFloat {
        min(max(0, offset), max(0, content - visible))
    }

    /// Le décalage qui montre l'abscisse `x` (depuis le bord gauche du tableau) avec `margin` de chaque côté,
    /// en bougeant le moins possible.
    public static func reveal(_ x: CGFloat, offset: CGFloat, content: CGFloat, visible: CGFloat, margin: CGFloat) -> CGFloat {
        var o = clamp(offset, content: content, visible: visible)
        let m = min(margin, max(0, visible / 2))
        if x - o < m { o = x - m } else if x - o > visible - m { o = x - visible + m }
        return clamp(o, content: content, visible: visible)
    }

    /// La barre de défilement sous le tableau : le début et la largeur du curseur, depuis le bord gauche de la partie
    /// visible (la piste fait la largeur visible). `nil` pour un tableau qui tient.
    public static func thumb(offset: CGFloat, content: CGFloat, visible: CGFloat, minimum: CGFloat = 24)
        -> (x: CGFloat, width: CGFloat)? {
        guard content > visible, visible > 0 else { return nil }
        let width = min(visible, max(minimum, visible * visible / content))
        let o = clamp(offset, content: content, visible: visible)
        return ((visible - width) * o / (content - visible), width)
    }

    /// Le décalage quand le curseur de la barre a glissé de `dx` (le tableau bouge plus vite que le curseur).
    public static func offset(draggingThumbBy dx: CGFloat, from offset: CGFloat, content: CGFloat, visible: CGFloat,
                              minimum: CGFloat = 24) -> CGFloat {
        guard let t = thumb(offset: offset, content: content, visible: visible, minimum: minimum),
              visible - t.width > 0 else { return clamp(offset, content: content, visible: visible) }
        return clamp(offset + dx * (content - visible) / (visible - t.width), content: content, visible: visible)
    }
}
