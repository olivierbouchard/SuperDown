import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// La barre de mise en forme sur la sélection (Q152, 4/11), comme celle de Notion : apparition après une courte
/// pause, disparition (frappe, clic ailleurs, Échap, défilement), état des boutons, actions qui passent par les
/// commandes de toujours, octets du fichier. Aucune fenêtre n'est affichée (fenêtres hors écran, jamais mises devant ;
/// la bulle du lien est interceptée). Rendus avec `SUPERDOWN_RENDUS=1` dans `build.noindex/banc/barre-mise-en-forme/`.
@MainActor @Suite(.serialized) struct BarreDeMiseEnFormeEditeurTests {
    static let dossierRendus = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../../build.noindex/banc/barre-mise-en-forme").standardizedFileURL

    func reglages(montre: Bool = true) -> FormattingBarSettings {
        let r = FormattingBarSettings(defaults: AppDefaults.temporary())
        if !montre { r.isShown = false }
        return r
    }

    /// Un éditeur et sa barre, dans une fenêtre hors écran (jamais affichée), la zone de texte au premier plan.
    func preparer(_ texte: String, largeur: CGFloat = 900, hauteur: CGFloat = 500,
                  reglages r: FormattingBarSettings? = nil) throws -> (EditorController, FormattingBarController, NSWindow) {
        let e = editeur(texte)
        let c = FormattingBarController(editor: e, settings: r ?? reglages())
        c.isMouseDown = { false }
        e.finishStyling()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: largeur, height: hauteur), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.contentView = e.scrollView
        e.scrollView.frame = NSRect(x: 0, y: 0, width: largeur, height: hauteur)
        e.scrollView.layoutSubtreeIfNeeded()
        let lm = try #require(e.textView.textLayoutManager)
        lm.ensureLayout(for: lm.documentRange)
        lm.textViewportLayoutController.layoutViewport()
        window.makeFirstResponder(e.textView)
        #expect(!window.isVisible)
        return (e, c, window)
    }

    func choisir(_ e: EditorController, _ mot: String, _ n: Int = 0) {
        let s = e.text as NSString
        var r = s.range(of: mot)
        for _ in 0..<n { r = s.range(of: mot, range: NSRange(location: r.upperBound, length: s.length - r.upperBound)) }
        e.textView.setSelectedRange(r)
    }

    func bouton(_ c: FormattingBarController, _ b: FormattingBarButton) throws -> NSButton {
        try #require(c.bar?.buttons.first { $0.tag == b.rawValue })
    }

    @Test func montreeDOffice() {
        #expect(FormattingBarSettings(defaults: AppDefaults.temporary()).isShown, "montrée d'office, comme dans Notion")
    }

    @Test func rienTantQuIlNYAPasDeSelection() throws {
        let (e, c, w) = try preparer("Un mot ici.\n")
        defer { w.contentView = nil }
        #expect(c.bar == nil, "aucune vue avant la première sélection")
        e.textView.setSelectedRange(NSRange(location: 3, length: 0))
        e.taper("x")
        #expect(c.bar == nil && !c.isPending, "ni vue ni minuterie sans sélection")
        #expect((e.textView.subviews + e.scrollView.subviews).allSatisfy { !($0 is FormattingBarView) })
    }

    @Test func cacheeParLeReglage() throws {
        let r = reglages(montre: false)
        let (e, c, w) = try preparer("Un mot ici.\n", reglages: r)
        defer { w.contentView = nil }
        choisir(e, "mot")
        #expect(!c.isPending && c.bar == nil, "réglage décoché : rien")
        // Cochée : la prochaine sélection la montre ; décochée pendant qu'elle est là : elle part.
        r.isShown = true
        choisir(e, "ici")
        c.flush()
        #expect(c.isVisible)
        r.isShown = false
        #expect(!c.isVisible && c.bar == nil)
    }

    @Test func apparaitApresUnePauseAuDessusDeLaSelection() throws {
        let (e, c, w) = try preparer("Première ligne.\n\nUne phrase avec un mot à mettre en gras.\n\nDernière ligne.\n")
        defer { w.contentView = nil }
        e.scrollView.contentView.scroll(to: .zero)
        choisir(e, "mot à mettre")
        #expect(c.isPending, "après une courte pause")
        #expect(!c.isVisible, "pas tout de suite : pas de clignotement pendant un glisser")
        c.flush()
        #expect(c.isVisible)
        let barre = try #require(c.bar)
        #expect(barre.superview === e.scrollView, "au-dessus de la page, comme la liste du plan")
        #expect(e.scrollView.subviews.last === barre)
        #expect(e.scrollView.convert(barre.frame, to: e.textView) == c.frameInTextView)
        let bar = (frame: c.frameInTextView, 0)
        let sel = try #require(e.segmentRects(e.textView.selectedRange()).first)
        #expect(c.placement == .above)
        #expect(bar.frame.maxY <= sel.minY, "au-dessus, sans couvrir la sélection : \(bar.frame) / \(sel)")
        #expect(sel.minY - bar.frame.maxY < 20, "juste au-dessus")
        #expect(e.textView.visibleRect.contains(bar.frame), "dans la fenêtre")
        #expect(abs(bar.frame.midX - sel.midX) < 2 || bar.frame.minX <= e.textView.visibleRect.minX + 9, "centrée sur la sélection")
    }

    @Test func pasPendantUnGlisser() throws {
        let (e, c, w) = try preparer("Un mot ici.\n")
        defer { w.contentView = nil }
        var bouton = true
        c.isMouseDown = { bouton }
        choisir(e, "mot")
        c.flush()
        #expect(!c.isVisible && c.isPending, "bouton de la souris encore enfoncé : on attend")
        bouton = false
        c.flush()
        #expect(c.isVisible)
    }

    @Test func enDessousSiPasDePlaceAuDessus() throws {
        let (e, c, w) = try preparer("Tout en haut de la page.\n\nSuite.\n")
        defer { w.contentView = nil }
        e.scrollView.contentView.scroll(to: .zero)
        let visible = e.textView.visibleRect
        let premier = try #require(e.segmentRects(NSRange(location: 0, length: 4)).first)
        try #require(premier.minY - visible.minY < 44, "le test suppose la première ligne près du bord : \(premier)")
        choisir(e, "Tout")
        c.flush()
        let bar = (frame: c.frameInTextView, 0)
        #expect(c.placement == .below)
        #expect(bar.frame.minY >= premier.maxY, "dessous, sans couvrir : \(bar.frame) / \(premier)")
        #expect(visible.contains(bar.frame))
    }

    @Test func disparaitALaFrappeEtQuandLaSelectionSeVide() throws {
        let (e, c, w) = try preparer("Un mot ici et là.\n")
        defer { w.contentView = nil }
        choisir(e, "mot")
        c.flush()
        #expect(c.isVisible)
        e.taper("X")
        #expect(!c.isVisible, "frappe")
        #expect(e.text == "Un X ici et là.\n")
        choisir(e, "ici")
        c.flush()
        #expect(c.isVisible)
        e.textView.setSelectedRange(NSRange(location: 1, length: 0))
        #expect(!c.isVisible && !c.isPending, "clic ailleurs : la sélection se vide")
    }

    @Test func disparaitAEchap() throws {
        let (e, c, w) = try preparer("Un mot ici.\n")
        defer { w.contentView = nil }
        var echapRendu = false
        e.onUnusedEscape = { echapRendu = true; return true }
        choisir(e, "mot")
        c.flush()
        e.textView.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(!c.isVisible)
        #expect(!echapRendu, "Échap ferme la barre, rien d'autre")
        #expect(e.textView.selectedRange().length == 3, "la sélection reste")
        e.textView.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(echapRendu, "barre fermée : Échap a son effet ordinaire")
    }

    @Test func disparaitQuandLaZoneDeTextePerdLaMain() throws {
        let (e, c, w) = try preparer("Un mot ici.\n")
        defer { w.contentView = nil }
        choisir(e, "mot")
        c.flush()
        #expect(c.isVisible)
        w.makeFirstResponder(nil)
        #expect(!c.isVisible, "clic dans une autre vue")
    }

    @Test func disparaitQuandLaSelectionSortDeLaVue() throws {
        var s = "Un mot en haut.\n\n"
        for i in 0..<80 { s += "Ligne \(i).\n\n" }
        let (e, c, w) = try preparer(s, hauteur: 400)
        defer { w.contentView = nil }
        let clip = e.scrollView.contentView
        clip.scroll(to: .zero)
        e.scrollView.reflectScrolledClipView(clip)
        choisir(e, "mot")
        c.flush()
        #expect(c.isVisible)
        // Un petit défilement : la sélection reste visible, la barre la suit (dessous si elle n'a plus la place).
        clip.scroll(to: NSPoint(x: 0, y: 4))
        e.scrollView.reflectScrolledClipView(clip)
        #expect(c.isVisible)
        #expect(e.textView.visibleRect.contains(c.frameInTextView))
        clip.scroll(to: NSPoint(x: 0, y: 1500))
        e.scrollView.reflectScrolledClipView(clip)
        #expect(!c.isVisible, "la sélection est sortie de la vue")
    }

    @Test func jamaisEnBrutDansLeCodeOuUnTxt() throws {
        let (e, c, w) = try preparer("Un mot ici.\n\n```\ndu code\n```\n")
        defer { w.contentView = nil }
        choisir(e, "du code")
        #expect(!c.isPending)
        c.flush()
        #expect(!c.isVisible, "bloc de code")
        e.isRaw = true
        choisir(e, "mot")
        c.flush()
        #expect(!c.isVisible, "mode brut")
        e.isRaw = false
        choisir(e, "ici")
        c.flush()
        #expect(c.isVisible)
        e.isRaw = true
        #expect(!c.isVisible, "passer en brut la cache")
        e.isRaw = false
        for kind in [DocumentKind.plainText, .code(.python)] {
            e.documentKind = kind
            choisir(e, "mot")
            c.flush()
            #expect(!c.isVisible, "\(kind)")
        }
    }

    @Test func pageEnLectureSeule() throws {
        let (e, c, w) = try preparer("Un mot ici.\n")
        defer { w.contentView = nil }
        e.textView.isEditable = false
        choisir(e, "mot")
        c.flush()
        #expect(!c.isVisible, "rien à mettre en forme dans une page verrouillée")
    }

    @Test func boutonsEnfoncesSelonLaSelection() throws {
        let (e, c, w) = try preparer("# Titre\n\nUn **mot gras** et ==fluo== et [lien](https://exemple.com) fin.\n")
        defer { w.contentView = nil }
        choisir(e, "gras")
        c.flush()
        #expect(try bouton(c, .bold).state == .on)
        for b in FormattingBarButton.allCases where b != .bold { #expect(try bouton(c, b).state == .off, "\(b)") }
        #expect(c.bar?.turnInto.title == "Text")
        // La sélection change pendant que la barre est là (⇧→) : l'état suit tout de suite.
        choisir(e, "fluo")
        #expect(c.isVisible && !c.isPending)
        #expect(try bouton(c, .highlight).state == .on && bouton(c, .bold).state == .off)
        choisir(e, "lien")
        #expect(try bouton(c, .link).state == .on)
        choisir(e, "Titre")
        #expect(c.bar?.turnInto.title == "Heading 1")
        let coche = c.bar?.turnInto.itemArray.filter { $0.state == .on }.map(\.title)
        #expect(coche == ["Heading 1"])
    }

    @Test func lesBoutonsPassentParLesCommandesEtNeChangentQueLePassage() throws {
        let source = "Un mot ici.\r\nAutre ligne.\r\n"
        let (e, c, w) = try preparer(source)
        defer { w.contentView = nil }
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        var changements = 0
        e.onChange = { changements += 1 }
        choisir(e, "mot")
        c.flush()
        #expect(changements == 0 && e.text == source, "montrer la barre n'écrit rien")
        undo.beginUndoGrouping()
        try bouton(c, .bold).performClick(nil)
        undo.endUndoGrouping()
        #expect(e.text == "Un **mot** ici.\r\nAutre ligne.\r\n", "seul le passage change, CRLF gardé")
        #expect(c.isVisible, "la barre reste après un clic, comme dans Notion")
        #expect(try bouton(c, .bold).state == .on)
        #expect(e.textView.selectedRange() == NSRange(location: 5, length: 3))
        undo.beginUndoGrouping()
        try bouton(c, .highlight).performClick(nil)
        undo.endUndoGrouping()
        #expect(e.text == "Un **==mot==** ici.\r\nAutre ligne.\r\n")
        #expect(try bouton(c, .bold).state == .on && bouton(c, .highlight).state == .on)
        undo.beginUndoGrouping()
        try bouton(c, .highlight).performClick(nil)
        undo.endUndoGrouping()
        #expect(e.text == "Un **mot** ici.\r\nAutre ligne.\r\n", "enfoncé : le clic retire")
        #expect(try bouton(c, .bold).state == .on && bouton(c, .highlight).state == .off)
        undo.undo()
        undo.undo()
        undo.undo()
        #expect(e.text == source, "⌘Z rend le fichier octet pour octet")
        // Chaque bouton, comme son raccourci.
        let attendus: [(FormattingBarButton, String)] = [(.underline, "Un <u>mot</u> ici."), (.strikethrough, "Un ~~mot~~ ici."),
                                                        (.code, "Un `mot` ici."), (.highlight, "Un ==mot== ici.")]
        for (b, texte) in attendus {
            choisir(e, "mot")
            c.flush()
            try bouton(c, b).performClick(nil)
            #expect(e.text.hasPrefix(texte + "\r\n"), "\(b) : \(e.text)")
            try bouton(c, b).performClick(nil)
            #expect(e.text == source, "\(b) enlevé")
        }
    }

    @Test func misesEnFormeImbriqueesMenuBarreEtAnnulation() throws {
        let source = "Avant\r\n\r\nUn ***mot*** et **==fluo==** et ==**gras**== et **`code`** et <u>**souligné**</u> ici.\r\n\r\nAprès\r\n"
        let (e, c, w) = try preparer(source)
        defer { w.contentView = nil }
        let undo = UndoManager()
        undo.groupsByEvent = false
        e.undoManagerProvider = { undo }

        // 1. ***mot*** : ⌘B donne *mot* (italique gardé), ⌘I donne **mot** (gras gardé), chacun en un seul ⌘Z.
        choisir(e, "mot")
        c.flush()
        #expect(try bouton(c, .bold).state == .on && bouton(c, .italic).state == .on)
        undo.beginUndoGrouping()
        e.textView.toggleBoldMarkdown(nil)
        undo.endUndoGrouping()
        c.flush()
        #expect(e.text == source.replacingOccurrences(of: "***mot***", with: "*mot*"))
        #expect(try bouton(c, .bold).state == .off && bouton(c, .italic).state == .on)
        undo.undo()
        #expect(Data(e.text.utf8) == Data(source.utf8), "un seul ⌘Z remet ***mot*** octet pour octet")

        choisir(e, "mot")
        c.flush()
        undo.beginUndoGrouping()
        e.textView.toggleItalicMarkdown(nil)
        undo.endUndoGrouping()
        c.flush()
        #expect(e.text == source.replacingOccurrences(of: "***mot***", with: "**mot**"))
        #expect(try bouton(c, .bold).state == .on && bouton(c, .italic).state == .off)
        undo.undo()
        #expect(Data(e.text.utf8) == Data(source.utf8))

        // 2. **==fluo==** : clic sur Bold dans la barre retire le gras entier → ==fluo==, en un seul ⌘Z.
        choisir(e, "fluo")
        c.flush()
        #expect(try bouton(c, .bold).state == .on && bouton(c, .highlight).state == .on)
        undo.beginUndoGrouping()
        try bouton(c, .bold).performClick(nil)
        undo.endUndoGrouping()
        #expect(e.text == source.replacingOccurrences(of: "**==fluo==**", with: "==fluo=="))
        #expect(try bouton(c, .bold).state == .off && bouton(c, .highlight).state == .on)
        undo.undo()
        #expect(Data(e.text.utf8) == Data(source.utf8))

        // 3. ==**gras**== : ⇧⌘H retire le surlignage entier → **gras**, en un seul ⌘Z.
        choisir(e, "gras")
        c.flush()
        #expect(try bouton(c, .bold).state == .on && bouton(c, .highlight).state == .on)
        undo.beginUndoGrouping()
        e.textView.toggleHighlightMarkdown(nil)
        undo.endUndoGrouping()
        c.flush()
        #expect(e.text == source.replacingOccurrences(of: "==**gras**==", with: "**gras**"))
        #expect(try bouton(c, .bold).state == .on && bouton(c, .highlight).state == .off)
        undo.undo()
        #expect(Data(e.text.utf8) == Data(source.utf8))

        // 4. **`code`** et <u>**souligné**</u> : retirer et remettre la mise en forme externe en un seul ⌘Z.
        choisir(e, "code")
        c.flush()
        #expect(try bouton(c, .bold).state == .on && bouton(c, .code).state == .on)
        undo.beginUndoGrouping()
        try bouton(c, .bold).performClick(nil)
        undo.endUndoGrouping()
        #expect(e.text == source.replacingOccurrences(of: "**`code`**", with: "`code`"))
        #expect(try bouton(c, .bold).state == .off && bouton(c, .code).state == .on)
        undo.beginUndoGrouping()
        try bouton(c, .bold).performClick(nil)
        undo.endUndoGrouping()
        #expect(Data(e.text.utf8) == Data(source.utf8))
        #expect(try bouton(c, .bold).state == .on && bouton(c, .code).state == .on)
        undo.undo()
        #expect(e.text == source.replacingOccurrences(of: "**`code`**", with: "`code`"))
        undo.undo()
        #expect(Data(e.text.utf8) == Data(source.utf8))

        choisir(e, "souligné")
        c.flush()
        #expect(try bouton(c, .underline).state == .on && bouton(c, .bold).state == .on)
        undo.beginUndoGrouping()
        e.textView.toggleUnderlineMarkdown(nil)
        undo.endUndoGrouping()
        c.flush()
        #expect(e.text == source.replacingOccurrences(of: "<u>**souligné**</u>", with: "**souligné**"))
        #expect(try bouton(c, .underline).state == .off && bouton(c, .bold).state == .on)
        undo.undo()
        #expect(Data(e.text.utf8) == Data(source.utf8))

        // Rendus hors écran (clair et sombre) sur ***mot*** avec Bold et Italic enfoncés dans la barre.
        if ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS"] == "1" {
            let dossier = Self.dossierRendus.deletingLastPathComponent().appendingPathComponent("gras-imbriques")
            try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
            for (nom, fichier) in [(NSAppearance.Name.aqua, "clair"), (.darkAqua, "sombre")] {
                w.appearance = NSAppearance(named: nom)
                choisir(e, "mot")
                c.flush()
                let v = e.scrollView
                v.layoutSubtreeIfNeeded()
                let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
                v.effectiveAppearance.performAsCurrentDrawingAppearance { v.cacheDisplay(in: v.bounds, to: rep) }
                let png = try #require(rep.representation(using: .png, properties: [:]))
                try png.write(to: dossier.appendingPathComponent("imbriques-\(fichier).png"))
            }
        }
    }

    @Test func lienOuvreLaBulleExistante() throws {
        let (e, c, w) = try preparer("Un mot ici.\n")
        defer { w.contentView = nil }
        var bulle: NSPopover?
        e.presentBubble = { p, _ in bulle = p }
        choisir(e, "mot")
        c.flush()
        try bouton(c, .link).performClick(nil)
        #expect(bulle != nil && e.linkURLField != nil, "la bulle de ⌘K")
        #expect(!c.isVisible, "la bulle prend la place de la barre")
        e.linkURLField?.stringValue = "https://exemple.com"
        e.linkURLField?.sendAction(e.linkURLField?.action, to: e.linkURLField?.target)
        #expect(e.text == "Un [mot](https://exemple.com) ici.\n")
    }

    @Test func turnIntoChangeLeBlocParLaCommande() throws {
        let (e, c, w) = try preparer("Un mot ici.\n\nSuite.\n")
        defer { w.contentView = nil }
        choisir(e, "mot")
        c.flush()
        let menu = try #require(c.bar?.turnInto)
        // Un menu déroulant : son premier article est le titre (le type actuel), puis les types.
        #expect(menu.pullsDown)
        #expect(menu.itemArray.dropFirst().map(\.title) == ["Text", "Heading 1", "Heading 2", "Heading 3", "Bulleted list",
                                                           "Numbered list", "To-do list", "Quote"])
        menu.selectItem(withTitle: "Heading 2")
        _ = menu.target?.perform(menu.action, with: menu)
        #expect(e.text == "## Un mot ici.\n\nSuite.\n")
        choisir(e, "mot")
        c.flush()
        menu.selectItem(withTitle: "Quote")
        _ = menu.target?.perform(menu.action, with: menu)
        #expect(e.text == "> Un mot ici.\n\nSuite.\n")
    }

    @Test func atteignableParVoiceOver() throws {
        let (e, c, w) = try preparer("Un mot ici.\n")
        defer { w.contentView = nil }
        choisir(e, "mot")
        c.flush()
        let bar = try #require(c.bar)
        #expect(bar.isAccessibilityElement() && bar.accessibilityRole() == .toolbar)
        #expect(bar.accessibilityLabel() == "Formatting")
        let noms = bar.buttons.map { $0.accessibilityLabel() ?? "" }
        #expect(noms == ["Bold", "Italic", "Underline", "Strikethrough", "Inline code", "Highlight", "Link"])
        #expect(bar.buttons.map { $0.toolTip ?? "" } == ["Bold (⌘B)", "Italic (⌘I)", "Underline (⌘U)", "Strikethrough (⇧⌘S)",
                                                          "Inline code (⌘E)", "Highlight (⇧⌘H)", "Link (⌘K)"])
        #expect(bar.turnInto.accessibilityLabel() == "Turn into")
        #expect(bar.buttons.allSatisfy { $0.refusesFirstResponder }, "un clic ne retire pas la main à la zone de texte")
        #expect(!bar.isHidden)
    }

    /// Rendus hors écran, en clair et en sombre : la barre au-dessus d'une sélection, le gras enfoncé.
    @Test func rendusClairEtSombre() throws {
        let texte = "# Barre de mise en forme\n\nSélectionnez du texte : une petite barre paraît au-dessus, avec les mises en forme courantes. Ici, un **passage en gras** est sélectionné.\n\nLa suite de la page.\n"
        for (nom, fichier) in [(NSAppearance.Name.aqua, "clair"), (.darkAqua, "sombre")] {
            let (e, c, w) = try preparer(texte, largeur: 760, hauteur: 300)
            defer { w.contentView = nil }
            w.appearance = NSAppearance(named: nom)
            choisir(e, "passage en gras")
            c.flush()
            let bar = try #require(c.bar)
            #expect(c.isVisible && c.placement == .above)
            #expect(try bouton(c, .bold).state == .on)
            let v = e.scrollView
            v.layoutSubtreeIfNeeded()
            let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
            v.effectiveAppearance.performAsCurrentDrawingAppearance { v.cacheDisplay(in: v.bounds, to: rep) }
            let cadre = bar.frame
            #expect(encre(rep, v, cadre) > 40, "des icônes dans la barre (\(fichier))")
            if ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS"] == "1" {
                try FileManager.default.createDirectory(at: Self.dossierRendus, withIntermediateDirectories: true)
                let png = try #require(rep.representation(using: .png, properties: [:]))
                try png.write(to: Self.dossierRendus.appendingPathComponent("barre-\(fichier).png"))
            }
        }
    }

    /// Nombre de pixels nettement différents du fond dans le cadre `r` (coordonnées de `v`).
    func encre(_ rep: NSBitmapImageRep, _ v: NSView, _ r: NSRect) -> Int {
        let echelle = CGFloat(rep.pixelsWide) / v.bounds.width
        let yHaut = v.isFlipped ? r.minY : v.bounds.height - r.maxY
        guard let fond = rep.colorAt(x: Int((r.minX + 3) * echelle), y: Int((yHaut + r.height / 2) * echelle)) else { return 0 }
        var n = 0
        for x in stride(from: Int(r.minX * echelle), to: Int(r.maxX * echelle), by: 1) {
            for y in stride(from: Int(yHaut * echelle), to: Int((yHaut + r.height) * echelle), by: 1) {
                guard let p = rep.colorAt(x: x, y: y) else { continue }
                if abs(p.brightnessComponent - fond.brightnessComponent) > 0.2 { n += 1 }
            }
        }
        return n
    }
}
