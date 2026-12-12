import AppKit
import SuperDownCore

/// Une page qui finit par une image : le clic sous l'image met le curseur sur une nouvelle ligne vide dessous (issue
/// Gitea #2). Cette ligne n'existe d'abord que dans la zone de texte : le texte du document (`text`, ce qui s'écrit
/// dans le fichier) ne la contient pas, rien n'est signalé comme modifié. Elle devient réelle à la première frappe ;
/// si le curseur la quitte sans rien taper, elle disparaît.
extension EditorController {
    /// Clic au point `point` (repère de la zone de texte) : si le dernier bloc est une image et que le point est sous
    /// elle, ajoute la ligne provisoire et y met le curseur. `false` : le clic suit son cours ordinaire.
    @discardableResult
    func placeCaretBelowTrailingImage(at point: CGPoint) -> Bool {
        guard !isRaw, provisionalLine == nil, analysis.lines.length == storage.length,
              let image = trailingImageLine(), let rect = lineRect(image), point.y > rect.maxY else { return false }
        let ending = EditRules.lineEnding(in: analysis)
        // Après l'image : une ligne vide qui la sépare du texte à venir (cachée), puis la ligne du curseur.
        let added = analysis.lines.hasTerminator(image) ? ending : ending + ending
        let range = NSRange(location: storage.length, length: (added as NSString).length)
        storage.replaceCharacters(in: NSRange(location: storage.length, length: 0), with: added)
        provisionalLine = range
        textView.setSelectedRange(NSRange(location: storage.length, length: 0))
        DispatchQueue.main.async { [weak self] in self?.updatePlaceholder() }
        return true
    }

    /// La ligne de l'image si c'est le dernier bloc du document (suivie au plus de la ligne vide de fin de fichier).
    private func trailingImageLine() -> Int? {
        let lines = analysis.lines
        let last = lines.count - 1
        guard last >= 0 else { return nil }
        if analysis.styles[last].kind == .image { return last }
        guard last >= 1, analysis.styles[last].kind == .hidden, lines.contentEnds[last] == lines.starts[last],
              analysis.styles[last - 1].kind == .image else { return nil }
        return last - 1
    }

    /// Retire la ligne provisoire sans rien signaler (le texte du document redevient celui d'avant). Si `selectImage`,
    /// le curseur retourne sur l'image.
    func dropProvisionalLine(selectImage: Bool = false) {
        guard let range = provisionalLine else { return }
        provisionalLine = nil
        guard range.upperBound <= storage.length else { return }
        storage.replaceCharacters(in: range, with: "")
        if selectImage { textView.setSelectedRange(NSRange(location: storage.length, length: 0)) }
        updatePlaceholder()
    }
}
