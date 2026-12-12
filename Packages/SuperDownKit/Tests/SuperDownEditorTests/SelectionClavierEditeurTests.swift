import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Une fenêtre jamais affichée qui se dit active, comme celle d'une page ouverte.
private final class FenetreActive: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

/// Q188 (suite de l'issue #25) : ⇧←, ⇧→, ⇧⌥←, ⇧⌥→, ⇧⌘←, ⇧⌘→ appuyées plusieurs fois prolongent la sélection depuis
/// le même bout fixe, aussi mêlées à ⇧↑ et ⇧↓. Avant, l'éditeur reposait la sélection après chaque pas (pour sauter
/// le texte caché) et AppKit, qui oublie alors le bout fixe, prenait le début de la sélection pour bout fixe.
@MainActor @Suite(.serialized) struct SelectionClavierEditeurTests {
    private func ouvrir(_ texte: String) -> (EditorController, NSWindow) {
        _ = NSApplication.shared
        let e = EditorController(text: texte, kind: .markdown)
        let w = FenetreActive(contentRect: NSRect(x: 0, y: 0, width: 800, height: 900), styleMask: [.titled],
                              backing: .buffered, defer: false)
        w.contentView = e.scrollView
        w.makeFirstResponder(e.textView)
        e.textView.layoutSubtreeIfNeeded()
        return (e, w)
    }

    private func touche(_ e: EditorController, _ selecteur: Selector, _ fois: Int = 1) {
        for _ in 0..<fois { e.textView.doCommand(by: selecteur) }
    }

    private func sel(_ e: EditorController) -> NSRange { e.textView.selectedRange() }

    private static let gauche = #selector(NSResponder.moveLeftAndModifySelection(_:))
    private static let droite = #selector(NSResponder.moveRightAndModifySelection(_:))
    private static let motGauche = #selector(NSResponder.moveWordLeftAndModifySelection(_:))
    private static let motDroite = #selector(NSResponder.moveWordRightAndModifySelection(_:))
    private static let debutLigne = #selector(NSResponder.moveToLeftEndOfLineAndModifySelection(_:))
    private static let finLigne = #selector(NSResponder.moveToRightEndOfLineAndModifySelection(_:))
    private static let haut = #selector(NSResponder.moveUpAndModifySelection(_:))
    private static let bas = #selector(NSResponder.moveDownAndModifySelection(_:))

    // MARK: ⇧← et ⇧→

