import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Q152 (7/11) dans l'éditeur : l'étiquette du langage en haut à droite d'un bloc de code clôturé (au survol ou
/// curseur dans le bloc), son menu (jamais montré pour de vrai : la présentation est remplacée), le choix qui ne
/// réécrit que le mot après les ```, la coloration qui suit, un seul ⌘Z ; le bouton « Copy ».
@MainActor @Suite(.serialized) struct LangageBlocDeCodeEditeurTests {
    static let texte = "# Code\n\nAvant le bloc.\n\n```js\nconst a = 1 // note\n```\n\nAprès.\n"

    func heberger(_ e: EditorController, largeur: CGFloat = 760, hauteur: CGFloat = 520) throws -> NSWindow {
        e.finishStyling()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: largeur, height: hauteur), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.contentView = e.scrollView
        e.scrollView.frame = NSRect(x: 0, y: 0, width: largeur, height: hauteur)
        let lm = try #require(e.textView.textLayoutManager)
        lm.ensureLayout(for: lm.documentRange)
        e.textView.layoutSubtreeIfNeeded()
        lm.textViewportLayoutController.layoutViewport()
        #expect(!window.isVisible)
        return window
    }

    /// Un éditeur annulable dont les menus sont gardés au lieu d'être montrés.
    func editeurSansMenu(_ s: String, caret: Int = 0) -> (EditorController, UndoManager, () -> [(NSMenu, NSMenuItem?)]) {
        let e = editeur(s, caret: caret)
        let undo = UndoManager()
        e.undoManagerProvider = { undo }
        var montres: [(NSMenu, NSMenuItem?)] = []
        e.presentCodeLanguageMenu = { menu, item, _, _ in montres.append((menu, item)) }
        return (e, undo, { montres })
    }

    func position(_ e: EditorController, _ s: String) -> Int { (e.text as NSString).range(of: s).location }

    func couleur(_ e: EditorController, _ i: Int) -> NSColor? {
        e.storage.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor
    }

    // MARK: Étiquette

    @Test func etiquetteQuandLeCurseurEstDansLeBloc() throws {
        let (e, _, _) = editeurSansMenu(Self.texte)
        let w = try heberger(e)
        defer { w.contentView = nil }
        #expect(e.codeLanguageButton.isHidden, "curseur hors du bloc, pas de survol")
        e.textView.setSelectedRange(NSRange(location: position(e, "const"), length: 0))
        #expect(!e.codeLanguageButton.isHidden)
        #expect(e.codeLanguageButton.title == "JavaScript", "alias js reconnu")
        #expect(!e.codeCopyButton.isHidden)
        // En haut à droite du bloc : au bord droit de la colonne, sur la première ligne du code.
        let ligne = try #require(e.segmentRects(NSRange(location: position(e, "const"), length: 1)).first)
        let bord = e.textView.textContainerOrigin.x + (e.textView.textContainer?.size.width ?? 0)
        #expect(e.codeLanguageButton.frame.maxX <= bord && e.codeLanguageButton.frame.maxX > bord - 20)
        #expect(abs(e.codeLanguageButton.frame.minY - ligne.minY) < 8)
        #expect(e.codeCopyButton.frame.maxX < e.codeLanguageButton.frame.minX)
        e.textView.setSelectedRange(NSRange(location: position(e, "Après"), length: 0))
        #expect(e.codeLanguageButton.isHidden && e.codeCopyButton.isHidden)
    }

    @Test func etiquetteAuSurvol() throws {
        let (e, _, _) = editeurSansMenu(Self.texte)
        let w = try heberger(e)
        defer { w.contentView = nil }
        let ligne = try #require(e.segmentRects(NSRange(location: position(e, "const"), length: 1)).first)
        e.updateCodeBlockHover(at: CGPoint(x: ligne.midX + 100, y: ligne.midY))
        #expect(!e.codeLanguageButton.isHidden)
        let avant = try #require(e.segmentRects(NSRange(location: position(e, "Avant"), length: 1)).first)
        e.updateCodeBlockHover(at: CGPoint(x: avant.midX, y: avant.midY))
        #expect(e.codeLanguageButton.isHidden)
        e.updateCodeBlockHover(at: CGPoint(x: ligne.midX, y: ligne.midY))
        e.hideCodeBlockHover()
        #expect(e.codeLanguageButton.isHidden, "la souris quitte la page")
    }

    @Test func sansLangagePlainTextEtMotInconnuTelQuel() throws {
        let (e, _, _) = editeurSansMenu("```\nx\n```\n\n```elixir\ny\n```")
        let w = try heberger(e)
        defer { w.contentView = nil }
        e.textView.setSelectedRange(NSRange(location: 4, length: 0))
        #expect(e.codeLanguageButton.title == "Plain text")
        e.textView.setSelectedRange(NSRange(location: position(e, "y"), length: 0))
        #expect(e.codeLanguageButton.title == "elixir")
    }

    @Test func pasDEtiquettePourUnBlocIndenteNiEnModeBrutNiDansUnFichierDeCode() throws {
        let (e, _, _) = editeurSansMenu("Texte\n\n    code indenté\n")
        let w = try heberger(e)
        defer { w.contentView = nil }
        e.textView.setSelectedRange(NSRange(location: position(e, "code"), length: 0))
        #expect(e.codeLanguageButton.isHidden)

        let (b, _, _) = editeurSansMenu(Self.texte)
        let w2 = try heberger(b)
        defer { w2.contentView = nil }
        b.textView.setSelectedRange(NSRange(location: position(b, "const"), length: 0))
        #expect(!b.codeLanguageButton.isHidden)
        b.isRaw = true
        b.textView.setSelectedRange(NSRange(location: position(b, "const"), length: 0))
        #expect(b.codeLanguageButton.isHidden, "mode brut : les ``` se voient, pas d'étiquette")
        b.isRaw = false

        let c = EditorController(text: "```js\nx\n```\n", kind: .code(.javascript))
        let w3 = try heberger(c)
        defer { w3.contentView = nil }
        c.textView.setSelectedRange(NSRange(location: 6, length: 0))
        #expect(c.codeLanguageButton.isHidden)
    }

    // MARK: Menu

    @Test func menuColoresDAbordChoixActuelCoche() throws {
        let (e, _, montres) = editeurSansMenu(Self.texte)
        let w = try heberger(e)
        defer { w.contentView = nil }
        e.textView.setSelectedRange(NSRange(location: position(e, "const"), length: 0))
        e.codeLanguageButton.performClick(nil)
        let (menu, coche) = try #require(montres().first)
        let titres = menu.items.map(\.title)
        let colores = CodeLanguages.highlighted.map(\.title)
        #expect(Array(titres.prefix(colores.count)) == colores)
        #expect(menu.items[colores.count].isSeparatorItem)
        #expect(titres[colores.count + 1] == "Plain text")
        #expect(titres.count == CodeLanguages.all.count + 1)
        #expect(menu.items.filter { $0.state == .on }.map(\.title) == ["JavaScript"])
        #expect(coche?.title == "JavaScript", "le menu s'ouvre sur le choix actuel")
        // Un mot inconnu : en tête, coché, au-dessus d'un séparateur.
        let (b, _, m2) = editeurSansMenu("```elixir\ny\n```")
        let w2 = try heberger(b)
        defer { w2.contentView = nil }
        b.textView.setSelectedRange(NSRange(location: position(b, "y"), length: 0))
        b.codeLanguageButton.performClick(nil)
        let menu2 = try #require(m2().first?.0)
        #expect(menu2.items[0].title == "elixir" && menu2.items[0].state == .on && menu2.items[1].isSeparatorItem)
        #expect(menu2.items.filter { $0.state == .on }.count == 1)
    }

    @Test func choisirNeReecritQueLeMotColoreEtSAnnuleEnUnCoup() throws {
        let (e, undo, montres) = editeurSansMenu(Self.texte)
        let w = try heberger(e)
        defer { w.contentView = nil }
        let caret = position(e, "a = 1")
        e.textView.setSelectedRange(NSRange(location: caret, length: 0))
        let gris = couleur(e, position(e, "// note"))
        e.codeLanguageButton.performClick(nil)
        let menu = try #require(montres().first?.0)
        let python = try #require(menu.items.first { $0.title == "Python" })
        menu.performActionForItem(at: menu.index(of: python))
        let attendu = Self.texte.replacingOccurrences(of: "```js", with: "```python")
        #expect(e.text == attendu)
        #expect(e.textView.selectedRange() == NSRange(location: caret + 4, length: 0), "le curseur reste sur le même caractère")
        #expect(e.codeLanguageButton.title == "Python")
        // La coloration suit tout de suite : `//` n'est plus un commentaire en Python, `#` le serait.
        #expect(e.analysis.styles[e.analysis.lines.line(containing: position(e, "const"))].codeLanguage == .python)
        #expect(couleur(e, position(e, "// note")) != gris)
        undo.undo()
        #expect(e.text == Self.texte)
        #expect(couleur(e, position(e, "// note")) == gris)
        #expect(e.codeLanguageButton.title == "JavaScript")
    }

    @Test func texteBrutEnleveLeMotEtCRLFGarde() throws {
        let source = "Avant\r\n\r\n```sh\r\necho 1\r\n```\r\nAprès\r\n"
        let (e, undo, montres) = editeurSansMenu(source)
        let w = try heberger(e)
        defer { w.contentView = nil }
        e.textView.setSelectedRange(NSRange(location: position(e, "echo"), length: 0))
        e.codeLanguageButton.performClick(nil)
        let menu = try #require(montres().first?.0)
        menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.title == "Plain text" }))
        #expect(Data(e.text.utf8) == Data("Avant\r\n\r\n```\r\necho 1\r\n```\r\nAprès\r\n".utf8))
        // Choisir le langage actuel ne change rien (pas d'étape d'annulation de plus).
        e.codeLanguageButton.performClick(nil)
        let menu2 = try #require(montres().last?.0)
        menu2.performActionForItem(at: try #require(menu2.items.firstIndex { $0.title == "Plain text" }))
        undo.undo()
        #expect(Data(e.text.utf8) == Data(source.utf8))
    }

    @Test func ouvertPuisEnregistreSansRienChoisirLeFichierNeChangePas() throws {
        let (e, _, montres) = editeurSansMenu(Self.texte)
        let w = try heberger(e)
        defer { w.contentView = nil }
        e.textView.setSelectedRange(NSRange(location: position(e, "const"), length: 0))
        e.codeLanguageButton.performClick(nil)
        #expect(montres().count == 1)
        #expect(Data(e.text.utf8) == Data(Self.texte.utf8))
    }

    // MARK: Copy

    @Test func copierLeCodeSansLesClotures() throws {
        let (e, _, _) = editeurSansMenu("> ```swift\r\n> let a = 1\r\n> let b = 2\r\n> ```\r\n")
        let pb = NSPasteboard(name: NSPasteboard.Name("superdown-code-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        e.codeCopyPasteboard = pb
        let w = try heberger(e)
        defer { w.contentView = nil }
        e.textView.setSelectedRange(NSRange(location: position(e, "let a"), length: 0))
        #expect(e.codeCopyButton.title == "Copy")
        e.codeCopyButton.performClick(nil)
        #expect(pb.string(forType: .string) == "let a = 1\nlet b = 2")
        #expect(e.codeCopyButton.title == "Copied")
        #expect(e.text == "> ```swift\r\n> let a = 1\r\n> let b = 2\r\n> ```\r\n")
    }

    // MARK: Rendus

    /// Rendus hors écran, clair et sombre : l'étiquette et « Copy » sur le bloc, et le menu dessiné à côté (ses
    /// articles, coche comprise : un vrai menu ne se dessine pas hors écran). Avec `SUPERDOWN_RENDUS=1`, les images
    /// vont dans `build.noindex/banc/langage-bloc-de-code/`.
    @Test func rendusClairEtSombre() throws {
        let texte = "# Langage d'un bloc de code\n\nUn bloc avec son étiquette :\n\n```swift\nlet salut = \"Bonjour\" // un commentaire\nfor i in 1...3 { print(salut, i) }\n```\n\nEt du texte après.\n"
        let dossier = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../build.noindex/banc/langage-bloc-de-code").standardizedFileURL
        for (nom, fichier) in [(NSAppearance.Name.aqua, "clair"), (.darkAqua, "sombre")] {
            let (e, _, montres) = editeurSansMenu(texte)
            let w = try heberger(e, largeur: 760, hauteur: 300)
            defer { w.contentView = nil }
            w.appearance = NSAppearance(named: nom)
            e.textView.setSelectedRange(NSRange(location: position(e, "let salut"), length: 0))
            e.codeLanguageButton.performClick(nil)
            let menu = try #require(montres().first?.0)
            let v = e.scrollView
            v.layoutSubtreeIfNeeded()
            let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
            v.effectiveAppearance.performAsCurrentDrawingAppearance { v.cacheDisplay(in: v.bounds, to: rep) }
            let cadre = e.textView.convert(e.codeLanguageButton.frame, to: v)
            #expect(encre(rep, v, cadre) > 10, "l'étiquette se voit (\(fichier))")
            let image = try dessinDuMenu(menu, apparence: nom)
            if ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS"] == "1" {
                try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
                try #require(rep.representation(using: .png, properties: [:]))
                    .write(to: dossier.appendingPathComponent("etiquette-\(fichier).png"))
                try image.write(to: dossier.appendingPathComponent("menu-\(fichier).png"))
            }
        }
    }

    /// Le menu dessiné à plat (titre, coche, séparateurs), dans l'apparence donnée : un aperçu de ce qu'il propose.
    func dessinDuMenu(_ menu: NSMenu, apparence: NSAppearance.Name) throws -> Data {
        let ligne: CGFloat = 20, largeur: CGFloat = 200
        let hauteur = menu.items.reduce(CGFloat(10)) { $0 + ($1.isSeparatorItem ? 9 : ligne) }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(largeur * 2), pixelsHigh: Int(hauteur * 2),
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = NSSize(width: largeur, height: hauteur)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        try #require(NSAppearance(named: apparence)).performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: largeur, height: hauteur), xRadius: 8, yRadius: 8).fill()
            var y = hauteur - 5
            for item in menu.items {
                if item.isSeparatorItem {
                    y -= 9
                    NSColor.separatorColor.setFill()
                    NSRect(x: 10, y: y + 4, width: largeur - 20, height: 1).fill()
                    continue
                }
                y -= ligne
                let attributs: [NSAttributedString.Key: Any] = [.font: NSFont.menuFont(ofSize: 13), .foregroundColor: NSColor.labelColor]
                if item.state == .on { ("✓" as NSString).draw(at: NSPoint(x: 8, y: y + 2), withAttributes: attributs) }
                (item.title as NSString).draw(at: NSPoint(x: 24, y: y + 2), withAttributes: attributs)
            }
        }
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    /// Nombre de pixels nettement différents du fond dans le cadre `r` (coordonnées de `v`).
    func encre(_ rep: NSBitmapImageRep, _ v: NSView, _ r: NSRect) -> Int {
        let echelle = CGFloat(rep.pixelsWide) / v.bounds.width
        let yHaut = v.isFlipped ? r.minY : v.bounds.height - r.maxY
        guard let fond = rep.colorAt(x: Int((r.minX + 1) * echelle), y: Int((yHaut + 1) * echelle)) else { return 0 }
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
