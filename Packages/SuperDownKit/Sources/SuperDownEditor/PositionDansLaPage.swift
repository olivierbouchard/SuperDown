import AppKit

/// La position dans la page d'un onglet inactif (onglets maison, Q190 et Q202) : la ligne en haut de la partie visible
/// (le caractère qui la commence et l'écart en points), retrouvée au retour même si le texte a changé de hauteur.
extension EditorController {
    /// Le caractère qui commence la ligne en haut de la partie visible, et l'écart entre le haut de cette ligne et le
    /// haut de la partie visible.
    public func ligneDuHaut() -> (location: Int, ecart: CGFloat)? {
        let tv = textView
        guard let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager, let clip = tv.enclosingScrollView?.contentView else { return nil }
        let y = clip.convert(clip.bounds.origin, to: tv).y - tv.textContainerOrigin.y
        guard let frag = tlm.textLayoutFragment(for: CGPoint(x: 0, y: max(0, y))) else { return nil }
        let location = tcm.offset(from: tcm.documentRange.location, to: frag.rangeInElement.location)
        return (location, y - frag.layoutFragmentFrame.minY)
    }

    /// Remet la sélection et la ligne du haut retenues (ramenées dans le texte s'il a raccourci).
    public func restaurePosition(selection: NSRange, haut: (location: Int, ecart: CGFloat)?) {
        let tv = textView
        let length = (tv.string as NSString).length
        let debut = min(selection.location, length)
        tv.setSelectedRange(NSRange(location: debut, length: min(selection.length, length - debut)))
        guard let haut, let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager,
              let scroll = tv.enclosingScrollView else { return }
        let start = tcm.documentRange.location
        guard let cible = tcm.location(start, offsetBy: min(haut.location, length)),
              let avant = NSTextRange(location: start, end: cible) else { return }
        tlm.ensureLayout(for: avant)
        guard let frag = tlm.textLayoutFragment(for: cible) else { return }
        let y = frag.layoutFragmentFrame.minY + haut.ecart + tv.textContainerOrigin.y
        let clip = scroll.contentView
        let point = tv.convert(NSPoint(x: 0, y: max(0, y)), to: clip)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: point.y))
        scroll.reflectScrolledClipView(clip)
    }
}
