import AppKit
import QuickLookUI
import SuperDownCore

/// « Open With » : les apps qui savent ouvrir un fichier, celle par défaut de macOS en tête.
enum OpenWith {
    static func menu(for url: URL) -> NSMenu {
        let workspace = NSWorkspace.shared
        let standard = workspace.urlForApplication(toOpen: url)
        var apps = workspace.urlsForApplications(toOpen: url).filter { $0 != standard }
        apps.sort { $0.deletingPathExtension().lastPathComponent.localizedStandardCompare($1.deletingPathExtension().lastPathComponent) == .orderedAscending }
        let menu = NSMenu()
        for app in ([standard].compactMap { $0 }) + apps {
            let name = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
            let m = NSMenuItem(title: app == standard ? String(format: L("%@ (default)"), name) : name,
                               action: #selector(SidebarMenuAction.run(_:)), keyEquivalent: "")
            let a = SidebarMenuAction { workspace.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) }
            m.target = a
            m.representedObject = a
            menu.addItem(m)
        }
        return menu
    }

    /// Le bouton « Open With… » : ses apps s'ouvrent en menu sous le bouton.
    @MainActor
    static func popUp(for url: URL, from button: NSView) {
        let menu = menu(for: url)
        guard menu.numberOfItems > 0 else {
            NSSound.beep()
            return
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 2), in: button)
    }
}

/// Un autre fichier, à la place de la page : l'aperçu Quick Look en lecture seule (une seule `QLPreviewView`, créée
/// au premier aperçu, réutilisée d'un fichier à l'autre), ou la page simple quand aucune visionneuse ne le couvre.
/// La barre du haut garde le bouton « Open With… ».
final class FileViewerView: NSView {
    private(set) var shownURL: URL?
    private(set) var previewView: QLPreviewView?
    private(set) var infoView: FileInfoView?
    /// La visionneuse de diagrammes Mermaid (Q216), seulement pendant qu'elle montre un fichier.
    private(set) var diagramView: MermaidView?
    private let bar = NSView()
    private let openWith = NSButton()

    override init(frame: NSRect) {
        super.init(frame: frame)
        openWith.title = L("Open With…")
        openWith.bezelStyle = .rounded
        openWith.controlSize = .small
        openWith.target = self
        openWith.action = #selector(openWithClicked(_:))
        openWith.translatesAutoresizingMaskIntoConstraints = false
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(openWith)
        addSubview(bar)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 34),
            openWith.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -14),
            openWith.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    /// Montre `url` : l'aperçu si `choice` le veut, sinon la page simple. Ce qui ne sert plus est libéré.
    func show(_ url: URL, choice: ViewerChoice) {
        shownURL = url
        // La page simple a ses propres boutons : la barre du haut ne sert qu'à l'aperçu.
        bar.isHidden = choice == .simplePage
        switch choice {
        case .quickLook:
            dropInfo()
            dropDiagram()
            let preview = previewView ?? makePreview()
            preview.previewItem = url as NSURL
        case .diagram:
            dropPreview()
            guard let text = MermaidView.text(of: url) else { return show(url, choice: .simplePage) }
            dropInfo()
            let diagram = diagramView ?? makeDiagram()
            diagram.show(source: text)
        case .simplePage:
            dropPreview()
            dropDiagram()
            let info = infoView ?? makeInfo()
            info.show(url)
        }
    }

    private func makePreview() -> QLPreviewView {
        let p = QLPreviewView(frame: .zero, style: .normal)!
        p.translatesAutoresizingMaskIntoConstraints = false
        addSubview(p)
        NSLayoutConstraint.activate([
            p.topAnchor.constraint(equalTo: bar.bottomAnchor),
            p.leadingAnchor.constraint(equalTo: leadingAnchor),
            p.trailingAnchor.constraint(equalTo: trailingAnchor),
            p.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        previewView = p
        return p
    }

    private func makeDiagram() -> MermaidView {
        let v = MermaidView()
        v.translatesAutoresizingMaskIntoConstraints = false
        addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: bar.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: leadingAnchor),
            v.trailingAnchor.constraint(equalTo: trailingAnchor),
            v.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        diagramView = v
        return v
    }

    private func dropDiagram() {
        diagramView?.release()
        diagramView?.removeFromSuperview()
        diagramView = nil
    }

    private func makeInfo() -> FileInfoView {
        let v = FileInfoView()
        v.translatesAutoresizingMaskIntoConstraints = false
        addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: bar.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: leadingAnchor),
            v.trailingAnchor.constraint(equalTo: trailingAnchor),
            v.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        infoView = v
        return v
    }

    private func dropPreview() {
        guard let p = previewView else { return }
        p.previewItem = nil
        // Quick Look n'accepte `close()` que pour une vue passée dans une fenêtre (sinon il s'arrête).
        if p.window != nil { p.close() }
        p.removeFromSuperview()
        previewView = nil
    }

    private func dropInfo() {
        infoView?.removeFromSuperview()
        infoView = nil
    }

    /// Libère tout ce que le fichier montré tenait (l'aperçu surtout).
    func release() {
        shownURL = nil
        dropPreview()
        dropInfo()
        dropDiagram()
    }

    @objc private func openWithClicked(_ sender: NSButton) {
        if let url = shownURL { OpenWith.popUp(for: url, from: sender) }
    }
}

/// La page simple d'un fichier sans visionneuse : son icône en grand, son nom, sa taille, et deux boutons.
final class FileInfoView: NSView {
    let iconView = NSImageView()
    let nameLabel = NSTextField(labelWithString: "")
    let sizeLabel = NSTextField(labelWithString: "")
    let openWithButton = NSButton()
    let showInFinderButton = NSButton()
    private var url: URL?

    override init(frame: NSRect) {
        super.init(frame: frame)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 128).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 128).isActive = true
        nameLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.isSelectable = true
        nameLabel.alignment = .center
        sizeLabel.textColor = .secondaryLabelColor
        sizeLabel.alignment = .center
        openWithButton.title = L("Open With…")
        openWithButton.target = self
        openWithButton.action = #selector(openWithClicked(_:))
        showInFinderButton.title = L("Show in Finder")
        showInFinderButton.target = self
        showInFinderButton.action = #selector(showInFinder(_:))
        for b in [openWithButton, showInFinderButton] { b.bezelStyle = .rounded }
        let buttons = NSStackView(views: [openWithButton, showInFinderButton])
        buttons.spacing = 10
        let stack = NSStackView(views: [iconView, nameLabel, sizeLabel, buttons])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.setCustomSpacing(18, after: sizeLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -20),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -48),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    func show(_ url: URL) {
        self.url = url
        iconView.image = NSWorkspace.shared.icon(forFile: url.path)
        nameLabel.stringValue = url.lastPathComponent
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        if values?.isRegularFile == true, let size = values?.fileSize {
            sizeLabel.stringValue = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        } else {
            sizeLabel.stringValue = ""
        }
        sizeLabel.isHidden = sizeLabel.stringValue.isEmpty
    }

    @objc private func openWithClicked(_ sender: NSButton) {
        if let url { OpenWith.popUp(for: url, from: sender) }
    }

    @objc private func showInFinder(_ sender: Any?) {
        if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}
