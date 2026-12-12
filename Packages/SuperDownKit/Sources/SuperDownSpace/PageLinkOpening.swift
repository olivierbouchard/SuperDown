import AppKit
import SuperDownCore
import SuperDownEditor

extension SpaceWindowController {
    /// ⌘-clic sur `[texte](autre.md#titre)` (MD-7) : la page s'ouvre, montrée à ce titre. Titre absent : la page, en
    /// haut. Page pas encore ouverte (une question d'enregistrement est posée d'abord) : la page seulement, comme un
    /// résultat de recherche.
    func open(_ url: URL, atHeading anchor: String) {
        open(url)
        guard session?.url.standardizedFileURL == url.standardizedFileURL else { return }
        window?.makeFirstResponder(editor.textView)
        editor.scrollToHeading(anchor)
    }
}
