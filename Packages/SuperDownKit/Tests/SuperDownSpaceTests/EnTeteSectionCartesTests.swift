import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// L'en-tête du Space dans la barre (« Notes », avec ··· + à droite, avec chevron) : le texte plus gros que les lignes, son
/// bord gauche sur celui de l'icône de dossier des lignes de premier niveau, et les boutons centrés sur lui (demande
/// du propriétaire, 2026-11-10).
@MainActor @Suite struct EnTeteSectionCartesTests {
    /// Une fenêtre de 1 000 × 700 en sombre, la barre mise en page.
    private func fenetre(_ t: SpaceTemp) -> SpaceWindowController {
        let c = SpaceWindowController(space: t.space, theme: EditorTheme())
        c.window?.appearance = NSAppearance(named: .darkAqua)
        c.window?.setFrame(NSRect(x: 0, y: 0, width: 1000, height: 700), display: false)
        c.window?.contentView?.layoutSubtreeIfNeeded()
        c.sidebar.outline.layoutSubtreeIfNeeded()
        return c
    }

    private func cellule(_ o: NSOutlineView, _ r: Int) -> SidebarCell {
        let cell = o.view(atColumn: 0, row: r, makeIfNecessary: true) as! SidebarCell
        cell.layoutSubtreeIfNeeded()
        return cell
    }

