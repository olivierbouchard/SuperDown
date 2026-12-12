import AppKit
import SuperDownCore
import SuperDownEditor

final class LockBanner: NSView {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let sombre = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        (sombre ? NSColor(srgbRed: 0.25, green: 0.22, blue: 0.12, alpha: 1)
                : NSColor(srgbRed: 1, green: 0.96, blue: 0.82, alpha: 1)).setFill()
        bounds.fill()
    }
}

/// La page ouverte : l'en-tête (icône, couverture, « Add icon » / « Add cover » au survol de la bande du haut) puis le
/// texte. Le nom du fichier n'est plus dans la page : il est dans la barre du haut, où il se modifie (Q67 à Q69). Sans
/// page : un mot et un bouton pour en créer une.
public final class PageViewController: NSViewController {
    public let editor: EditorController
    public let headerView: PageHeaderView
    /// Le nombre de mots en bas à droite de la page (Q152), caché d'office.
    public let wordCount: WordCountController
    /// Le plan du document au bord droit de la page (Q152, 6/11), montré d'office.
    public let outline: OutlineController
    /// La barre de mise en forme sur la sélection (Q152, 4/11), montrée d'office.
    public let formattingBar: FormattingBarController
    /// Les liens entrants, sous le texte (Q143).
    let backlinks = BacklinksSection()
    /// L'avis « Updated links in 3 pages » (Q152, 2/11), en bas au milieu, caché d'office.
    let linkNotice = LinkUpdateNotice()
    private var layingOutBacklinks = false
    private let empty = NSStackView()
    let lockBanner = LockBanner()
    let unlockButton = NSButton(title: L("Unlock"), target: nil, action: nil)
    let lockLabel = NSTextField(wrappingLabelWithString: "")
    private var bannerHeight: NSLayoutConstraint!
    private var labelBeforeButton: NSLayoutConstraint!
    private var labelAtEdge: NSLayoutConstraint!
    var onUnlock: (() -> Void)?
    /// La visionneuse d'un autre fichier : créée au premier fichier montré, libérée au retour à une page.
    private(set) var fileViewer: FileViewerView?
    var onNewPage: (() -> Void)?

