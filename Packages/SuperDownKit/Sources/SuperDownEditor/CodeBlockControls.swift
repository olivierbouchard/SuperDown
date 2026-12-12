import AppKit
import SuperDownCore

/// Une petite étiquette cliquable en haut à droite d'un bloc de code (le langage, « Copy ») : texte discret, fond
/// léger arrondi.
final class CodeBlockButton: NSButton {
    static let font = NSFont.systemFont(ofSize: 11, weight: .medium)

    convenience init() {
        self.init(frame: .zero)
        isBordered = false
        font = Self.font
        contentTintColor = .secondaryLabelColor
        wantsLayer = true
        layer?.cornerRadius = 4
        isHidden = true
        setButtonType(.momentaryChange)
    }

    /// Le titre, en gris discret (le titre d'un bouton sans bord prend sinon la couleur du texte).
    func setLabel(_ text: String) {
        title = text
        attributedTitle = NSAttributedString(string: text, attributes: [.font: Self.font,
                                                                       .foregroundColor: NSColor.secondaryLabelColor])
    }

    /// La largeur qui tient le titre, marges comprises.
    var fittingWidth: CGFloat {
        ceil((title as NSString).size(withAttributes: [.font: Self.font]).width) + 12
    }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor
    }

    override var wantsUpdateLayer: Bool { true }
}

/// Le langage d'un bloc de code (Q152, 7/11) : comme dans Notion, une étiquette en haut à droite du bloc, montrée au
/// survol ou quand le curseur est dans le bloc ; un clic ouvre le menu des langages, le choix ne réécrit que le mot
/// après les ``` (`CodeFence.setLanguage`), annulable d'un ⌘Z. À côté, « Copy » copie le code sans les clôtures.
/// Les blocs indentés (sans clôture) n'en ont pas.
extension EditorController {
    func setUpCodeBlockControls() {
        codeLanguageButton.target = self
        codeLanguageButton.action = #selector(showCodeLanguageMenu(_:))
        codeLanguageButton.toolTip = localized("Change the language")
        codeLanguageButton.setAccessibilityIdentifier("CodeLanguageButton")
        codeCopyButton.target = self
        codeCopyButton.action = #selector(copyCodeBlock(_:))
        codeCopyButton.setLabel(localized("Copy"))
        codeCopyButton.toolTip = localized("Copy the code")
        codeCopyButton.setAccessibilityIdentifier("CodeCopyButton")
        codeDiagramButton.target = self
        codeDiagramButton.action = #selector(viewCodeDiagram(_:))
        codeDiagramButton.setLabel(localized("View Diagram"))
        codeDiagramButton.toolTip = localized("Show this Mermaid diagram in a window")
        codeDiagramButton.setAccessibilityIdentifier("CodeDiagramButton")
        for b in [codeDiagramButton, codeCopyButton, codeLanguageButton] { textView.addSubview(b) }
    }

    /// Le bloc clôturé de la ligne `l`, si l'éditeur peut le montrer (page markdown hors mode brut, analyse à jour).
    private func codeFence(line l: Int) -> CodeFence? {
        guard documentKind.isMarkdown, !isRaw, analysis.lines.length == storage.length else { return nil }
        return CodeFence.at(line: l, in: analysis)
    }

    /// Le cadre du bloc (dans la zone de texte, toute la largeur de la colonne), une fois mis en page.
    func codeBlockFrame(_ f: CodeFence) -> NSRect? {
        let lines = analysis.lines
        guard let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage,
              let a = cs.location(cs.documentRange.location, offsetBy: lines.starts[f.visibleLines.lowerBound]),
              let b = cs.location(cs.documentRange.location, offsetBy: lines.starts[f.visibleLines.upperBound]),
              let end = cs.location(cs.documentRange.location, offsetBy: lines.contentEnds[f.visibleLines.upperBound]),
              let range = NSTextRange(location: a, end: end) else { return nil }
        lm.ensureLayout(for: range)
        guard let top = lm.textLayoutFragment(for: a) else { return nil }
        let bottom = lm.textLayoutFragment(for: b) ?? top
        let origin = textView.textContainerOrigin
        let width = textView.textContainer?.size.width ?? textView.bounds.width
        let y0 = origin.y + top.layoutFragmentFrame.minY
        let y1 = origin.y + max(bottom.layoutFragmentFrame.maxY, top.layoutFragmentFrame.maxY)
        return NSRect(x: origin.x, y: y0, width: width, height: max(0, y1 - y0))
    }

    /// La souris bouge sur la zone de texte : le bloc de code survolé montre son étiquette.
    func updateCodeBlockHover(at point: CGPoint) {
        var found: Int?
        if documentKind.isMarkdown, !isRaw, analysis.lines.length == storage.length,
           let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage {
            let origin = textView.textContainerOrigin
            if let fragment = lm.textLayoutFragment(for: CGPoint(x: point.x - origin.x, y: point.y - origin.y)) {
                let offset = cs.offset(from: cs.documentRange.location, to: fragment.rangeInElement.location)
                if let f = codeFence(line: analysis.lines.line(containing: offset)),
                   codeBlockFrame(f)?.contains(point) == true || codeControlsFrame?.contains(point) == true {
                    found = f.fenceLine
                }
            }
        }
        guard found != hoveredCodeFence else { return }
        hoveredCodeFence = found
        updateCodeBlockControls()
    }

    /// La souris quitte la page : seul le bloc du curseur garde son étiquette.
    func hideCodeBlockHover() {
        hoveredCodeFence = nil
        updateCodeBlockControls()
    }

