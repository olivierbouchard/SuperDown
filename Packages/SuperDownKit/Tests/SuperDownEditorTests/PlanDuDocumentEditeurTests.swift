import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Le plan du document (Q152, 6/11) : traits au bord droit de la page, liste au survol, saut vers un titre. Montré
/// d'office ; caché, il ne coûte rien. Aucune fenêtre n'est affichée (fenêtres hors écran, jamais mises devant).
@MainActor @Suite struct PlanDuDocumentEditeurTests {
    func reglages(montre: Bool = true) -> OutlineSettings {
        let r = OutlineSettings(defaults: AppDefaults.temporary())
        if !montre { r.isShown = false }
        return r
    }

    /// Une page longue : une intro, puis `n` sections de 30 lignes.
    static func longue(_ n: Int = 6) -> String {
        var s = "Intro de la page.\n\n"
        for i in 0..<n {
            s += (i % 2 == 0 ? "# Section \(i)\n\n" : "## Section \(i)\n\n")
            for k in 0..<30 { s += "Ligne \(k) de la section \(i).\n\n" }
        }
        return s
    }

    /// Met l'éditeur dans une fenêtre hors écran (jamais affichée) de la taille voulue, mis en page.
    @discardableResult
    func heberger(_ e: EditorController, largeur: CGFloat = 1100, hauteur: CGFloat = 600) throws -> NSWindow {
        e.finishStyling()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: largeur, height: hauteur), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.contentView = e.scrollView
        e.scrollView.frame = NSRect(x: 0, y: 0, width: largeur, height: hauteur)
        e.scrollView.layoutSubtreeIfNeeded()
        let lm = try #require(e.textView.textLayoutManager)
        lm.ensureLayout(for: lm.documentRange)
        lm.textViewportLayoutController.layoutViewport()
        #expect(!window.isVisible)
        return window
    }

    @Test func montreDOffice() {
        #expect(OutlineSettings(defaults: AppDefaults.temporary()).isShown, "montré d'office, comme dans Notion")
    }

    @Test func cacheSansAucunCout() {
        let r = reglages(montre: false)
        let e = editeur("# Un\n\n## Deux\n")
        let c = OutlineController(editor: e, settings: r)
        #expect(c.bars == nil, "aucune vue")
        #expect(!c.isObserving, "aucun observateur")
        e.taper("x")
        #expect(!c.isPending && c.headings.isEmpty, "rien de calculé ni de prévu")
        #expect(e.scrollView.subviews.allSatisfy { !($0 is OutlineBarsView) })
        // Montré puis caché : la vue part.
        r.isShown = true
        #expect(c.bars != nil && c.isObserving && c.headings.count == 2)
        r.isShown = false
        #expect(c.bars == nil && !c.isObserving)
        #expect(e.scrollView.subviews.allSatisfy { !($0 is OutlineBarsView) })
    }

    @Test func apparaitAvecDeuxTitresEtSuitLaFrappeEnDiffere() throws {
        let e = editeur("# Seul titre\n\nTexte\n")
        let c = OutlineController(editor: e, settings: reglages())
        let w = try heberger(e)
        defer { w.contentView = nil }
        c.flush()
        #expect(c.headings.map(\.title) == ["Seul titre"])
        #expect(!c.isVisible, "un seul titre : pas de plan")
        e.textView.setSelectedRange(NSRange(location: e.text.utf16.count, length: 0))
        e.taper("\n## Deuxième")
        #expect(c.isPending, "relu après une pause")
        #expect(c.headings.count == 1, "pas à chaque touche")
        c.flush()
        #expect(!c.isPending)
        #expect(c.headings.map(\.title) == ["Seul titre", "Deuxième"])
        #expect(c.isVisible)
    }

    @Test func fenetreEtroiteSansPlan() throws {
        let e = editeur(Self.longue(3))
        let c = OutlineController(editor: e, settings: reglages())
        let w = try heberger(e, largeur: 760)
        defer { w.contentView = nil }
        c.flush()
        #expect(c.headings.count == 3)
        #expect(!c.fits && !c.isVisible, "la colonne couvrirait le texte")
        // La fenêtre s'élargit : le plan paraît, à droite du texte, sans le couvrir.
        e.scrollView.frame = NSRect(x: 0, y: 0, width: 1100, height: 600)
        e.scrollView.layoutSubtreeIfNeeded()
        #expect(c.fits && c.isVisible)
        let bars = try #require(c.bars)
        let tv = e.textView
        let colonne = e.scrollView.convert(NSPoint(x: tv.textContainerOrigin.x + (tv.textContainer?.size.width ?? 0), y: 0), from: tv).x
        #expect(bars.frame.minX > colonne, "à droite du texte : \(bars.frame) / \(colonne)")
        #expect(bars.frame.maxX <= e.scrollView.contentView.frame.maxX)
    }

    @Test func pasDePlanPourCodeEtTexte() throws {
        let e = editeur("# Un\n\n## Deux\n")
        let c = OutlineController(editor: e, settings: reglages())
        let w = try heberger(e)
        defer { w.contentView = nil }
        c.flush()
        #expect(c.isVisible)
        e.documentKind = .plainText
        #expect(c.headings.isEmpty && !c.isVisible, ".txt : pas de plan")
        e.documentKind = .code(.python)
        #expect(c.headings.isEmpty && !c.isVisible, "code : pas de plan")
        e.documentKind = .markdown
        #expect(c.headings.count == 2 && c.isVisible, "retour au markdown")
    }

    @Test func sautEtSectionCourante() throws {
        let e = editeur(Self.longue())
        let c = OutlineController(editor: e, settings: reglages())
        let w = try heberger(e)
        defer { w.contentView = nil }
        c.flush()
        #expect(c.headings.count == 6)
        #expect(c.current == nil, "en haut : l'intro, avant le premier titre")
        let clip = e.scrollView.contentView
        let lm = try #require(e.textView.textLayoutManager)
        let cs = try #require(lm.textContentManager as? NSTextContentStorage)
        for i in [3, 1, 5] {
            c.jump(to: i, animated: false)
            let h = c.headings[i]
            #expect(e.textView.selectedRange() == NSRange(location: h.textStart, length: 0), "curseur au début du titre \(i)")
            #expect(c.current == i, "section courante après le saut vers \(i)")
            // Le titre est en haut de la page visible, un peu d'air au-dessus (sauf tout en bas du texte).
            let loc = try #require(cs.location(cs.documentRange.location, offsetBy: h.lineStart))
            let frag = try #require(lm.textLayoutFragment(for: loc))
            let y = frag.layoutFragmentFrame.minY + e.textView.textContainerOrigin.y - clip.bounds.minY
            let enBas = clip.bounds.maxY >= e.textView.frame.height - 1
            #expect((abs(y - OutlineController.jumpTopGap) < 2) || (enBas && y >= 0 && y < clip.bounds.height), "titre \(i) à \(y)")
        }
        // Défilement à la main : la section suit.
        clip.setBoundsOrigin(.zero)
        e.scrollView.reflectScrolledClipView(clip)
        #expect(c.current == nil)
        clip.setBoundsOrigin(NSPoint(x: 0, y: e.textView.frame.height - clip.bounds.height))
        e.scrollView.reflectScrolledClipView(clip)
        #expect(c.current == 5, "tout en bas : la dernière section")
        #expect(c.bars?.current == 5, "le trait surligné suit")
    }

    /// Une page courte ne défile pas : le titre choisi devient quand même la section courante, jusqu'au prochain
    /// défilement.
    @Test func pageCourteLeTitreChoisiEstCourant() throws {
        let e = editeur("# Un\n\ntexte\n\n## Deux\n\ntexte\n\n## Trois\n")
        let c = OutlineController(editor: e, settings: reglages())
        let w = try heberger(e)
        defer { w.contentView = nil }
        c.flush()
        #expect(c.current == 0)
        c.jump(to: 2, animated: false)
        #expect(c.current == 2 && c.bars?.current == 2)
        // Le texte change : la section se recalcule d'après la page.
        e.taper("x")
        c.flush()
        #expect(c.current == 0)
    }

    @Test func survolSimuleOuvreLaListeEtSePeutLire() throws {
        let e = editeur(Self.longue(4))
        let c = OutlineController(editor: e, settings: reglages())
        let w = try heberger(e)
        defer { w.contentView = nil }
        c.flush()
        let bars = try #require(c.bars)
        // VoiceOver : la colonne est une liste « Outline » de boutons nommés des titres, même sans survol.
        #expect(bars.isAccessibilityElement() && bars.accessibilityRole() == .list && bars.accessibilityLabel() == "Outline")
        let items = try #require(bars.accessibilityChildren() as? [NSAccessibilityElement])
        #expect(items.map { $0.accessibilityLabel() ?? "" } == c.headings.map(\.title))
        #expect(items.allSatisfy { $0.accessibilityRole() == .button })
        #expect(items[1].accessibilityHelp() == "Heading level 2")
        #expect(items[2].accessibilityFrameInParentSpace().height > 0)

        c.hover(bars: true)
        let panel = try #require(c.panel)
        #expect(panel.superview === e.scrollView)
        #expect(panel.list.headings.map(\.title) == c.headings.map(\.title))
        #expect(panel.list.accessibilityRole() == .list)
        #expect((panel.list.accessibilityChildren() ?? []).count == 4)
        #expect(panel.frame.maxX <= e.scrollView.contentView.frame.maxX, "dans la page")
        // « Appuyer » (VoiceOver) sur un titre de la liste y saute.
        let row = try #require(panel.list.accessibilityChildren()?[2] as? NSAccessibilityElement)
        #expect(row.accessibilityPerformPress())
        #expect(c.current == 2 && panel.list.current == 2)
        // Un clic sur une ligne aussi.
        #expect(panel.list.row(at: NSPoint(x: 20, y: panel.list.rowRect(3).midY)) == 3)
        // La souris passe des traits à la liste : elle reste ouverte ; elle quitte les deux : fermée peu après.
        c.hover(bars: false)
        c.hover(panel: true)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        #expect(c.panel != nil)
        c.hover(panel: false)
        #expect(c.panel != nil, "pas tout de suite")
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        #expect(c.panel == nil)
    }

    @Test func tresLongPlanResteDansLaPage() throws {
        var s = ""
        for i in 0..<400 { s += "\(i % 3 == 0 ? "#" : "###") Titre \(i)\n\ntexte\n\n" }
        let e = editeur(s)
        let c = OutlineController(editor: e, settings: reglages())
        let w = try heberger(e)
        defer { w.contentView = nil }
        c.flush()
        let bars = try #require(c.bars)
        #expect(c.isVisible)
        #expect(bars.frame.height <= e.scrollView.contentView.frame.height * 0.7 + 1, "traits tassés : \(bars.frame)")
        #expect(bars.shown.count < 400, "les titres les plus profonds omis dans les traits")
        c.openPanel()
        let panel = try #require(c.panel)
        #expect(panel.list.headings.count == 400, "la liste les a tous (avec une barre de défilement)")
        #expect(panel.frame.height <= e.scrollView.contentView.frame.height)
    }

    @Test func grosFichierAttendPlusLongtemps() {
        #expect(OutlineController.delay(forLength: 1_000) < OutlineController.delay(forLength: 2_000_000))
        #expect(OutlineController.delay(forLength: 2_000_000) <= 1)
    }

    /// Rendus hors écran, en clair et en sombre, plan fermé (traits) et ouvert (survol simulé) : de l'encre dans la
    /// colonne de traits et dans la liste. Avec `SUPERDOWN_RENDUS=1`, les images vont dans
    /// `build.noindex/banc/plan-du-document/`.
    @Test func rendusClairEtSombre() throws {
        let texte = "# Plan du document\n\nUne page avec des titres.\n\n## Introduction\n\nDu texte.\n\n## Une section **importante**\n\n### Un détail\n\nEncore du texte.\n\n### Un autre détail\n\n## Conclusion\n\nFin.\n"
        let dossier = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../build.noindex/banc/plan-du-document").standardizedFileURL
        for (nom, fichier) in [(NSAppearance.Name.aqua, "clair"), (.darkAqua, "sombre")] {
            for ouvert in [false, true] {
                let e = editeur(texte)
                let c = OutlineController(editor: e, settings: reglages())
                let w = try heberger(e, largeur: 1100, hauteur: 520)
                defer { w.contentView = nil }
                w.appearance = NSAppearance(named: nom)
                c.flush()
                c.jump(to: 2, animated: false)
                let bars = try #require(c.bars)
                #expect(c.isVisible)
                if ouvert {
                    c.openPanel()
                    c.panel?.list.setHovered(4)
                }
                let v = e.scrollView
                v.layoutSubtreeIfNeeded()
                let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
                v.effectiveAppearance.performAsCurrentDrawingAppearance { v.cacheDisplay(in: v.bounds, to: rep) }
                let zone: NSView = ouvert ? try #require(c.panel) : bars
                #expect(encre(rep, v, zone.frame) > 10, "de l'encre dans \(ouvert ? "la liste" : "les traits") (\(fichier))")
                if ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS"] == "1" {
                    try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
                    let png = try #require(rep.representation(using: .png, properties: [:]))
                    try png.write(to: dossier.appendingPathComponent("plan-\(ouvert ? "ouvert" : "ferme")-\(fichier).png"))
                }
            }
        }
    }

    /// Nombre de pixels nettement différents du fond dans le cadre `r` (coordonnées de `v`).
    func encre(_ rep: NSBitmapImageRep, _ v: NSView, _ r: NSRect) -> Int {
        let echelle = CGFloat(rep.pixelsWide) / v.bounds.width
        let yHaut = v.isFlipped ? r.minY : v.bounds.height - r.maxY
        guard let fond = rep.colorAt(x: Int((r.minX + 2) * echelle), y: Int((yHaut + 2) * echelle)) else { return 0 }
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