    init(editor: EditorController, wordCountSettings: WordCountSettings = .shared, outlineSettings: OutlineSettings = .shared,
         formattingBarSettings: FormattingBarSettings = .shared) {
        self.editor = editor
        self.headerView = PageHeaderView(editor: editor)
        self.wordCount = WordCountController(editor: editor, settings: wordCountSettings)
        self.outline = OutlineController(editor: editor, settings: outlineSettings)
        self.formattingBar = FormattingBarController(editor: editor, settings: formattingBarSettings)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    public override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 600))
        let scroll = editor.scrollView
        scroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scroll)
        lockBanner.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(lockBanner)
        lockLabel.font = .systemFont(ofSize: 13, weight: .medium)
        lockLabel.textColor = .labelColor
        lockLabel.maximumNumberOfLines = 3
        lockLabel.translatesAutoresizingMaskIntoConstraints = false
        unlockButton.target = self
        unlockButton.action = #selector(unlockPage(_:))
        unlockButton.translatesAutoresizingMaskIntoConstraints = false
        lockBanner.addSubview(lockLabel)
        lockBanner.addSubview(unlockButton)
        bannerHeight = lockBanner.heightAnchor.constraint(equalToConstant: 0)
        labelBeforeButton = lockLabel.trailingAnchor.constraint(equalTo: unlockButton.leadingAnchor, constant: -12)
        labelAtEdge = lockLabel.trailingAnchor.constraint(equalTo: lockBanner.trailingAnchor, constant: -16)
        labelBeforeButton.isActive = true
        lockBanner.isHidden = true

        editor.onThemeChange = { [weak self] in self?.layoutHeader() }
        editor.textView.addSubview(headerView)
        editor.textView.verticalInset = headerView.textY
        editor.textView.onLayout = { [weak self] in self?.layoutHeader() }
        headerView.onMetricsChange = { [weak self] in
            guard let self else { return }
            self.editor.textView.verticalInset = self.headerView.textY
            self.layoutHeader()
        }
        editor.onPageHeaderChange = { [weak self] in
            self?.headerView.refresh()
        }
        editor.textView.addSubview(backlinks.view)
        editor.textView.onTextLayout = { [weak self] in self?.layoutBacklinks() }
        backlinks.onChange = { [weak self] in self?.layoutBacklinks() }

        let label = NSTextField(labelWithString: L("No page open"))
        label.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: 15)
        let button = NSButton(title: L("New Page"), target: self, action: #selector(newPage(_:)))
        empty.orientation = .vertical
        empty.spacing = 12
        empty.addArrangedSubview(label)
        empty.addArrangedSubview(button)
        empty.translatesAutoresizingMaskIntoConstraints = false
        empty.isHidden = true
        root.addSubview(empty)
        linkNotice.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(linkNotice)
        NSLayoutConstraint.activate([
            linkNotice.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            linkNotice.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            linkNotice.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -32),
            lockBanner.topAnchor.constraint(equalTo: root.topAnchor),
            lockBanner.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            lockBanner.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bannerHeight,
            lockLabel.leadingAnchor.constraint(equalTo: lockBanner.leadingAnchor, constant: 16),
            lockLabel.centerYAnchor.constraint(equalTo: lockBanner.centerYAnchor),
            unlockButton.trailingAnchor.constraint(equalTo: lockBanner.trailingAnchor, constant: -16),
            unlockButton.centerYAnchor.constraint(equalTo: lockBanner.centerYAnchor),
            scroll.topAnchor.constraint(equalTo: lockBanner.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            empty.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: root.centerYAnchor),
        ])
        view = root
        layoutHeader()
    }

    func layoutHeader() {
        let tv = editor.textView
        headerView.layoutHeader(inset: tv.textContainerInset.width, width: tv.bounds.width)
        layoutBacklinks()
    }

    /// Pose la section des liens entrants juste sous la dernière ligne, dans la colonne du texte, et lui garde la place
    /// au bas de la vue de texte (rien sans lien entrant).
    func layoutBacklinks() {
        guard !layingOutBacklinks else { return }
        layingOutBacklinks = true
        defer { layingOutBacklinks = false }
        let tv = editor.textView
        let v = backlinks.view
        let height = v.isHidden || !editor.documentKind.isMarkdown ? 0 : v.contentHeight
        tv.bottomAccessoryHeight = height
        guard height > 0 else { return }
        let end = tv.textLayoutManager?.usageBoundsForTextContainer.maxY ?? 0
        let inset = tv.textContainerInset.width
        let frame = NSRect(x: inset, y: tv.textContainerOrigin.y + end, width: max(0, tv.bounds.width - 2 * inset), height: height)
        if v.frame != frame { v.frame = frame }
    }

    /// Montre la page ouverte, ou l'état vide.
    func show(page hasPage: Bool) {
        releaseFileViewer()
        if !hasPage { showProtection(nil) }
        editor.scrollView.isHidden = !hasPage
        empty.isHidden = hasPage
        headerView.isHidden = !editor.documentKind.isMarkdown
        if !headerView.isHidden { headerView.refresh() }
        layoutHeader()
    }

    /// Montre un autre fichier à la place de la page (Quick Look ou page simple).
    func showFile(_ url: URL, choice: ViewerChoice) {
        showProtection(nil)
        editor.scrollView.isHidden = true
        empty.isHidden = true
        let viewer = fileViewer ?? makeFileViewer()
        viewer.show(url, choice: choice)
    }

    private func makeFileViewer() -> FileViewerView {
        let v = FileViewerView(frame: view.bounds)
        v.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: view.topAnchor),
            v.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            v.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        fileViewer = v
        return v
    }

    func releaseFileViewer() {
        guard let v = fileViewer else { return }
        v.release()
        v.removeFromSuperview()
        fileViewer = nil
    }

    @objc func newPage(_ sender: Any?) { onNewPage?() }
    @objc private func unlockPage(_ sender: Any?) { onUnlock?() }

    func showProtection(_ reason: PageSession.ProtectionReason?) {
        _ = view
        lockBanner.isHidden = reason == nil
        bannerHeight.constant = reason == nil ? 0 : 64
        unlockButton.isHidden = reason != .finderLocked
        labelBeforeButton.isActive = reason == .finderLocked
        labelAtEdge.isActive = reason != .finderLocked
        lockLabel.stringValue = reason == .finderLocked ? L("This page is locked in the Finder.") : L("This page is read-only due to permissions or a read-only volume.")
    }

}
