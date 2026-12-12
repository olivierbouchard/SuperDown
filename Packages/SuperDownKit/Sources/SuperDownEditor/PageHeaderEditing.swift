import AppKit
import SuperDownCore
import UniformTypeIdentifiers

/// Écrire l'icône et la couverture de la page dans son en-tête YAML (`PageHeader`). Chaque geste est une seule
/// modification du canal unique : un seul ⌘Z le défait, et seule la ligne concernée du fichier change.
extension EditorController {
    /// Où se trouve l'image de couverture : un chemin relatif se lit depuis le dossier du `.md` (comme une image de la
    /// page), une adresse du web s'affiche sans rien copier.
    /// Une couverture du web n'est téléchargée que si le réglage Remote Images le permet (sinon le fond gris).
    public var pageCoverLocation: ImageLocation? {
        let location = pageCover.flatMap { ImageResolver.resolve($0, syntax: .markdown, page: documentURL) }
        if case .remote = location, !remoteImagesAllowed { return nil }
        return location
    }

    /// Met l'icône de la page (un emoji), ou la remplace.
    public func setPageIcon(_ emoji: String) {
        let icon = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !icon.isEmpty else { return }
        writeHeader(PageHeader.setting(.icon, to: icon, in: text, selection: textView.selectedRange()))
    }

    public func removePageIcon() {
        writeHeader(PageHeader.removing(.icon, in: text, selection: textView.selectedRange()))
    }

    /// Met l'image `file` en couverture : copiée dans le dossier de la page comme une image glissée, puis `cover:`
    /// écrit. Document jamais enregistré : on propose d'abord de l'enregistrer ; annulé ou pas une image, rien ne change.
    public func setPageCover(_ file: URL) {
        guard let page = documentURL else {
            saveBeforeAddingImages? { [weak self] saved in
                guard saved, let self, self.documentURL != nil else { return }
                self.setPageCover(file)
            }
            return
        }
        guard let path = try? ImageImport.storeCover(file, forPage: page) else {
            NSSound.beep()
            return
        }
        writeHeader(PageHeader.setting(.cover, to: path, in: text, selection: textView.selectedRange()))
    }

    /// Retire la couverture de l'en-tête ; le fichier image reste sur le disque (comme une image retirée de la page).
    public func removePageCover() {
        writeHeader(PageHeader.removing(.cover, in: text, selection: textView.selectedRange()))
    }

    /// Le sélecteur de fichier de « Add cover » : une image, par une feuille `NSOpenPanel` (les tests passent par
    /// `chooseImageFiles`, comme `/image`).
    public func chooseCover() {
        let done: ([URL]) -> Void = { [weak self] urls in
            guard let self, let url = urls.first else { return }
            self.setPageCover(url)
        }
        if let chooseImageFiles {
            chooseImageFiles([.image], done)
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = localized("Choose")
        panel.message = localized("Choose an image for the page cover.")
        if let window = textView.window {
            panel.beginSheetModal(for: window) { done($0 == .OK ? panel.urls : []) }
        } else {
            done(panel.runModal() == .OK ? panel.urls : [])
        }
    }

    /// Applique la modification de l'en-tête sans faire défiler la page. `nil` : rien à changer, ou champ qui n'est pas
    /// simple (on ne réécrit pas ce qu'on ne comprend pas).
    private func writeHeader(_ edit: Edit?) {
        guard let edit else { return }
        apply(edit, scrollToCaret: false)
    }
}