    @Test func majGaucheProlongeLaSelection() {
        let (e, w) = ouvrir("aaaa bbbb cccc")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 12, length: 0))
        touche(e, Self.gauche)
        #expect(sel(e) == NSRange(location: 11, length: 1))
        touche(e, Self.gauche)
        #expect(sel(e) == NSRange(location: 10, length: 2))
        touche(e, Self.gauche)
        #expect(sel(e) == NSRange(location: 9, length: 3))
        touche(e, Self.droite)
        #expect(sel(e) == NSRange(location: 10, length: 2), "⇧→ réduit la sélection")
    }

    @Test func majDroiteProlongeLaSelection() {
        let (e, w) = ouvrir("aaaa bbbb cccc")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 2, length: 0))
        touche(e, Self.droite, 3)
        #expect(sel(e) == NSRange(location: 2, length: 3))
        touche(e, Self.gauche)
        #expect(sel(e) == NSRange(location: 2, length: 2), "⇧← réduit la sélection")
        touche(e, Self.gauche, 3)
        #expect(sel(e) == NSRange(location: 1, length: 1), "passe de l'autre côté du bout fixe")
    }

    /// À travers du texte caché (`**`) : chaque ⇧← prend un caractère visible de plus, la fin ne bouge pas.
    @Test func majGaucheATraversLeTexteCache() {
        let texte = "aaaa **bbbb** cccc"
        let (e, w) = ouvrir(texte)
        defer { _ = w }
        let n = (texte as NSString).length
        e.textView.setSelectedRange(NSRange(location: n, length: 0))
        let map = e.analysis.hidden
        var avant = sel(e)
        for i in 1...12 {
            touche(e, Self.gauche)
            let r = sel(e)
            #expect(r.upperBound == n, "pas \(i) : la fin reste le bout fixe")
            #expect(map.visibleIndex(r.location) == map.visibleIndex(avant.location) - 1, "pas \(i) : un caractère visible de plus")
            avant = r
        }
    }

    // MARK: ⇧⌥← et ⇧⌥→ (mot)

    @Test func majOptionProlongeMotParMot() {
        let (e, w) = ouvrir("aaaa bbbb cccc")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 14, length: 0))
        touche(e, Self.motGauche)
        #expect(sel(e) == NSRange(location: 10, length: 4))
        touche(e, Self.motGauche)
        #expect(sel(e) == NSRange(location: 5, length: 9))
        e.textView.setSelectedRange(NSRange(location: 0, length: 0))
        touche(e, Self.motDroite)
        #expect(sel(e) == NSRange(location: 0, length: 4))
        touche(e, Self.motDroite)
        #expect(sel(e) == NSRange(location: 0, length: 9))
    }

    // MARK: ⇧⌘← et ⇧⌘→ (début et fin de ligne)

    @Test func majCommandeApresMajFleche() {
        let (e, w) = ouvrir("aaaa bbbb cccc")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 12, length: 0))
        touche(e, Self.gauche)
        touche(e, Self.debutLigne)
        #expect(sel(e) == NSRange(location: 0, length: 12), "⇧← puis ⇧⌘← : jusqu'au début, depuis le même bout")
        e.textView.setSelectedRange(NSRange(location: 2, length: 0))
        touche(e, Self.droite)
        touche(e, Self.finLigne)
        #expect(sel(e) == NSRange(location: 2, length: 12), "⇧→ puis ⇧⌘→ : jusqu'à la fin")
        touche(e, Self.gauche)
        #expect(sel(e) == NSRange(location: 2, length: 11), "puis ⇧← réduit depuis la fin")
        e.textView.setSelectedRange(NSRange(location: 2, length: 0))
        touche(e, Self.droite)
        touche(e, Self.debutLigne)
        #expect(sel(e) == NSRange(location: 0, length: 2), "⇧→ puis ⇧⌘← : passe de l'autre côté du bout fixe")
        e.textView.setSelectedRange(NSRange(location: 12, length: 0))
        touche(e, Self.gauche)
        touche(e, Self.finLigne)
        #expect(sel(e) == NSRange(location: 12, length: 2), "⇧← puis ⇧⌘→")
    }

    /// ⇧⌥↑ et ⇧⌥↓ (paragraphe) après ⇧← ou ⇧→.
    @Test func majOptionHautBasApresMajFleche() {
        let (e, w) = ouvrir("aaaa\n\nbbbb cccc\n\ndddd")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 11, length: 0))
        touche(e, Self.gauche)
        touche(e, #selector(NSResponder.moveParagraphBackwardAndModifySelection(_:)))
        #expect(sel(e) == NSRange(location: 6, length: 5), "⇧← puis ⇧⌥↑ : début du paragraphe, la fin reste")
        e.textView.setSelectedRange(NSRange(location: 8, length: 0))
        touche(e, Self.droite)
        touche(e, #selector(NSResponder.moveParagraphForwardAndModifySelection(_:)))
        #expect(sel(e) == NSRange(location: 8, length: 7), "⇧→ puis ⇧⌥↓ : fin du paragraphe, le début reste")
    }

    // MARK: Mêlées à ⇧↑ et ⇧↓

    @Test func majGauchePuisMajHaut() {
        let (e, w) = ouvrir("xxxxxxxx\n\nxxxxxxxx")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 16, length: 0))
        touche(e, Self.gauche)
        #expect(sel(e) == NSRange(location: 15, length: 1))
        touche(e, Self.haut)
        #expect(sel(e) == NSRange(location: 5, length: 11), "⇧↑ monte le début, la fin reste")
    }

    @Test func majHautPuisMajGauche() {
        let (e, w) = ouvrir("xxxxxxxx\n\nxxxxxxxx")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 16, length: 0))
        touche(e, Self.haut)
        #expect(sel(e) == NSRange(location: 6, length: 10))
        touche(e, Self.gauche)
        #expect(sel(e) == NSRange(location: 5, length: 11))
        touche(e, Self.droite, 2)
        #expect(sel(e) == NSRange(location: 7, length: 9))
    }

    @Test func majBasPuisMajDroitePuisMajBas() {
        let (e, w) = ouvrir("xxxxxxxx\n\nxxxxxxxx\n\nxxxxxxxx")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 2, length: 0))
        touche(e, Self.bas)
        #expect(sel(e) == NSRange(location: 2, length: 10))
        touche(e, Self.droite)
        #expect(sel(e) == NSRange(location: 2, length: 11))
        touche(e, Self.bas)
        #expect(sel(e) == NSRange(location: 2, length: 21), "colonne 3 de la ligne d'en dessous")
    }

    /// Une sélection posée d'ailleurs (souris, recherche) : AppKit fait le premier pas avec son bout fixe, la suite
    /// le garde.
    @Test func selectionVenueDAilleurs() {
        let (e, w) = ouvrir("aaaa bbbb cccc")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 5, length: 4))
        touche(e, Self.droite)
        touche(e, Self.droite)
        #expect(sel(e) == NSRange(location: 5, length: 6))
    }

    // MARK: La barre de mise en forme

    /// La barre montrée sur la sélection la suit d'un appui à l'autre, sans se fermer ni attendre : aucune sélection
    /// intermédiaire (curseur seul) n'est posée en chemin.
    @Test func laBarreSuitLaSelectionSansSeFermer() throws {
        let (e, w) = ouvrir("xxxx xxxx\n\nxxxx xxxx\n\nxxxx xxxx")
        defer { _ = w }
        let c = FormattingBarController(editor: e, settings: FormattingBarSettings(defaults: AppDefaults.temporary()))
        c.isMouseDown = { false }
        e.finishStyling()
        e.textView.setSelectedRange(NSRange(location: 1, length: 2))
        c.flush()
        try #require(c.isVisible)
        var fermetures = 0
        let suivi = NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification,
                                                          object: e.textView, queue: nil) { _ in
            MainActor.assumeIsolated { if e.textView.selectedRange().length == 0 { fermetures += 1 } }
        }
        defer { NotificationCenter.default.removeObserver(suivi) }
        for (s, nom) in [(Self.droite, "⇧→"), (Self.bas, "⇧↓"), (Self.gauche, "⇧←"), (Self.bas, "⇧↓"), (Self.haut, "⇧↑"),
                         (Self.motDroite, "⇧⌥→"), (Self.finLigne, "⇧⌘→")] {
            touche(e, s)
            #expect(c.isVisible && !c.isPending, "\(nom)")
        }
        #expect(fermetures == 0, "jamais de curseur seul en chemin")
    }

    // MARK: Le vrai clavier

    private func fleche(_ e: EditorController, _ w: NSWindow, gauche: Bool, _ autres: NSEvent.ModifierFlags) throws {
        let flags: NSEvent.ModifierFlags = autres.union([.shift, .function, .numericPad])
        let c = String(UnicodeScalar(gauche ? 0xF702 : 0xF703)!)
        let ev = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                               windowNumber: w.windowNumber, context: nil, characters: c,
                                               charactersIgnoringModifiers: c, isARepeat: false,
                                               keyCode: gauche ? 123 : 124))
        e.textView.keyDown(with: ev)
    }

    @Test func lesTouchesDuClavier() throws {
        let (e, w) = ouvrir("aaaa bbbb cccc")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 12, length: 0))
        try fleche(e, w, gauche: true, [])
        try fleche(e, w, gauche: true, [])
        #expect(sel(e) == NSRange(location: 10, length: 2), "⇧← ⇧←")
        try fleche(e, w, gauche: true, .option)
        #expect(sel(e) == NSRange(location: 5, length: 7), "⇧⌥←")
        try fleche(e, w, gauche: true, .command)
        #expect(sel(e) == NSRange(location: 0, length: 12), "⇧⌘←")
        try fleche(e, w, gauche: false, .option)
        #expect(sel(e) == NSRange(location: 4, length: 8), "⇧⌥→ réduit depuis le début")
    }
}