    /// Le cadre de l'étiquette et de « Copy » ensemble, quand elles sont montrées.
    private var codeControlsFrame: NSRect? {
        guard !codeCopyButton.isHidden else { return nil }
        var frame = codeCopyButton.frame
        if !codeLanguageButton.isHidden { frame = frame.union(codeLanguageButton.frame) }
        if !codeDiagramButton.isHidden { frame = frame.union(codeDiagramButton.frame) }
        return frame
    }

    /// Place l'étiquette et « Copy » sur le bloc survolé, à défaut sur celui du curseur ; les cache sinon.
    func updateCodeBlockControls() {
        var fence: CodeFence?
        if let l = hoveredCodeFence { fence = codeFence(line: l) }
        if fence == nil, documentKind.isMarkdown, !isRaw, analysis.lines.length == storage.length {
            let r = textView.selectedRange()
            if r.location <= storage.length { fence = codeFence(line: analysis.lines.line(containing: r.location)) }
        }
        guard let f = fence, let frame = codeBlockFrame(f) else {
            codeControlsFence = nil
            codeLanguageButton.isHidden = true
            codeCopyButton.isHidden = true
            codeDiagramButton.isHidden = true
            return
        }
        codeControlsFence = f.fenceLine
        let name = f.choice == CodeLanguages.plainText ? localized("Plain text") : f.title
        if codeLanguageButton.title != name { codeLanguageButton.setLabel(name) }
        let height: CGFloat = 18, inset: CGFloat = 6
        let language = NSRect(x: frame.maxX - inset - codeLanguageButton.fittingWidth, y: frame.minY + 4,
                              width: codeLanguageButton.fittingWidth, height: height)
        codeLanguageButton.frame = language.integral
        codeCopyButton.frame = NSRect(x: language.minX - 4 - codeCopyButton.fittingWidth, y: language.minY,
                                      width: codeCopyButton.fittingWidth, height: height).integral
        codeLanguageButton.isHidden = !textView.isEditable
        codeCopyButton.isHidden = false
        codeDiagramButton.isHidden = !(f.isMermaid && onViewDiagram != nil)
        if !codeDiagramButton.isHidden {
            codeDiagramButton.frame = NSRect(x: codeCopyButton.frame.minX - 4 - codeDiagramButton.fittingWidth,
                                             y: language.minY, width: codeDiagramButton.fittingWidth, height: height).integral
        }
    }

    // MARK: Menu des langages

    /// Le menu des langages du bloc dont la ligne d'ouverture est `fenceLine` : les langages colorés par SuperDown,
    /// puis la liste courante (texte brut en tête) ; un mot inconnu en tête ; le choix actuel coché.
    func codeLanguageMenu(fenceLine: Int) -> NSMenu? {
        guard let f = codeFence(line: fenceLine), f.fenceLine == fenceLine else { return nil }
        let menu = NSMenu()
        let current = f.choice
        func add(_ title: String, _ choice: CodeLanguageChoice?) {
            let item = MenuAction.item(title) { [weak self] in
                guard let self, let choice else { return }
                self.setCodeLanguage(fenceLine: fenceLine, to: choice)
            }
            item.state = choice == current ? .on : .off
            menu.addItem(item)
        }
        if current == nil {
            add(f.word, nil)
            menu.addItem(.separator())
        }
        for c in CodeLanguages.highlighted { add(c.title, c) }
        menu.addItem(.separator())
        for c in CodeLanguages.others { add(c == CodeLanguages.plainText ? localized("Plain text") : c.title, c) }
        return menu
    }

    @objc func showCodeLanguageMenu(_ sender: Any?) {
        guard let l = codeControlsFence, let menu = codeLanguageMenu(fenceLine: l) else { return }
        let current = menu.items.first { $0.state == .on }
        let frame = codeLanguageButton.frame
        presentCodeLanguageMenu(menu, current, NSPoint(x: frame.minX, y: frame.minY), textView)
    }

    /// Change le langage du bloc : seul le mot après la clôture est réécrit, en une étape d'annulation. `false` :
    /// rien à changer.
    @discardableResult
    func setCodeLanguage(fenceLine: Int, to choice: CodeLanguageChoice) -> Bool {
        let sel = textView.selectedRange()
        guard textView.isEditable, let f = codeFence(line: fenceLine), f.fenceLine == fenceLine,
              var edit = f.setLanguage(choice, caret: sel.location) else { return false }
        edit.selectionLength = sel.length
        textView.breakUndoCoalescing()
        apply(edit, scrollToCaret: false)
        textView.breakUndoCoalescing()
        updateCodeBlockControls()
        return true
    }

    // MARK: View Diagram

    @objc func viewCodeDiagram(_ sender: Any?) {
        guard let l = codeControlsFence, let f = codeFence(line: l), f.isMermaid else { return }
        onViewDiagram?(f.content(in: analysis))
    }

    // MARK: Copy

    @objc func copyCodeBlock(_ sender: Any?) {
        guard let l = codeControlsFence, let f = codeFence(line: l) else { return }
        let pb = codeCopyPasteboard
        pb.clearContents()
        pb.setString(f.content(in: analysis), forType: .string)
        codeCopyButton.setLabel(localized("Copied"))
        updateCodeBlockControls()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            self.codeCopyButton.setLabel(self.localized("Copy"))
            self.updateCodeBlockControls()
        }
    }
}
