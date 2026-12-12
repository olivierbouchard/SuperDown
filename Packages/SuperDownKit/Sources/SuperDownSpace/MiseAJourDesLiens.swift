import AppKit
import SuperDownCore
import SuperDownEditor

/// Les liens mis à jour après un renommage ou un déplacement dans la barre latérale (Q152, 2/11) : le calcul est dans
/// `LinkUpdates` (Core) ; ici, l'écriture des pages du disque, hors du fil principal, un déplacement à la fois et dans
/// l'ordre, et la modification du texte des pages ouvertes (dans l'éditeur, annulable, jamais écrites ici).
@MainActor final class LinkUpdater {
    /// Le résultat du passage sur le disque.
    struct DiskResult: Sendable {
        /// Les pages réécrites.
        var written: [URL] = []
        /// Les pages qui avaient un lien à changer mais n'ont pas pu l'être (protégées, illisibles, changées entre la
        /// lecture et l'écriture, erreur d'écriture).
        var failed: [URL] = []
    }

    /// Un seul passage à la fois, dans l'ordre des déplacements : le deuxième d'un renommage puis de son retour voit le
    /// disque déjà mis à jour par le premier.
    private nonisolated let queue = DispatchQueue(label: "SuperDown.LinkUpdater", qos: .utility)
    private(set) var running = 0
    var isBusy: Bool { running > 0 }

    /// Lance la mise à jour : la liste des pages et l'écriture des pages du disque (sauf `open`, les pages ouvertes,
    /// par leur chemin d'après), puis `done` sur le fil principal avec le calcul (pour les pages ouvertes) et le
    /// résultat. Rien (`done` non appelé) si le passage a été arrêté.
    func start(roots: [URL], moves: PageMoves, open: Set<String>, limit: Int = PageTypeIndex.scanLimit,
               done: @escaping @MainActor (LinkUpdates, DiskResult) -> Void) {
        running += 1
        queue.async {
            let ctx = LinkUpdates.prepare(roots: roots, moves: moves, limit: limit)
            let result = ctx.map { Self.updateFiles($0, skipping: open) } ?? DiskResult()
            onMainRunLoop {
                MainActor.assumeIsolated {
                    self.running -= 1
                    if let ctx { done(ctx, result) }
                }
            }
        }
    }

    /// Réécrit les pages du disque qui ont un lien à changer (sauf celles de `skipping`). Chaque page est lue puis
    /// écrite avec la coordination des fichiers ; juste avant d'écrire, le fichier est relu : changé entre-temps, il
    /// n'est pas touché (comme ENR-2). L'écriture garde tags, attributs, droits et date de création, et suit un lien
    /// symbolique (`PageSession.replaceContents`, ENR-4) ; la marque BOM et les fins de ligne restent. Une page
    /// protégée (droits, verrou du Finder, volume en lecture seule) n'est jamais écrite.
    nonisolated static func updateFiles(_ ctx: LinkUpdates, skipping: Set<String>) -> DiskResult {
        var result = DiskResult()
        for page in ctx.pages where !skipping.contains(PageMoves.key(page)) {
            autoreleasepool {
                switch rewrite(page, ctx) {
                case .unchanged: break
                case .written: result.written.append(page)
                case .failed: result.failed.append(page)
                }
            }
        }
        return result
    }

    enum Outcome { case unchanged, written, failed }

    /// `beforeWriting` : appelé entre la lecture et l'écriture (pour les tests : un autre programme change le fichier).
    nonisolated static func rewrite(_ page: URL, _ ctx: LinkUpdates, beforeWriting: () -> Void = {}) -> Outcome {
        guard let data = try? LibraryOperations.coordinateReading(page, { try Data(contentsOf: $0) }) else { return .unchanged }
        let bom = data.starts(with: [0xEF, 0xBB, 0xBF])
        guard let text = String(data: bom ? data.dropFirst(3) : data, encoding: .utf8), ctx.mightConcern(text, page: page)
        else { return .unchanged }
        let changes = ctx.changes(in: text, page: page)
        guard !changes.isEmpty else { return .unchanged }
        if PageSession.isWriteProtected(page) { return .failed }
        var out = Data(bom ? [0xEF, 0xBB, 0xBF] : [])
        out.append(Data(LinkUpdates.applying(changes, to: text).utf8))
        var changedMeanwhile = false
        beforeWriting()
        do {
            // Une modification du texte (pas un remplacement) : une fenêtre qui montre ce fichier le relit.
            try LibraryOperations.coordinateWriting(page, options: []) { u in
                guard (try? Data(contentsOf: u)) == data else {
                    changedMeanwhile = true
                    return
                }
                try PageSession.replaceContents(of: u.resolvingSymlinksInPath(), with: out)
            }
        } catch {
            return .failed
        }
        return changedMeanwhile ? .failed : .written
    }
}