    /// Le bord gauche de ce qui est dessiné dans `rect` (repère de la liste), en points : le titre pour l'en-tête (son
    /// chevron est à gauche), la cellule pour un dossier (sa flèche de dépliage est hors de la cellule).
    private func encreAGauche(_ o: NSOutlineView, dans rect: NSRect) -> CGFloat {
        let rep = o.bitmapImageRepForCachingDisplay(in: rect)!
        o.cacheDisplay(in: rect, to: rep)
        let fond = rep.colorAt(x: rep.pixelsWide - 1, y: rep.pixelsHigh / 2)!.brightnessComponent
        var minX = Int.max
        for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide where x < minX {
            if abs(rep.colorAt(x: x, y: y)!.brightnessComponent - fond) > 0.25 { minX = x }
        }}
        return rect.minX + CGFloat(minX) * rect.width / CGFloat(rep.pixelsWide)
    }

    /// La hauteur de ce qui est dessiné dans la moitié gauche de la cellule (le texte), en points. Le nom du Space de test
    /// (« superdown-space-… ») a des lettres montantes et descendantes : ~10,5 pt en 11 pt, ~12,5 pt en 13 pt.
    private func hauteurEncre(_ o: NSOutlineView, _ r: Int) -> CGFloat {
        let cell = cellule(o, r)
        let rect = cell.convert(cell.bounds, to: o)
        let rep = o.bitmapImageRepForCachingDisplay(in: rect)!
        o.cacheDisplay(in: rect, to: rep)
        let fond = rep.colorAt(x: 0, y: rep.pixelsHigh / 2)!.brightnessComponent
        var minY = Int.max, maxY = -1
        for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide / 2 where abs(rep.colorAt(x: x, y: y)!.brightnessComponent - fond) > 0.25 {
            minY = min(minY, y); maxY = max(maxY, y)
        }}
        return CGFloat(maxY - minY + 1) * rect.height / CGFloat(rep.pixelsHigh)
    }

    /// Le titre dessiné ne touche ni le haut ni le bas de sa ligne (sinon il est coupé).
    private func rienDeCoupe(_ o: NSOutlineView, _ r: Int) -> Bool {
        let cell = cellule(o, r)
        let tf = cell.textField!
        let rect = tf.convert(tf.bounds, to: o).intersection(o.rect(ofRow: r)).insetBy(dx: 0, dy: -0.5)
        let ligne = o.rect(ofRow: r)
        let zone = NSRect(x: rect.minX, y: ligne.minY, width: rect.width, height: ligne.height)
        let rep = o.bitmapImageRepForCachingDisplay(in: zone)!
        o.cacheDisplay(in: zone, to: rep)
        let fond = rep.colorAt(x: rep.pixelsWide - 1, y: rep.pixelsHigh / 2)!.brightnessComponent
        var minY = Int.max, maxY = -1
        for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide where abs(rep.colorAt(x: x, y: y)!.brightnessComponent - fond) > 0.25 {
            minY = min(minY, y); maxY = max(maxY, y)
        }}
        return maxY >= 0 && minY > 0 && maxY < rep.pixelsHigh - 1 && tf.frame.height >= tf.intrinsicContentSize.height - 0.5
    }

    /// La police et la couleur du texte tel qu'il est dessiné.
    private func dessinee(_ cell: SidebarCell) -> (font: NSFont?, couleur: NSColor?) {
        let a = cell.textField!.attributedStringValue
        guard a.length > 0 else { return (nil, nil) }
        return (a.attribute(.font, at: 0, effectiveRange: nil) as? NSFont,
                a.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
    }

    private func ligne(_ o: NSOutlineView, titre: String) -> Int {
        (0..<o.numberOfRows).first { (o.view(atColumn: 0, row: $0, makeIfNecessary: true) as? SidebarCell)?.textField?.stringValue == titre }!
    }

    @Test func lEnTeteEstPlusGrosQueLesLignesEtAligneSurLIconeDeDossier() throws {
        let t = try SpaceTemp(["Code Notes/A.md": "a", "B.md": "b"])
        let c = fenetre(t)
        let o = c.sidebar.outline
        let entete = cellule(o, 0)
        #expect(c.sidebar.outlineView(o, isGroupItem: o.item(atRow: 0)!))
        let dossier = ligne(o, titre: "Code Notes")
        let page = cellule(o, dossier)
        // Plus gros que les lignes (demande du propriétaire, 2026-11-10 : le titre du Space se voit comme un titre),
        // en demi-gras et dans la même couleur que les noms des pages et dossiers (demande du 2026-11-18). Lu dans le
        // texte attribué, celui qui est dessiné : macOS y met sa police d'en-tête (11 pt) sans toucher à `font`.
        let police = try #require(dessinee(entete).font)
        #expect(police.pointSize >= (dessinee(page).font?.pointSize ?? 99) + 2)
        #expect(police.pointSize == SidebarCell.headerFontSize && police.pointSize == 20)
        #expect(dessinee(entete).couleur == .labelColor)
        #expect(entete.textField?.textColor == .labelColor)
        #expect(entete.textField?.textColor == page.textField?.textColor)
        #expect(hauteurEncre(o, 0) >= 18.5, "le texte dessiné est en 20 pt (pas les 11 pt de macOS)")
        #expect(rienDeCoupe(o, 0), "le haut ou le bas du titre est coupé par la ligne")
        #expect(o.rect(ofRow: 0).height == SidebarCell.headerRowHeight && SidebarCell.headerRowHeight > 19, "ligne d'en-tête agrandie")
        #expect(o.rect(ofRow: dossier).height == 32, "les autres lignes gardent leur hauteur")
        let poids = (police.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any])?[.weight] as? CGFloat
        #expect((poids ?? 0) >= NSFont.Weight.semibold.rawValue - 0.01)
        // Q137 : titre au bord des icônes, à droite du chevron, comme Favorites.
        let tf0 = try #require(entete.textField)
        let texte = encreAGauche(o, dans: tf0.convert(tf0.bounds, to: o))
        let icone = try #require(page.imageView)
        let bordIcone = icone.convert(icone.bounds, to: o).minX
        #expect(abs(texte - bordIcone) <= 2, "titre à \(texte), icône à \(bordIcone)")
        _ = page
        // ··· et + (au survol) et ⌄ (bouton de la section) centrés verticalement sur le texte, à un point près.
        entete.setHover(true)
        entete.layoutSubtreeIfNeeded()
        let tf = try #require(entete.textField)
        let milieu = tf.convert(tf.bounds, to: o).midY
        let boutons = entete.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden }
        #expect(boutons.count == 2)
        for b in boutons { #expect(abs(b.convert(b.bounds, to: o).midY - milieu) <= 1) }
        // Le chevron du Space est à gauche, comme Favorites.
        #expect((o.rowView(atRow: 0, makeIfNecessary: false) as? SidebarRowView)?.sectionChevron != nil)
        // Le texte tient dans la ligne, sans être coupé en hauteur.
        #expect(tf.frame.height >= tf.intrinsicContentSize.height - 0.5)
        #expect(o.rect(ofRow: 0).height >= tf.frame.height)
    }

    /// Une cellule d'en-tête réutilisée pour une ligne ordinaire (défilement, changement de Space) reprend le style des
    /// lignes.
    @Test func celluleReutiliseeReprendLeStyleDesLignes() throws {
        let t = try SpaceTemp(["Code Notes/A.md": "a"])
        let c = fenetre(t)
        let o = c.sidebar.outline
        let entete = cellule(o, 0)
        let item = try #require(o.item(atRow: ligne(o, titre: "Code Notes")) as? SidebarItem)
        entete.configure(item, sidebar: c.sidebar)
        entete.textField?.font = .systemFont(ofSize: 13)
        #expect(entete.textField?.font == .systemFont(ofSize: 13))
        entete.textField?.attributedStringValue = NSAttributedString(string: "x", attributes: [.font: NSFont.systemFont(ofSize: 11)])
        #expect(dessinee(entete).font?.pointSize == 11, "une ligne ordinaire laisse passer le texte attribué")
        #expect(entete.textField?.textColor == .labelColor)
        #expect(entete.headerTextX == nil)
    }

    private func rvb(_ couleur: NSColor, sombre: Bool) -> [Int] {
        var r: [Int] = []
        NSAppearance(named: sombre ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            let c = couleur.usingColorSpace(.sRGB)!
            r = [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent].map { Int(($0 * 255).rounded()) }
        }
        return r
    }

    /// La luminosité (0 = noir, 1 = blanc) de l'encre d'un champ sur le rendu hors écran de la carte latérale.
    private func luminositeEncre(_ champ: NSTextField, sur panneau: NSView, bitmap: NSBitmapImageRep, sombre: Bool) -> CGFloat {
        let rect = champ.convert(champ.bounds, to: panneau).intersection(panneau.bounds)
        let echelle = CGFloat(bitmap.pixelsWide) / panneau.bounds.width
        var retenue: CGFloat = sombre ? 0 : 1
        let x0 = max(0, Int(rect.minX * echelle)), x1 = min(bitmap.pixelsWide - 1, Int(rect.maxX * echelle))
        let y0 = max(0, Int(rect.minY * echelle)), y1 = min(bitmap.pixelsHigh - 1, Int(rect.maxY * echelle))
        guard x0 <= x1, y0 <= y1 else { return retenue }
        for y in y0...y1 { for x in x0...x1 {
            let py = panneau.isFlipped ? y : bitmap.pixelsHigh - 1 - y
            guard let c = bitmap.colorAt(x: x, y: py)?.usingColorSpace(.sRGB) else { continue }
            retenue = sombre ? max(retenue, c.brightnessComponent) : min(retenue, c.brightnessComponent)
        }}
        return retenue
    }

    /// Demande du propriétaire (2026-11-18) : tous les titres de section disponibles (Pinned, Favorites, dossier du Space,
    /// emplacement externe) prennent exactement la même couleur dynamique que les noms des pages et dossiers (`.labelColor`,
    /// noir en clair, blanc en sombre), en gardant leur taille (20 pt), leur graisse (demi-gras) et leur alignement. Un
    /// emplacement externe manquant reste en `.tertiaryLabelColor`.
    @Test(arguments: [false, true]) func titresDeSectionDeLaMemeCouleurQueLesNomsDeFichiers(sombre: Bool) throws {
        let store = SpaceStore(defaults: AppDefaults.temporary())
        let t = try SpaceTemp(["Notes/Code Notes/A.md": "a", "Notes/Welcome.md": "w"], store: store)
        let notesURL = t.url.appendingPathComponent("Notes", isDirectory: true)
        let space = store.space(forRoot: notesURL)
        let ext = try SpaceTemp(["Partage.md": "p"], store: store)
        #expect(space.addExternal(ext.url))
        let manquantURL = t.url.appendingPathComponent("Absent", isDirectory: true)
        try FileManager.default.createDirectory(at: manquantURL, withIntermediateDirectories: true)
        #expect(space.addExternal(manquantURL))
        try FileManager.default.removeItem(at: manquantURL)
        let welcome = notesURL.appendingPathComponent("Welcome.md")
        store.pin(welcome)
        try space.setFavorite(welcome, true)

        let c = SpaceWindowController(space: space, theme: EditorTheme(), preferences: AppDefaults.temporary())
        let apparence = NSAppearance(named: sombre ? .darkAqua : .aqua)!
        c.window?.appearance = apparence
        for _ in 0..<3 {
            c.window?.setFrame(NSRect(x: 0, y: 0, width: 1000, height: 700), display: true)
            c.window?.layoutIfNeeded(); c.window?.displayIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        let o = c.sidebar.outline
        o.expandItem(nil, expandChildren: true)
        c.window?.contentView?.layoutSubtreeIfNeeded()
        o.layoutSubtreeIfNeeded()

        let dossierRow = try #require((0..<o.numberOfRows).first {
            if case .node(let n) = (o.item(atRow: $0) as? SidebarItem)?.kind { return n.kind == .group && n.title == "Code Notes" }
            return false
        })
        let pageRow = try #require((0..<o.numberOfRows).first {
            if case .node(let n) = (o.item(atRow: $0) as? SidebarItem)?.kind { return n.kind == .page && n.title == "Welcome" }
            return false
        })
        let cellDossier = cellule(o, dossierRow)
        let cellPage = cellule(o, pageRow)
        let couleurFichier = try #require(cellPage.textField?.textColor)
        #expect(couleurFichier == .labelColor)
        #expect(cellDossier.textField?.textColor == couleurFichier)
        #expect(dessinee(cellPage).couleur == couleurFichier)
        #expect(dessinee(cellDossier).couleur == couleurFichier)

        let panneau = (try #require(c.window?.contentViewController as? BarreEnCartesController)).panneau
        let bitmap = try #require(panneau.bitmapImageRepForCachingDisplay(in: panneau.bounds))
        apparence.performAsCurrentDrawingAppearance { panneau.cacheDisplay(in: panneau.bounds, to: bitmap) }

        var sectionsVues: Set<String> = []
        var manquantVu = false
        for r in 0..<o.numberOfRows {
            guard let item = o.item(atRow: r) as? SidebarItem, item.isSection else { continue }
            let cell = cellule(o, r)
            let nom = cell.textField?.stringValue ?? ""
            let police = try #require(dessinee(cell).font)
            #expect(police.pointSize == SidebarCell.headerFontSize && police.pointSize == 20, "\(nom) : taille")
            let poids = (police.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any])?[.weight] as? CGFloat
            #expect((poids ?? 0) >= NSFont.Weight.semibold.rawValue - 0.01, "\(nom) : graisse")
            #expect(cell.headerTextX != nil, "\(nom) : place")

            if case .locationSection(let l, _) = item.kind, !l.available {
                #expect(cell.textField?.textColor == .tertiaryLabelColor, "\(nom) : manquant")
                #expect(dessinee(cell).couleur == .tertiaryLabelColor, "\(nom) : manquant attribué")
                manquantVu = true
                continue
            }
            #expect(cell.textField?.textColor == couleurFichier, "\(nom) : textColor")
            #expect(dessinee(cell).couleur == couleurFichier, "\(nom) : couleur attribuée")
            #expect(rvb(try #require(dessinee(cell).couleur), sombre: sombre) == rvb(couleurFichier, sombre: sombre), "\(nom) : sRGB")
            let lum = luminositeEncre(try #require(cell.textField), sur: panneau, bitmap: bitmap, sombre: sombre)
            #expect(sombre ? lum > 0.90 : lum < 0.20, "\(nom) : luminosité de l'encre \(lum) (sombre=\(sombre))")
            sectionsVues.insert(nom)
        }
        #expect(sectionsVues == ["Pinned", "Favorites", "Notes", ext.url.lastPathComponent], "sections vues : \(sectionsVues)")
        #expect(manquantVu)
    }

    /// Rendus hors écran de la barre latérale en clair et en sombre dans `build.noindex/banc/rendus-titres-sections/`.
    @Test func rendusClairEtSombre() throws {
        let dossier = URL(fileURLWithPath: #filePath)
            .appendingPathComponent("../../../../../build.noindex/banc/rendus-titres-sections").standardizedFileURL
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)

        let store = SpaceStore(defaults: AppDefaults.temporary())
        let t = try SpaceTemp([
            "Notes/Code Notes/App idea.md": "a",
            "Notes/Meeting notes.md": "m",
            "Notes/Reading list.md": "r",
            "Notes/Welcome.md": "w",
            "Archive/2025.md": "2",
        ], store: store)
        let notesURL = t.url.appendingPathComponent("Notes", isDirectory: true)
        let archiveURL = t.url.appendingPathComponent("Archive", isDirectory: true)
        let space = store.space(forRoot: notesURL)
        #expect(space.addExternal(archiveURL))
        let welcome = notesURL.appendingPathComponent("Welcome.md")
        let reading = notesURL.appendingPathComponent("Reading list.md")
        store.pin(welcome)
        try space.setFavorite(reading, true)

        for (nom, sombre) in [("clair", false), ("sombre", true)] {
            space.expanded = []
            let c = SpaceWindowController(space: space, theme: EditorTheme(), preferences: AppDefaults.temporary())
            let apparence = NSAppearance(named: sombre ? .darkAqua : .aqua)!
            c.window?.appearance = apparence
            let o = c.sidebar.outline
            o.expandItem(nil, expandChildren: true)
            for _ in 0..<3 {
                c.window?.setFrame(NSRect(x: 0, y: 0, width: 1000, height: 700), display: true)
                c.window?.layoutIfNeeded(); c.window?.displayIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            c.window?.contentView?.layoutSubtreeIfNeeded()
            o.layoutSubtreeIfNeeded()

            let panneau = (try #require(c.window?.contentViewController as? BarreEnCartesController)).panneau
            let bitmap = try #require(panneau.bitmapImageRepForCachingDisplay(in: panneau.bounds))
            apparence.performAsCurrentDrawingAppearance { panneau.cacheDisplay(in: panneau.bounds, to: bitmap) }
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: dossier.appendingPathComponent("\(nom).png"))

            for titre in ["Pinned", "Favorites", "Notes", "Archive"] {
                let r = ligne(o, titre: titre)
                let cell = cellule(o, r)
                let lum = luminositeEncre(try #require(cell.textField), sur: panneau, bitmap: bitmap, sombre: sombre)
                #expect(sombre ? lum > 0.90 : lum < 0.20, "\(nom) / \(titre) : luminosité \(lum)")
            }
        }
    }
}
