import AppKit
import SuperDownCore

/// ⌘K : une petite bulle pour taper l'adresse d'un lien (vide : le lien est retiré). Dans un lien `[[…]]`, la
/// bulle a deux champs, la cible et le texte affiché. Le crayon au-dessus d'un lien ouvre la même bulle.
extension EditorController {
    /// `pasteboard` : une adresse seule dans le presse-papiers est proposée quand le curseur n'est pas dans un lien
    /// (Q152, comme Google Docs et Bear).
    public func editLink(pasteboard: NSPasteboard = .general) {
        let selection = textView.selectedRange()
        if documentKind.isMarkdown, !isRaw, analysis.lines.length == storage.length,
           let link = EditRules.wikiLink(at: selection.location, in: analysis),
           NSMaxRange(selection) <= link.content.upperBound {
            editWikiLink(link)
            return
        }
        let current = EditRules.linkURL(at: selection.location, in: analysis)
        guard current != nil || selection.length > 0 else { NSSound.beep(); return }
        let proposed = current == nil ? pasteboard.string(forType: .string).flatMap(Autolinks.single) : nil
        let field = NSTextField(string: current ?? proposed ?? "")
        field.placeholderString = localized("Paste or type a link")
        field.frame = NSRect(x: 10, y: 10, width: 300, height: 24)
        let content = FieldBubbleController(NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 44)), first: field)
        content.view.addSubview(field)
        let popover = NSPopover()
        popover.contentViewController = content
        popover.behavior = .transient
        let target = LinkFieldTarget { [weak self, weak popover] url in
            popover?.performClose(nil)
            guard let self else { return }
            self.linkURLField = nil
            self.linkPopover = nil
            let r = self.textView.selectedRange()
            if let edit = EditRules.setLink(url.trimmingCharacters(in: .whitespaces), selection: r, in: self.analysis) { self.apply(edit) }
        }
        field.target = target
        field.action = #selector(LinkFieldTarget.done(_:))
        field.cell?.sendsActionOnEndEditing = false
        objc_setAssociatedObject(popover, &LinkFieldTarget.key, target, .OBJC_ASSOCIATION_RETAIN)
        wikiLinkFields = nil
        linkURLField = field
        linkPopover = popover
        guard let window = textView.window else { return }
        // Ancrée sur le texte du lien (ou la sélection), comme la bulle des `[[…]]` : par `firstRect` (coordonnées de
        // l'écran), elle s'ouvrait loin du lien (essai n° 2).
        let anchor = selection.length > 0 ? selection : markdownLinkText(at: selection.location) ?? selection
        let rect = segmentRects(anchor).first ?? textView.convert(window.convertFromScreen(
            textView.firstRect(forCharacterRange: selection, actualRange: nil)), from: nil)
        present(popover, at: rect, focusing: field)
    }

    /// Montre une bulle à champ (lien, équation) sous `rect` ; le curseur ira dans `field` quand elle sera à l'écran
    /// (`FieldBubbleController`).
    func present(_ popover: NSPopover, at rect: NSRect, focusing field: NSTextField) {
        // Un cadre vide (le curseur : largeur nulle) fait prendre toute la vue pour ancre à `NSPopover` : la bulle
        // s'ouvrait en bas de la fenêtre (équation insérée par `/inline`, vu sur le second Mac). Au moins 1 pt de large.
        let anchor = NSIsEmptyRect(rect)
            ? NSRect(x: rect.midX - 0.5, y: rect.minY, width: 1, height: max(1, rect.height)) : rect
        if let presentBubble { presentBubble(popover, anchor) } else {
            popover.show(relativeTo: anchor, of: textView, preferredEdge: .maxY)
        }
    }
}

extension EditorController {
    /// Le crayon : seulement quand le curseur (sans sélection) est dans le texte d'un lien `[[…]]` ou d'un lien
    /// markdown `[texte](adresse)`, centré au-dessus de ce texte. Pas sur une adresse écrite telle quelle (Q152) : il
    /// surgirait pendant qu'on la tape.
    func updateLinkEditButton() {
        let r = textView.selectedRange()
        guard documentKind.isMarkdown, !isRaw, analysis.lines.length == storage.length, r.length == 0,
              let text = EditRules.wikiLink(at: r.location, in: analysis)?.content ?? markdownLinkText(at: r.location, bare: false),
              let first = segmentRects(text).first else {
            linkEditButton.isHidden = true
            return
        }
        let size = NSSize(width: 20, height: 18)
        linkEditButton.frame = NSRect(x: (first.midX - size.width / 2).rounded(), y: max(0, first.minY - size.height),
                                      width: size.width, height: size.height)
        linkEditButton.isHidden = false
        // Au premier plan : le titre de la page, ajouté à la zone de texte après lui, prenait le clic quand le crayon
        // d'un lien de la première ligne débordait sur lui (essai n° 2).
        if textView.subviews.last !== linkEditButton { textView.addSubview(linkEditButton, positioned: .above, relativeTo: nil) }
    }

    /// Le texte du lien markdown dont le texte contient la position `p` (sa fin comprise) ; `bare` : les adresses
    /// écrites telles quelles comptent aussi.
    func markdownLinkText(at p: Int, bare: Bool = true) -> NSRange? {
        analysis.spans.first {
            guard case .link = $0.style, NSLocationInRange(p, $0.range) || p == $0.range.upperBound else { return false }
            return bare || !analysis.isBareAutolink($0)
        }?.range
    }