/// Le petit avis « Updated links in 3 pages », en bas de la page, qui s'efface tout seul.
final class LinkUpdateNotice: NSView {
    let label = NSTextField(labelWithString: "")
    private var hideTimer: Timer?
    /// Combien de temps l'avis reste (secondes).
    static let duration: TimeInterval = 4

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
        ])
        isHidden = true
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        let sombre = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        (sombre ? NSColor(white: 0.20, alpha: 0.97) : NSColor(white: 0.99, alpha: 0.97)).setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    /// Le texte de l'avis : pages mises à jour, et pages qui n'ont pas pu l'être ; `nil` s'il n'y a rien à dire.
    static func message(updated: Int, failed: Int) -> String? {
        var parts: [String] = []
        if updated > 0 { parts.append(updated == 1 ? L("Updated links in 1 page") : String(format: L("Updated links in %d pages"), updated)) }
        if failed > 0 { parts.append(failed == 1 ? L("Couldn’t update links in 1 page") : String(format: L("Couldn’t update links in %d pages"), failed)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    func show(_ text: String) {
        label.stringValue = text
        setAccessibilityLabel(text)
        isHidden = false
        hideTimer?.invalidate()
        let t = Timer(timeInterval: Self.duration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.isHidden = true }
        }
        RunLoop.main.add(t, forMode: .common)
        hideTimer = t
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    func hide() {
        hideTimer?.invalidate()
        hideTimer = nil
        isHidden = true
    }
}

extension SpaceWindowController {
    /// Après un renommage ou un déplacement dans la barre latérale : met à jour les liens du Space qui menaient aux
    /// pages déplacées (Q152, 2/11), sauf si le réglage est coupé. Les pages ouvertes (dans toutes les fenêtres) ne
    /// sont pas écrites : leur texte change dans l'éditeur, comme une frappe (annulable, enregistré comme d'habitude).
    func updateLinks(from old: LibraryNode, to new: LibraryNode) {
        let windows = manager ?? .shared
        guard old.url.standardizedFileURL != new.url.standardizedFileURL else { return }
        guard windows.updatesLinks else {
            // Réglage coupé : les liens ne changent pas, mais leur gris (page absente) est regardé de nouveau.
            for c in [self] + windows.controllers.filter({ $0 !== self }) { c.editor.spacePagesMoved() }
            return
        }
        let roots = space.locations.map(\.url)
        let moves = PageMoves(from: old, to: new)
        guard !roots.isEmpty, moves.file != nil || moves.folder != nil else { return }
        let others = windows.controllers.filter { $0 !== self }
        let controllers = [self] + others
        let open = Set(controllers.compactMap { c in c.session.map { PageMoves.key(moves.newURL(forOld: $0.url) ?? $0.url) } })
        linkUpdater.start(roots: roots, moves: moves, open: open) { [weak self] ctx, result in
            var updated = result.written.count
            for c in controllers where c.applyLinkUpdates(ctx) { updated += 1 }
            guard let self else { return }
            if let text = LinkUpdateNotice.message(updated: updated, failed: result.failed.count) { self.page.linkNotice.show(text) }
            self.onLinksUpdated?(updated, result.failed.count)
        }
    }

    /// Change les liens de la page ouverte dans l'éditeur (un seul pas d'annulation) ; vrai si quelque chose a changé.
    func applyLinkUpdates(_ ctx: LinkUpdates) -> Bool {
        // Les pages ont bougé : le gris des liens (page absente) est regardé de nouveau, même sans lien à changer.
        editor.spacePagesMoved()
        guard let s = session, DocumentKind(url: s.url)?.isMarkdown == true, !s.isReadOnly else { return false }
        let pageURL = ctx.moves.newURL(forOld: s.url) ?? s.url
        let changes = ctx.changes(in: editor.text, page: pageURL)
        guard !changes.isEmpty else { return false }
        let tv = editor.textView
        let selection = tv.selectedRange()
        func shifted(_ at: Int) -> Int {
            var out = at
            for c in changes where c.range.upperBound <= at { out += (c.replacement as NSString).length - c.range.length }
            return out
        }
        let start = shifted(selection.location)
        let end = max(start, shifted(selection.upperBound))
        tv.breakUndoCoalescing()
        editor.apply(Edit(changes, caret: start, selectionLength: end - start), scrollToCaret: false)
        tv.breakUndoCoalescing()
        tv.undoManager?.setActionName(L("Update Links"))
        return true
    }
}
