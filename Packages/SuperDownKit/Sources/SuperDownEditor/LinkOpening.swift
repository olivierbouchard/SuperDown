import AppKit
import SuperDownCore

/// L'alerte de ⌘-clic sur un lien (décision Q99, audit SEC-1) : demander avant d'ouvrir, ou dire le refus.
public struct LinkAlert: Equatable {
    public enum Kind: Equatable { case confirm, refuse }

    public let kind: Kind
    /// L'adresse entière : le chemin d'un fichier, l'adresse telle quelle sinon.
    public let address: String

    public init(_ kind: Kind, _ url: URL) {
        self.kind = kind
        address = url.isFileURL ? url.path : url.absoluteString
    }

    public var message: String {
        switch kind {
        case .confirm: localized("Open this link?")
        case .refuse: localized("SuperDown doesn’t open apps or scripts")
        }
    }

    public var information: String {
        switch kind {
        case .confirm:
            address + "\n\n" + localized("This isn’t a web page or a page of this Space. Open it only if you trust where this document comes from.")
        case .refuse:
            address + "\n\n" + localized("This link leads to a program. To run it, open it yourself from the Finder.")
        }
    }

    func localized(_ key: String) -> String { NSLocalizedString(key, bundle: .module, comment: "") }
}

extension EditorController {
    /// ⌘-clic sur un lien `[texte](adresse)` : `LinkPolicy` décide ; le web et les pages du Space s'ouvrent tout de
    /// suite, le reste demande d'abord, une app ou un script jamais.
    public func openLink(_ link: String) {
        // `#titre` seul : un titre de cette page.
        if link.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#") {
            if let anchor = PageLinks.anchor(of: link) { scrollToHeading(anchor) }
            return
        }
        switch LinkPolicy.action(for: link, page: documentURL, spaceRoots: spaceRoots) {
        case .open(let url):
            openExternalURL(url)
        case .openPage(let url):
            // `autre.md#titre` : la page, montrée à ce titre (MD-7).
            if let anchor = PageLinks.anchor(of: link), let onOpenPageAt {
                onOpenPageAt(url, anchor)
            } else {
                onOpenPage?(url)
            }
        case .confirm(let url):
            showLinkAlert(LinkAlert(.confirm, url)) { [weak self] open in
                if open { self?.openExternalURL(url) }
            }
        case .refuse(let url):
            showLinkAlert(LinkAlert(.refuse, url)) { _ in }
        case .none:
            break
        }
    }

    /// L'alerte, en feuille sur la fenêtre de la page (ou remplacée par `presentLinkAlert`). `answer(true)` : ouvrir.
    func showLinkAlert(_ alert: LinkAlert, answer: @escaping (Bool) -> Void) {
        if let presentLinkAlert {
            presentLinkAlert(alert, answer)
            return
        }
        guard let window = textView.window else { return answer(false) }
        let a = NSAlert()
        a.messageText = alert.message
        a.informativeText = alert.information
        switch alert.kind {
        case .confirm:
            a.alertStyle = .warning
            let open = a.addButton(withTitle: alert.localized("Open"))
            let cancel = a.addButton(withTitle: alert.localized("Cancel"))
            // Retour annule : ouvrir demande un vrai choix.
            open.keyEquivalent = ""
            cancel.keyEquivalent = "\r"
        case .refuse:
            a.alertStyle = .critical
            a.addButton(withTitle: alert.localized("OK"))
        }
        a.beginSheetModal(for: window) { response in
            answer(alert.kind == .confirm && response == .alertFirstButtonReturn)
        }
    }
}
