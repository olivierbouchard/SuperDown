import AppKit
import SuperDownCore

/// Les gestes sur un encadré (Q144) : clic sur l'icône (menu des cinq types), clic sur le chevron d'un encadré
/// repliable d'Obsidian (`[!note]-` replié à l'ouverture, `[!note]+` déplié). L'état replié n'est jamais écrit dans le
/// fichier : il vit ici, comme celui des blocs repliables (`toggleStates`).
extension EditorController {
    // MARK: Repli

    /// Après chaque analyse (`reanalyze`, qui garde le résultat) : retrouve les encadrés repliables, reprend leur état (à l'ouverture du
    /// fichier : celui du marqueur) et cache le corps des repliés. `full` : une analyse complète, quand une analyse
    /// reprise (partielle) gardait replié un encadré à déplier.
    func foldCallouts(_ a: Analysis, reset: Bool, full: () -> Analysis) -> Analysis {
        let folds = Callout.folds(in: a)
        let states = reset ? folds.map(\.startsCollapsed) : Callout.carry(calloutFolds, calloutStates, to: folds)
        calloutFolds = folds
        calloutStates = states
        guard !folds.isEmpty else { return a }
        return Callout.applyFolds(a, folds: folds, collapsed: states)
            ?? Callout.applyFolds(full(), folds: folds, collapsed: states) ?? a
    }

    /// Replie ou déplie l'encadré dont le titre est à la ligne `l` (clic sur le chevron). `false` : pas repliable.
    @discardableResult
    func toggleCalloutFold(line l: Int) -> Bool {
        guard let i = calloutFolds.firstIndex(where: { $0.line == l }), calloutStates.indices.contains(i) else { return false }
        calloutStates[i].toggle()
        restyleAll()
        textView.setSelectedRange(analysis.hidden.snap(textView.selectedRange()))
        return true
    }

    /// Déplie tout encadré replié dont le corps contient la sélection `r` (⌘F, Entrée, ⌘Z…). Ne remet rien en forme :
    /// rend `true` quand il faut le faire.
    func openCallouts(containing r: NSRange) -> Bool {
        guard calloutStates.contains(true) else { return false }
        let lines = analysis.lines
        var changed = false
        for (i, f) in calloutFolds.enumerated() where calloutStates[i] && f.endLine > f.line && f.endLine < lines.count {
            let bodyStart = lines.starts[f.line + 1]
            let bodyEnd = lines.contentEnds[f.endLine]
            let body = NSRange(location: bodyStart, length: max(0, bodyEnd - bodyStart))
            if (r.length == 0 && r.location >= bodyStart && r.location <= bodyEnd)
                || (r.length > 0 && NSIntersectionRange(r, body).length > 0) {
                calloutStates[i] = false
                changed = true
            }
        }
        return changed
    }

    // MARK: Changer de type

    /// Le menu de l'icône : les cinq types (icône et nom), le type actuel coché.
    func calloutTypeMenu(line l: Int) -> NSMenu {
        let menu = NSMenu()
        let current = analysis.styles.indices.contains(l) ? analysis.styles[l].callout : nil
        for k in CalloutKind.allCases {
            let item = NSMenuItem(title: NSLocalizedString(k.title, bundle: .module, comment: ""),
                                  action: #selector(chooseCalloutType(_:)), keyEquivalent: "")
            item.target = self
            item.tag = l
            item.representedObject = k.rawValue
            item.state = k == current ? .on : .off
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [CalloutStyle.color(k)]))
            item.image = NSImage(systemSymbolName: CalloutStyle.symbol(k), accessibilityDescription: nil)?
                .withSymbolConfiguration(config)
            menu.addItem(item)
        }
        return menu
    }

    @objc func chooseCalloutType(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let k = CalloutKind(rawValue: raw) else { return }
        retypeCallout(line: sender.tag, to: k)
    }

    /// Change le type de l'encadré de la ligne `l` : seul le mot du marqueur est réécrit, ⌘Z l'annule.
    @discardableResult
    func retypeCallout(line l: Int, to kind: CalloutKind) -> Bool {
        let sel = textView.selectedRange()
        guard var edit = Callout.retype(line: l, to: kind, caret: sel.location, in: analysis) else { return false }
        edit.selectionLength = sel.length
        apply(edit, scrollToCaret: false)
        return true
    }

    // MARK: Clic

    /// Un clic sur le titre d'un encadré : sur l'icône, le menu des types ; sur le chevron, replier ou déplier.
    /// `nil` : le clic n'est pas pour l'encadré.
    func calloutClick(at point: CGPoint, line l: Int, decoration d: BlockDecoration) -> Bool? {
        guard analysis.styles.indices.contains(l), analysis.styles[l].calloutFirst else { return nil }
        let x = point.x - textView.textContainerOrigin.x
        let padding = textView.textContainer?.lineFragmentPadding ?? 0
        let iconEnd = padding + d.textStart
        if x >= iconEnd - CalloutStyle.iconWidth - 2, x <= iconEnd - 2, let fragment = titleFragment(line: l),
           point.y - textView.textContainerOrigin.y <= fragment.layoutFragmentFrame.minY
               + (fragment.textLineFragments.first?.typographicBounds.maxY ?? fragment.layoutFragmentFrame.height) {
            let menu = calloutTypeMenu(line: l)
            let current = menu.items.first { $0.state == .on }
            presentCalloutMenu(menu, current, NSPoint(x: textView.textContainerOrigin.x + iconEnd - CalloutStyle.iconWidth,
                                                       y: point.y), textView)
            return true
        }
        if let rect = calloutChevronFrame(line: l), rect.insetBy(dx: -5, dy: -5).contains(point) {
            return toggleCalloutFold(line: l)
        }
        return nil
    }

    /// Le fragment de mise en page de la ligne `l`.
    func titleFragment(line l: Int) -> BlockLayoutFragment? {
        guard let lm = textView.textLayoutManager, let cs = lm.textContentManager as? NSTextContentStorage,
              let loc = cs.location(cs.documentRange.location, offsetBy: analysis.lines.starts[l]) else { return nil }
        return lm.textLayoutFragment(for: loc) as? BlockLayoutFragment
    }

    /// Le cadre du chevron de l'encadré de la ligne `l`, dans la zone de texte.
    func calloutChevronFrame(line l: Int) -> CGRect? {
        guard let f = titleFragment(line: l), let d = f.decoration, let r = f.calloutChevronRect(d) else { return nil }
        let o = textView.textContainerOrigin
        return r.offsetBy(dx: o.x + f.layoutFragmentFrame.minX, dy: o.y + f.layoutFragmentFrame.minY)
    }
}
