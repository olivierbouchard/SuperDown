import AppKit
import SuperDownCore
import WebKit

/// La visionneuse de diagrammes Mermaid (Q216) : un `WKWebView` qui dessine le texte d'un diagramme avec mermaid.js
/// (12.4.1, MIT, dans les ressources), en lecture seule. WebKit n'existe que tant que la visionneuse montre un
/// diagramme : `release()` le ferme, et la mémoire de son processus est rendue. Pas de réseau (la page interdit tout
/// chargement, `MermaidPage`), aucune navigation (un lien ou un clic ne mène nulle part), pas de données gardées sur le
/// disque. Clair ou sombre comme la fenêtre ; redessiné quand l'apparence change.
public final class MermaidView: NSView {
    public private(set) var webView: WKWebView?
    public private(set) var source: String?
    /// Le dessin est fini : vrai s'il a réussi, faux si le texte a une erreur (montrée dans la vue).
    public var onRendered: ((Bool) -> Void)?
    private var drawnDark: Bool?

    /// Le script de Mermaid, lu à chaque création de la vue web (pas gardé en mémoire entre deux).
    static func script() -> String? {
        guard let url = Bundle.module.url(forResource: "mermaid.min", withExtension: "js") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    public func show(source: String) {
        self.source = source
        render()
    }

    var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    private func render() {
        guard let source else { return }
        let web = webView ?? makeWebView()
        drawnDark = isDark
        web.loadHTMLString(MermaidPage.html(source: source, dark: isDark), baseURL: nil)
    }

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.suppressesIncrementalRendering = true
        let content = WKUserContentController()
        if let js = Self.script() {
            content.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        content.add(MermaidMessages(view: self), name: "superdown")
        config.userContentController = content
        let web = WKWebView(frame: bounds, configuration: config)
        web.navigationDelegate = MermaidNavigation.shared
        web.setValue(false, forKey: "drawsBackground")
        web.autoresizingMask = [.width, .height]
        addSubview(web)
        webView = web
        return web
    }

    fileprivate func finished(_ ok: Bool) { onRendered?(ok) }

    /// Ferme WebKit : la vue web et son processus s'en vont.
    public func release() {
        guard let web = webView else { return }
        web.stopLoading()
        web.configuration.userContentController.removeAllScriptMessageHandlers()
        web.configuration.userContentController.removeAllUserScripts()
        web.removeFromSuperview()
        webView = nil
        drawnDark = nil
    }

    override public func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if webView != nil, drawnDark != isDark { render() }
    }
}

/// Les messages de la page (« ok » ou « error »), sans retenir la vue (le contrôleur de contenu retient son
/// destinataire).
private final class MermaidMessages: NSObject, WKScriptMessageHandler {
    weak var view: MermaidView?
    init(view: MermaidView) { self.view = view }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        view?.finished(message.body as? String == "ok")
    }
}

/// Aucune navigation : seule la page de la visionneuse se charge (`loadHTMLString`, adresse `about:blank`).
final class MermaidNavigation: NSObject, WKNavigationDelegate {
    static let shared = MermaidNavigation()

    static func allows(_ url: URL?, type: WKNavigationType) -> Bool {
        type == .other && (url?.absoluteString ?? "about:blank") == "about:blank"
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        decisionHandler(Self.allows(action.request.url, type: action.navigationType) ? .allow : .cancel)
    }
}

/// La fenêtre « Diagram » d'un bloc ```mermaid d'une page (bouton « View Diagram », Q216) : une seule pour toute
/// l'app, réutilisée ; fermée, WebKit s'en va.
public final class MermaidWindow: NSObject, NSWindowDelegate {
    public static let shared = MermaidWindow()
    public private(set) var window: NSWindow?
    public private(set) var view: MermaidView?

    /// Le bouton « View Diagram » d'un éditeur : la fenêtre devant dans l'app, jamais montrée pendant les tests.
    public static func showDiagram(_ source: String) {
        shared.show(source: source, front: AppDefaults.isApp)
    }

    /// Montre le diagramme `source` (sans le mettre devant si `front` est faux, pour les tests).
    public func show(source: String, front: Bool = true) {
        let w = window ?? makeWindow()
        view?.show(source: source)
        if front { w.makeKeyAndOrderFront(nil) }
    }

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: true)
        w.title = L("Diagram")
        w.isReleasedWhenClosed = false
        w.tabbingMode = .disallowed
        w.setFrameAutosaveName("SuperDownDiagram")
        w.center()
        let v = MermaidView(frame: w.contentLayoutRect)
        v.autoresizingMask = [.width, .height]
        w.contentView = v
        w.delegate = self
        window = w
        view = v
        return w
    }

    public func windowWillClose(_ notification: Notification) {
        view?.release()
        view = nil
        window = nil
    }
}

extension MermaidView {
    /// Le texte d'un fichier de diagramme, s'il se lit (UTF-8, 1 Mo au plus).
    static func text(of url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]), (values.fileSize ?? 0) <= 1_048_576,
              let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
