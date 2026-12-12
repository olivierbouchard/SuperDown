import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Les icônes de page et de dossier de la barre latérale prennent le jaune du logo au lieu du bleu de macOS (demande du
/// propriétaire, 2026-11-14) : en clair le jaune le plus foncé du logo (#9C7A00, le bas du fond de l'icône claire), en
/// sombre le jaune le plus foncé du glyphe de l'icône sombre (#E0AE00) (Q88). L'étoile des Favoris aussi (Q89) ; les
/// icônes des autres fichiers ne changent pas.
@MainActor @Suite(.serialized) struct IconesJaunesTests {
    private func fenetre(_ t: SpaceTemp, sombre: Bool) -> SpaceWindowController {
        let c = SpaceWindowController(space: t.space, theme: EditorTheme(), preferences: AppDefaults.temporary())
        c.window?.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
        for _ in 0..<3 {
            c.window?.setFrame(NSRect(x: 0, y: 0, width: 1000, height: 700), display: true)
            c.window?.layoutIfNeeded(); c.window?.displayIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        return c
    }

    private func cellule(_ o: NSOutlineView, _ titre: String) -> SidebarCell? {
        (0..<o.numberOfRows).lazy.compactMap { o.view(atColumn: 0, row: $0, makeIfNecessary: true) as? SidebarCell }
            .first { $0.textField?.stringValue == titre }
    }

    private func rvb(_ couleur: NSColor, sombre: Bool) -> [Int] {
        var r: [Int] = []
        NSAppearance(named: sombre ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            let c = couleur.usingColorSpace(.sRGB)!
            r = [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
        }
        return r
    }

    /// Le contraste WCAG entre deux couleurs sRGB (0…255).
    private func contraste(_ a: [Int], _ b: [Int]) -> Double {
        func l(_ c: [Int]) -> Double {
            let v = c.map { Double($0) / 255 }.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]
        }
        let (x, y) = (l(a), l(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test func lesDeuxJaunesDuLogo() {
        #expect(rvb(SidebarCell.couleurIcone, sombre: false) == [0x9C, 0x7A, 0x00])
        #expect(rvb(SidebarCell.couleurIcone, sombre: true) == [0xE0, 0xAE, 0x00])
    }

    /// Lisibles : au moins 3:1 (le seuil des éléments graphiques) sur le fond de la carte latérale, dans chaque mode.
    @Test(arguments: [false, true]) func contrasteSurLaCarte(sombre: Bool) throws {
        let fond = rvb(BarreEnCartesController.fondCarteLaterale, sombre: sombre)
        let r = contraste(rvb(SidebarCell.couleurIcone, sombre: sombre), fond)
        #expect(r >= 3, "contraste \(r) sur \(fond)")
    }

    /// Pages et dossiers (dans le Space et dans Pinned) en jaune ; l'étoile et les autres fichiers sans teinte.
    @Test(arguments: [false, true]) func pagesEtDossiersEnJaune(sombre: Bool) throws {
        let store = SpaceStore(defaults: AppDefaults.temporary())
        let t = try SpaceTemp(["Code Notes/A.md": "a", "B.md": "b", "photo.png": "x"], store: store)
        store.pin(t.url.appendingPathComponent("B.md"))
        try t.space.setFavorite(t.url.appendingPathComponent("B.md"), true)
        t.space.showOtherFiles = true
        let c = fenetre(t, sombre: sombre)
        c.sidebar.reload()
        let o = c.sidebar.outline
        o.expandItem(nil, expandChildren: true)
        var jaunes = 0, neutres = 0
        for r in 0..<o.numberOfRows {
            guard let item = o.item(atRow: r) as? SidebarItem, let cel = o.view(atColumn: 0, row: r, makeIfNecessary: true) as? SidebarCell else { continue }
            let nom = cel.textField?.stringValue ?? ""
            switch item.kind {
            case .node(let n) where n.kind != .file:
                #expect(cel.imageView?.contentTintColor == SidebarCell.couleurIcone, "\(nom) : pas en jaune")
                jaunes += 1
            case .pinned:
                #expect(cel.imageView?.contentTintColor == SidebarCell.couleurIcone, "\(nom) (épinglé) : pas en jaune")
                jaunes += 1
            case .favorite:
                #expect(cel.imageView?.contentTintColor == SidebarCell.couleurIcone, "\(nom) (étoile) : pas en jaune")
                jaunes += 1
            case .node:
                #expect(cel.imageView?.contentTintColor == nil, "\(nom) : teinté")
                neutres += 1
            default: break
            }
        }
        // Code Notes, A, B, l'épinglé B, l'étoile du favori B ; le fichier PNG.
        #expect(jaunes == 5 && neutres == 1, "\(jaunes) jaunes, \(neutres) neutres")
        // Une cellule réutilisée : celle d'une page, reprise pour un autre fichier (le PNG), perd son jaune.
        let page = try #require((0..<o.numberOfRows).first { r in
            if case .node(let n) = (o.item(atRow: r) as? SidebarItem)?.kind { return n.kind == .page } else { return false } })
        let fichier = try #require((0..<o.numberOfRows).compactMap { o.item(atRow: $0) as? SidebarItem }.first {
            if case .node(let n) = $0.kind { return n.kind == .file } else { return false } })
        let cel = try #require(o.view(atColumn: 0, row: page, makeIfNecessary: true) as? SidebarCell)
        #expect(cel.imageView?.contentTintColor == SidebarCell.couleurIcone)
        cel.configure(fichier, sidebar: c.sidebar)
        #expect(cel.imageView?.contentTintColor == nil, "la cellule reprise garde le jaune")
    }

    /// Sur le rendu : l'icône d'une page est jaune (teinte de 40° à 55° ; le bleu d'avant était vers 215°).
    @Test(arguments: [false, true]) func iconeJauneSurLeRendu(sombre: Bool) throws {
        let t = try SpaceTemp(["B.md": "b"])
        let c = fenetre(t, sombre: sombre)
        let cel = try #require(cellule(c.sidebar.outline, "B"))
        let image = try #require(cel.imageView)
        let rep = try #require(image.bitmapImageRepForCachingDisplay(in: image.bounds))
        image.cacheDisplay(in: image.bounds, to: rep)
        var plusSature: NSColor?
        for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide {
            let p = rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
            if p.alphaComponent > 0.8, p.saturationComponent > (plusSature?.saturationComponent ?? 0) { plusSature = p }
        }}
        let p = try #require(plusSature, "rien de dessiné")
        #expect((40...55).contains(p.hueComponent * 360) && p.saturationComponent > 0.6, "teinte \(p.hueComponent * 360)°, saturation \(p.saturationComponent)")
    }
}
