import AppKit
import SuperDownCore

extension EditorController {
    /// Le curseur d'AppKit prend la hauteur de sa ligne. Deux lignes ont de la marge dans la leur : l'en-tête d'un
    /// tableau (la marge au-dessus du texte, `layoutRow`) et le trait `---`. Il y est ramené à la hauteur du texte
    /// courant, sans toucher à la mise en page (issue #22) : posé comme dans le corps du tableau, ou au milieu de la
    /// ligne du trait. `nil` : le rectangle `system` n'est pas celui d'une telle ligne entière, il reste.
    func textHeightInsertionRect(for system: NSRect) -> NSRect? {
        guard documentKind.isMarkdown, !isRaw, analysis.lines.length == storage.length else { return nil }
        let selection = textView.selectedRange()
        guard selection.length == 0 else { return nil }
        let start = analysis.lines.starts[analysis.lines.line(containing: selection.location)]
        guard start < storage.length,
              let d = storage.attribute(.superDownBlock, at: start, effectiveRange: nil) as? BlockDecoration else { return nil }
        let rule = d.style.kind == .rule
        guard rule || d.table?.first == true,
              let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage,
              let location = cs.location(cs.documentRange.location, offsetBy: start),
              let fragment = lm.textLayoutFragment(for: location),
              let line = fragment.textLineFragments.first?.typographicBounds else { return nil }
        let top = textView.textContainerOrigin.y + fragment.layoutFragmentFrame.minY + line.minY
        let height = EditorTheme.lineHeight(theme.body, multiple: 1.2)
        // La ligne entière seulement : ni un rectangle à moitié posé (origine, puis taille), ni le nôtre.
        guard line.height > height, abs(system.minY - top) < 1, abs(system.height - line.height) < 1 else { return nil }
        let free = line.height - height
        return NSRect(x: system.minX, y: top + (rule ? free / 2 : free), width: system.width, height: height)
    }
}