    /// ⌘V d'une adresse seule sur une sélection : un lien `[sélection](adresse)` (Q152, `EditRules.pasteLink`), une
    /// seule étape d'annulation. `false` : collage ordinaire.
    public func pasteLink(from pb: NSPasteboard) -> Bool {
        guard documentKind.isMarkdown, !isRaw, textView.isEditable, analysis.lines.length == storage.length,
              let s = pb.string(forType: .string),
              let edit = EditRules.pasteLink(s, selection: textView.selectedRange(), in: analysis) else { return false }
        textView.breakUndoCoalescing()
        apply(edit)
        textView.breakUndoCoalescing()
        return true
    }

    /// Les cadres des lignes du passage `r` (dans la zone de texte), une fois mis en page.
    func segmentRects(_ r: NSRange) -> [NSRect] {
        guard let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage,
              let start = cs.location(cs.documentRange.location, offsetBy: r.location),
              let end = cs.location(start, offsetBy: r.length), let range = NSTextRange(location: start, end: end) else { return [] }
        lm.ensureLayout(for: range)
        let origin = textView.textContainerOrigin
        var rects: [NSRect] = []
        lm.enumerateTextSegments(in: range, type: .standard, options: []) { _, frame, _, _ in
            rects.append(frame.offsetBy(dx: origin.x, dy: origin.y))
            return true
        }
        return rects
    }

    @objc func editLinkFromButton(_ sender: Any?) { editLink() }

    /// La bulle d'un lien `[[…]]` : cible et texte ; Entrée dans l'un des deux champs réécrit seulement ce lien
    /// (une modification, défaite d'un seul ⌘Z).
    func editWikiLink(_ link: WikiLinkParts) {
        let targetLabel = NSTextField(labelWithString: localized("Page"))
        let textLabel = NSTextField(labelWithString: localized("Text"))
        let targetField = NSTextField(string: link.target)
        targetField.placeholderString = localized("Page name")
        let textField = NSTextField(string: link.text)
        textField.placeholderString = localized("Text shown")
        for (i, (label, field)) in [(targetLabel, targetField), (textLabel, textField)].enumerated() {
            let y = CGFloat(44 - i * 34)
            label.frame = NSRect(x: 10, y: y + 3, width: 60, height: 18)
            label.alignment = .right
            field.frame = NSRect(x: 76, y: y, width: 234, height: 24)
        }
        let content = FieldBubbleController(NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 78)), first: targetField)
        for v in [targetLabel, targetField, textLabel, textField] { content.view.addSubview(v) }
        let popover = NSPopover()
        popover.contentViewController = content
        popover.behavior = .transient
        let commit = LinkFieldTarget { [weak self, weak popover] _ in
            guard let self else { return }
            // Saisie refusée (elle casserait le lien) : bip, la bulle reste ouverte pour la corriger.
            if EditRules.wikiLinkInputRefused(target: targetField.stringValue, text: textField.stringValue) {
                self.beep()
                return
            }
            popover?.performClose(nil)
            self.wikiLinkFields = nil
            self.linkPopover = nil
            // Le lien n'a pas bougé depuis l'ouverture de la bulle : il est réécrit.
            guard self.analysis.lines.length == self.storage.length,
                  EditRules.wikiLink(at: link.content.location, in: self.analysis) == link,
                  let edit = EditRules.setWikiLink(link, target: targetField.stringValue, text: textField.stringValue) else { return }
            self.apply(edit)
        }
        for field in [targetField, textField] {
            field.target = commit
            field.action = #selector(LinkFieldTarget.done(_:))
            field.cell?.sendsActionOnEndEditing = false
        }
        objc_setAssociatedObject(popover, &LinkFieldTarget.key, commit, .OBJC_ASSOCIATION_RETAIN)
        wikiLinkFields = (targetField, textField)
        linkURLField = nil
        linkPopover = popover
        guard let window = textView.window else { return }
        let rect = segmentRects(link.content).first ?? textView.convert(window.convertFromScreen(
            textView.firstRect(forCharacterRange: link.content, actualRange: nil)), from: nil)
        present(popover, at: rect, focusing: targetField)
    }
}

/// Le contenu d'une bulle à champ (liens, équation). Défaut vu à l'écran (essai n° 2), la bulle d'un lien se
/// refermait aussitôt : le curseur était mis dans son champ pendant l'animation d'ouverture, ce qui passe par la
/// fenêtre de la page ; la zone de texte quittait l'édition, le champ recevait `textDidEndEditing` et envoyait son
/// action (« valider et fermer »). Désormais le curseur va dans le premier champ une fois la bulle à l'écran, et les
/// champs des liens n'envoient leur action que sur Entrée.
final class FieldBubbleController: NSViewController {
    let first: NSTextField

    init(_ view: NSView, first: NSTextField) {
        self.first = first
        super.init(nibName: nil, bundle: nil)
        self.view = view
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(first)
    }
}

final class LinkFieldTarget: NSObject {
    nonisolated(unsafe) static var key = 0
    let onDone: (String) -> Void
    init(_ onDone: @escaping (String) -> Void) { self.onDone = onDone }
    @objc func done(_ sender: NSTextField) { onDone(sender.stringValue) }
}
