import AppKit
import SuperDownCore
import SuperDownEditor
import SuperDownSpace

/// Un fichier `.md` ouvert hors de tout Space. Le texte, sa lecture et son écriture à l'identique, l'enregistrement
/// automatique et les onglets maison (Q202) sont dans `DocumentTexte` (SuperDownSpace) ; ici, ce qui est propre à
/// l'app : images collées, impression, mise en page, versions.
class Document: DocumentTexte {
    /// Devient l'onglet actif : les images collées dans un document jamais enregistré demandent d'abord où l'enregistrer.
    override func attache(_ editor: EditorController) {
        super.attache(editor)
        editor.saveBeforeAddingImages = { [weak self] done in self?.saveBeforeAddingImages(done) ?? done(false) }
    }

    // MARK: Image collée dans un document jamais enregistré

    /// Les images se rangent dans un dossier à côté du fichier : un document jamais enregistré n'en a pas encore.
    /// La feuille d'enregistrement s'ouvre d'abord, avec un mot d'explication ; l'image est collée ensuite.
    private var imageSaveDone: ((Bool) -> Void)?

    private func saveBeforeAddingImages(_ done: @escaping (Bool) -> Void) {
        guard imageSaveDone == nil else { return done(false) }
        imageSaveDone = done
        runModalSavePanel(for: .saveOperation, delegate: self,
                          didSave: #selector(document(_:didSaveForImages:contextInfo:)), contextInfo: nil)
    }

    @objc private func document(_ document: NSDocument, didSaveForImages didSave: Bool, contextInfo: UnsafeMutableRawPointer?) {
        if didSave { editor?.documentURL = fileURL }
        let done = imageSaveDone
        imageSaveDone = nil
        done?(didSave && fileURL != nil)
    }

    override func prepareSavePanel(_ savePanel: NSSavePanel) -> Bool {
        if imageSaveDone != nil {
            savePanel.message = L("Save this document first: its images are kept in a folder next to it.")
        }
        return super.prepareSavePanel(savePanel)
    }

    // MARK: Impression et export en PDF (Q109)

    /// La page imprimée telle que l'éditeur la montre (`EditorController.printOperation`). File › Export as PDF…
    /// passe aussi par ici (NSDocument demande où écrire le PDF) : rien n'est écrit dans le `.md`.
    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        guard let editor else { throw CocoaError(.featureUnsupported) }
        let info = printInfo.copy() as! NSPrintInfo
        info.dictionary().addEntries(from: printSettings)
        return editor.printOperation(printInfo: info, title: displayName)
    }

    /// La mise en page (File › Page Setup…) est celle de toute l'app, comme dans les fenêtres de Space. NSDocument la
    /// garderait par document en la comptant comme une modification : le `.md` serait réenregistré pour rien.
    /// Elle est retenue d'un lancement à l'autre dans les préférences (`PageSetupMemory`, Q142).
    override var printInfo: NSPrintInfo {
        get { NSPrintInfo.shared }
        set {
            NSPrintInfo.shared = newValue
            PageSetupMemory.save(newValue)
        }
    }

    /// File › Page Setup… : le même panneau que dans un Space, sur la mise en page de toute l'app, retenue si on la
    /// valide ; le document n'est pas touché (rien n'est compté comme modification).
    override func runPageLayout(_ sender: Any?) {
        guard let window = windowForSheet else { return }
        PageSetupMemory.runSheet(on: window)
    }

    // MARK: Versions des pages (Q161)

    /// File › Page History… est réservé aux pages d'un Space ; un document seul a déjà Browse All Versions… de macOS.
    @objc func showPageHistory(_ sender: Any?) {}

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(SpaceWindowController.showPageHistory(_:)) {
            PageHistoryVisibility.updateVisibility(of: item, isSpace: false)
            return false
        }
        return super.validateMenuItem(item)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(SpaceWindowController.showPageHistory(_:)) {
            if let mi = item as? NSMenuItem {
                PageHistoryVisibility.updateVisibility(of: mi, isSpace: false)
            }
            return false
        }
        return super.validateUserInterfaceItem(item)
    }
}

// MARK: Fermeture automatique à l'ouverture d'un Space

extension Document: UntitledDocumentCandidate {
    var hasFileURL: Bool { fileURL != nil }
    var isEmpty: Bool { texte.isEmpty }
    var isEdited: Bool { isDocumentEdited }
    var canUndo: Bool { undoManager?.canUndo ?? false }
    var canRedo: Bool { undoManager?.canRedo ?? false }
    func closeDocument() { close() }
}


/// Un fichier enregistré seulement par ⌘S (Q93, Q96) : code, texte brut, ou fichier d'un volume réseau. macOS
/// demande à la fermeture s'il faut enregistrer les modifications.
final class ManualDocument: Document {
    nonisolated override class var autosavesInPlace: Bool { false }
}
