import AppKit
import SuperDownCore
import SuperDownEditor

/// File › Page Setup…, Print… et Export as PDF… pour la page ouverte dans un Space (Q109). Les mêmes sélecteurs que
/// NSDocument (une fenêtre de Space n'a pas de document) ; la mise en page est celle de toute l'app
/// (`NSPrintInfo.shared`), comme pour un document seul, et retenue d'un lancement à l'autre (`PageSetupMemory`).
extension SpaceWindowController {
    @objc(printDocument:) public func printDocument(_ sender: Any?) {
        guard let session, let window else { return }
        let operation = editor.printOperation(printInfo: NSPrintInfo.shared, title: DocumentKind.displayName(for: session.url))
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    @objc(runPageLayout:) public func runPageLayout(_ sender: Any?) {
        guard let window else { return }
        PageSetupMemory.runSheet(on: window)
    }

    /// Le panneau d'export de macOS (nom de la page en `.pdf`, à côté de la page), puis le PDF.
    @objc(saveDocumentToPDF:) public func saveDocumentToPDF(_ sender: Any?) {
        guard let session, let window else { return }
        let panel = NSPDFPanel()
        panel.options = [.showsPaperSize, .showsOrientation]
        panel.defaultFileName = DocumentKind.displayName(for: session.url)
        let info = NSPDFInfo()
        info.url = session.url.deletingLastPathComponent().appendingPathComponent(panel.defaultFileName + ".pdf")
        info.paperSize = NSPrintInfo.shared.paperSize
        info.orientation = NSPrintInfo.shared.orientation
        panel.beginSheet(with: info, modalFor: window) { [weak self] ok in
            guard ok == NSApplication.ModalResponse.OK.rawValue, let url = info.url else { return }
            let page = (NSPrintInfo.shared.copy() as! NSPrintInfo)
            page.orientation = info.orientation
            page.paperSize = info.paperSize
            self?.exportPDF(to: url, printInfo: page, showsProgress: true)
        }
    }

    /// Écrit la page en PDF dans `url` : seul le PDF est écrit, jamais le `.md`. `showsProgress` : la barre d'AppKit
    /// pendant le dessin des pages (les tests n'ouvrent rien à l'écran).
    @discardableResult
    func exportPDF(to url: URL, printInfo: NSPrintInfo = NSPrintInfo.shared, showsProgress: Bool) -> Bool {
        guard let session else { return false }
        let info = printInfo.copy() as! NSPrintInfo
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        let operation = editor.printOperation(printInfo: info, title: DocumentKind.displayName(for: session.url))
        operation.showsPrintPanel = false
        operation.showsProgressPanel = showsProgress
        return operation.run()
    }
}
