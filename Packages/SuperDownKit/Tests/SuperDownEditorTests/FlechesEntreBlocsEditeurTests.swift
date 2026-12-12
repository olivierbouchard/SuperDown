import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Une fenêtre jamais affichée qui se dit active, comme celle d'une page ouverte.
private final class FenetreActive: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

/// Un bloc de chaque sorte, entre deux paragraphes : ↑ et ↓ doivent passer par chacune de ses lignes visibles.
nonisolated private let blocs: [(nom: String, texte: String)] = [
    ("paragraphe", "yyyyyyyy yyyy"),
    ("paragraphe sur deux lignes", "yyyyyyyy yyyy\nzzzzzzzz zzzz"),
    ("titre", "# Titre du bloc"),
    ("sous-titre", "### Titre du bloc"),
    ("liste", "- premier point\n- second point"),
    ("liste numérotée", "1. premier point\n2. second point"),
    ("cases à cocher", "- [ ] premier point\n- [x] second point"),
    ("sous-liste", "- premier point\n  - second point"),
    ("citation", "> une citation\n> sur deux lignes"),
    ("encadré", "> [!NOTE]\n> un encadré ici"),
    ("encadré replié", "> [!note]- Titre replié\n> caché dedans"),
    ("code", "```\nlet x = 1\nlet y = 2\n```"),
    ("code avec langage", "```swift\nlet x = 1\n```"),
    ("tableau", "| a | b |\n|---|---|\n| c | d |\n| e | f |"),
    ("trait", "---"),
    ("image", "![](absente.png)"),
    ("bloc replié", "<details>\n<summary>Titre plié</summary>\n\ncaché dedans\n\n</details>"),
    ("bloc déplié", "<details open>\n<summary>Titre déplié</summary>\n\nvisible dedans\n\n</details>"),
    ("ligne vide visible", "yyyyyyyy\n\n\n\nzzzzzzzz"),
    ("équation", "$$\nx^2\n$$"),
]

/// Issue Gitea #25 : ↑ et ↓ passent d'un bloc au bloc voisin, en sautant les lignes cachées (ligne vide qui sépare
/// deux blocs, clôtures, blocs repliés), et gardent la colonne visée.
@MainActor @Suite(.serialized) struct FlechesEntreBlocsEditeurTests {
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

    private func curseur(_ e: EditorController) -> Int { e.textView.selectedRange().location }

    private func ligne(_ e: EditorController, _ p: Int) -> Int {
        e.analysis.lines.line(containing: min(p, max(e.analysis.lines.length - 1, 0)))
    }

    /// Les lignes que l'on voit (ni ligne vide cachée, ni clôture, ni contenu replié).
    private func lignesVisibles(_ e: EditorController) -> [Int] {
        e.analysis.styles.indices.filter { e.analysis.styles[$0].kind != .hidden }
    }

    /// L'abscisse du curseur posé en `p`, dans la zone de texte.
    private func abscisse(_ e: EditorController, _ p: Int) throws -> CGFloat {
        let lm = try #require(e.textView.textLayoutManager)
        let cs = try #require(lm.textContentManager as? NSTextContentStorage)
        let l = try #require(cs.location(cs.documentRange.location, offsetBy: p))
        var x: CGFloat?
        lm.enumerateTextSegments(in: NSTextRange(location: l), type: .selection, options: []) { _, f, _, _ in
            x = f.minX
            return false
        }
        return try #require(x)
    }

    /// Les lignes visitées en appuyant `fois` fois sur la flèche, dans l'ordre, sans répétition.
    private func parcours(_ e: EditorController, _ selecteur: Selector, fois: Int) -> [Int] {
        var vues = [ligne(e, curseur(e))]
        for _ in 0..<fois {
            touche(e, selecteur)
            let l = ligne(e, curseur(e))
            if l != vues.last { vues.append(l) }
        }
        return vues
    }

    // MARK: D'un bloc à l'autre

