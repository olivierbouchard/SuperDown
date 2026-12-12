import AppKit

extension EditorController {
    /// Échap qui n'a rien à annuler dans la page (ni menu « / », ni glisser ⋮⋮, traités avant, ni bulle de lien ou
    /// d'équation affichée, ni frappe composée en cours) : rendu à l'app, qui ferme la recherche de la barre latérale
    /// (décision Q17). Si l'app n'en fait rien, Échap garde son effet ordinaire dans la zone de texte.
    func unusedEscape(_ selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)), linkPopover?.isShown != true,
              activeEquationPopover?.isShown != true, !textView.hasMarkedText() else { return false }
        return onUnusedEscape?() == true
    }
}