    @Test(arguments: blocs.map(\.nom))
    func flecheBasPasseParChaqueLigneVisible(_ nom: String) throws {
        let bloc = try #require(blocs.first { $0.nom == nom }).texte
        let texte = "xxxxxxxx xxxx\n\n\(bloc)\n\nxxxxxxxx xxxx"
        let (e, w) = ouvrir(texte)
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 2, length: 0))
        let visibles = lignesVisibles(e)
        #expect(parcours(e, #selector(NSResponder.moveDown(_:)), fois: visibles.count + 2) == visibles, "\(nom)")
        #expect(curseur(e) == (texte as NSString).length, "\(nom) : ↓ sur la dernière ligne va à la fin")
    }

    @Test(arguments: blocs.map(\.nom))
    func flecheHautPasseParChaqueLigneVisible(_ nom: String) throws {
        let bloc = try #require(blocs.first { $0.nom == nom }).texte
        let texte = "xxxxxxxx xxxx\n\n\(bloc)\n\nxxxxxxxx xxxx"
        let (e, w) = ouvrir(texte)
        defer { _ = w }
        let n = (texte as NSString).length
        e.textView.setSelectedRange(NSRange(location: n - 2, length: 0))
        let visibles = lignesVisibles(e)
        #expect(parcours(e, #selector(NSResponder.moveUp(_:)), fois: visibles.count + 2) == visibles.reversed(), "\(nom)")
        #expect(curseur(e) == 0, "\(nom) : ↑ sur la première ligne va au début")
    }

    /// Le cas de l'issue : deux paragraphes, la ligne vide cachée entre eux ; ↑ restait coincé au début du second.
    @Test func flecheHautNeResteJamaisCoincee() {
        let (e, w) = ouvrir("aaaa\n\nbbbb\n\ncccc")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 12, length: 0))
        touche(e, #selector(NSResponder.moveUp(_:)))
        #expect(curseur(e) == 6)
        touche(e, #selector(NSResponder.moveUp(_:)))
        #expect(curseur(e) == 0)
    }

    // MARK: La colonne

    @Test func laColonneEstGardeeDeBlocEnBloc() {
        // Mêmes lettres partout : même colonne = même abscisse.
        let (e, w) = ouvrir("xxxxxxxx\n\nxxxxxxxx\n\nxx\n\nxxxxxxxx")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 6, length: 0))
        touche(e, #selector(NSResponder.moveDown(_:)))
        #expect(curseur(e) == 16, "colonne 6 du deuxième paragraphe")
        touche(e, #selector(NSResponder.moveDown(_:)))
        #expect(curseur(e) == 22, "fin de la ligne courte")
        touche(e, #selector(NSResponder.moveDown(_:)))
        #expect(curseur(e) == 30, "de nouveau la colonne 6, après la ligne courte")
        touche(e, #selector(NSResponder.moveUp(_:)), 3)
        #expect(curseur(e) == 6, "et en remontant")
    }

    @Test func laColonneEstGardeeSansLigneCachee() {
        let (e, w) = ouvrir("xxxxxxxx\nxx\nxxxxxxxx")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 6, length: 0))
        touche(e, #selector(NSResponder.moveDown(_:)))
        #expect(curseur(e) == 11)
        touche(e, #selector(NSResponder.moveDown(_:)))
        #expect(curseur(e) == 18)
    }

    /// Une autre sélection (clic, flèche de côté) oublie la colonne visée.
    @Test func uneAutreSelectionOublieLaColonne() {
        let (e, w) = ouvrir("xxxxxxxx\n\nxx\n\nxxxxxxxx")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 6, length: 0))
        touche(e, #selector(NSResponder.moveDown(_:)))
        #expect(curseur(e) == 12)
        touche(e, #selector(NSResponder.moveLeft(_:)))
        touche(e, #selector(NSResponder.moveDown(_:)))
        #expect(curseur(e) == 15, "colonne 1, celle du curseur après ←")
        // ← puis → : revenu au même endroit, mais la colonne visée est celle où il est.
        e.textView.setSelectedRange(NSRange(location: 6, length: 0))
        touche(e, #selector(NSResponder.moveDown(_:)))
        #expect(curseur(e) == 12)
        touche(e, #selector(NSResponder.moveLeft(_:)))
        touche(e, #selector(NSResponder.moveRight(_:)))
        #expect(curseur(e) == 12)
        touche(e, #selector(NSResponder.moveDown(_:)))
        #expect(curseur(e) == 16, "colonne 2, pas la colonne 6 d'avant")
    }

    /// Colonne visuelle : d'un paragraphe vers un titre (lettres plus grandes), le curseur reste à peu près
    /// au-dessus.
    @Test func laColonneEstVisuelleVersUnTitre() throws {
        let (e, w) = ouvrir("xxxxxxxxxxxxxxxx\n\n# xxxxxxxxxxxx\n\nxxxxxxxxxxxxxxxx")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 8, length: 0))
        let x = try abscisse(e, 8)
        touche(e, #selector(NSResponder.moveDown(_:)))
        #expect(ligne(e, curseur(e)) == 2)
        #expect(abs(try abscisse(e, curseur(e)) - x) < 12)
        touche(e, #selector(NSResponder.moveDown(_:)))
        #expect(curseur(e) == 42, "colonne 8 du dernier paragraphe")
    }

    /// Un long paragraphe qui se replie sur plusieurs lignes à l'écran : ↓ y descend d'une ligne à la fois.
    @Test func unParagrapheReplieSeParcourtLigneParLigne() throws {
        let long = String(repeating: "mot ", count: 120)
        let (e, w) = ouvrir("xxxx\n\n\(long)\n\nxxxx")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 2, length: 0))
        touche(e, #selector(NSResponder.moveDown(_:)))
        let premier = curseur(e)
        #expect(ligne(e, premier) == 2)
        touche(e, #selector(NSResponder.moveDown(_:)))
        let second = curseur(e)
        #expect(ligne(e, second) == 2, "toujours dans le même paragraphe")
        #expect(second > premier + 20)
        #expect(abs(try abscisse(e, second) - abscisse(e, premier)) < 12)
    }

    // MARK: Début et fin de la page

    @Test func enTeteYAMLEtClotureDeCodeEnFin() {
        let texte = "---\ntitle: x\n---\naaaa\n\nbbbb\n\n```\ncode\n```"
        let (e, w) = ouvrir(texte)
        defer { _ = w }
        let premier = (texte as NSString).range(of: "aaaa").location
        let fin = (texte as NSString).range(of: "code").upperBound
        e.textView.setSelectedRange(NSRange(location: premier + 2, length: 0))
        touche(e, #selector(NSResponder.moveUp(_:)))
        #expect(curseur(e) == premier, "↑ sur la première ligne visible : son début")
        e.textView.setSelectedRange(NSRange(location: fin - 2, length: 0))
        touche(e, #selector(NSResponder.moveDown(_:)))
        #expect(curseur(e) == fin, "↓ sur la dernière ligne visible : sa fin")
    }

    // MARK: ⇧↑, ⇧↓

    @Test func majFlecheBasEtendLaSelectionDeBlocEnBloc() {
        let (e, w) = ouvrir("xxxxxxxx\n\nxxxxxxxx\n\nxxxxxxxx")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 3, length: 0))
        touche(e, #selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(e.textView.selectedRange() == NSRange(location: 3, length: 10))
        touche(e, #selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(e.textView.selectedRange() == NSRange(location: 3, length: 20))
        touche(e, #selector(NSResponder.moveUpAndModifySelection(_:)))
        #expect(e.textView.selectedRange() == NSRange(location: 3, length: 10), "⇧↑ réduit la sélection")
    }

    @Test func majFlecheHautEtendLaSelectionDeBlocEnBloc() {
        let (e, w) = ouvrir("xxxxxxxx\n\nxxxxxxxx\n\nxxxxxxxx")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 23, length: 0))
        touche(e, #selector(NSResponder.moveUpAndModifySelection(_:)))
        #expect(e.textView.selectedRange() == NSRange(location: 13, length: 10))
        touche(e, #selector(NSResponder.moveUpAndModifySelection(_:)))
        #expect(e.textView.selectedRange() == NSRange(location: 3, length: 20))
        touche(e, #selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(e.textView.selectedRange() == NSRange(location: 13, length: 10), "⇧↓ réduit la sélection")
    }

    /// Une sélection posée d'ailleurs (souris, recherche) : AppKit décide du bout fixe pour le premier ⇧↓, la suite
    /// passe les lignes cachées.
    @Test func majFlecheSurUneSelectionVenueDAilleurs() {
        let (e, w) = ouvrir("xxxxxxxx\n\nxxxxxxxx\n\nxxxxxxxx\n\nxxxxxxxx")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 3, length: 10))
        touche(e, #selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(e.textView.selectedRange() == NSRange(location: 3, length: 20))
        touche(e, #selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(e.textView.selectedRange() == NSRange(location: 3, length: 30))
    }

    /// ↑ et ↓ sur une sélection : le curseur part de son début (↑) ou de sa fin (↓).
    @Test func flecheSurUneSelection() {
        let (e, w) = ouvrir("xxxxxxxx\n\nxxxxxxxx\n\nxxxxxxxx")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 12, length: 2))
        touche(e, #selector(NSResponder.moveDown(_:)))
        #expect(e.textView.selectedRange() == NSRange(location: 24, length: 0))
        e.textView.setSelectedRange(NSRange(location: 12, length: 2))
        touche(e, #selector(NSResponder.moveUp(_:)))
        #expect(e.textView.selectedRange() == NSRange(location: 2, length: 0))
    }

    // MARK: Le vrai clavier (⌥↑, ⌥↓, ↑, ↓)

    private func fleche(_ e: EditorController, _ w: NSWindow, haut: Bool, option: Bool = false, maj: Bool = false) throws {
        var flags: NSEvent.ModifierFlags = [.function, .numericPad]
        if option { flags.insert(.option) }
        if maj { flags.insert(.shift) }
        let c = String(UnicodeScalar(haut ? 0xF700 : 0xF701)!)
        let ev = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                               windowNumber: w.windowNumber, context: nil, characters: c,
                                               charactersIgnoringModifiers: c, isARepeat: false,
                                               keyCode: haut ? 126 : 125))
        e.textView.keyDown(with: ev)
    }

    @Test func lesTouchesDuClavier() throws {
        let (e, w) = ouvrir("aaaa\n\nbbbb\n\ncccc")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 14, length: 0))
        try fleche(e, w, haut: true)
        #expect(curseur(e) == 8, "↑")
        try fleche(e, w, haut: false)
        #expect(curseur(e) == 14, "↓")
        try fleche(e, w, haut: true, maj: true)
        #expect(e.textView.selectedRange() == NSRange(location: 8, length: 6), "⇧↑")
    }

    @Test func optionFlechesPassentDeParagrapheEnParagraphe() throws {
        let (e, w) = ouvrir("aaaa\n\nbbbb\n\ncccc")
        defer { _ = w }
        e.textView.setSelectedRange(NSRange(location: 8, length: 0))
        try fleche(e, w, haut: false, option: true)
        #expect(curseur(e) == 10, "⌥↓ : fin du paragraphe")
        try fleche(e, w, haut: false, option: true)
        #expect(curseur(e) == 16, "⌥↓ : fin du paragraphe suivant")
        try fleche(e, w, haut: true, option: true)
        #expect(curseur(e) == 12, "⌥↑ : début du paragraphe")
        try fleche(e, w, haut: true, option: true)
        #expect(curseur(e) == 6, "⌥↑ : début du paragraphe d'avant")
        try fleche(e, w, haut: true, option: true)
        #expect(curseur(e) == 0)
    }

    // MARK: Hors mise en forme

    @Test func modeBrutInchange() {
        let (e, w) = ouvrir("aaaa\n\nbbbb")
        defer { _ = w }
        e.isRaw = true
        e.textView.setSelectedRange(NSRange(location: 8, length: 0))
        touche(e, #selector(NSResponder.moveUp(_:)))
        #expect(curseur(e) == 5, "la ligne vide se voit en mode brut : le curseur s'y pose")
    }
}
