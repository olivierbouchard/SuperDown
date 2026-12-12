import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore

/// Issues #13 (boutons « + » et « ⋯ » restés affichés après un défilement) et #14 (dossier de la page ouverte
/// rouvert tout seul).
@MainActor @Suite(.serialized) struct BarreLateraleSurvolEtDepliageTests {
    /// Une barre latérale de 30 pages, assez haute pour défiler, dans une fenêtre jamais affichée.
    private func barreLongue() throws -> (SpaceTemp, NSClipView) {
        var fichiers: [String: String] = [:]
        for n in 10..<40 { fichiers["P\(n).md"] = "x" }
        let t = try SpaceTemp(fichiers)
        // Toute la fenêtre : la barre reçoit sa taille de la carte latérale.
        _ = t.fenetre.sidebar.view
        t.fenetre.window?.contentView?.layoutSubtreeIfNeeded()
        let clip = try #require(t.fenetre.sidebar.outline.enclosingScrollView?.contentView)
        return (t, clip)
    }

    private func entrer(_ ligne: Int, _ o: SidebarOutlineView) throws {
        let row = try #require(o.rowView(atRow: ligne, makeIfNecessary: true))
        let e = try #require(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
                                                    windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        row.mouseEntered(with: e)
    }

    /// Les lignes dont les boutons sont affichés.
    private func survolees(_ o: SidebarOutlineView) -> [Int] {
        let visibles = o.rows(in: o.visibleRect)
        return (visibles.location..<visibles.location + visibles.length).filter {
            (o.view(atColumn: 0, row: $0, makeIfNecessary: false) as? SidebarCell)?.buttonsShown == true
        }
    }

    @Test func unSeulJeuDeBoutonsPendantEtApresLeDefilement() throws {
        let (t, clip) = try barreLongue()
        let o = t.fenetre.sidebar.outline
        // La souris reste immobile à l'écran, 60 pt sous le haut de la zone visible.
        o.mouseOverride = { NSPoint(x: 100, y: clip.bounds.minY + 60) }
        let avant = o.row(at: o.mouseOverride!()!)
        try entrer(avant, o)
        #expect(survolees(o) == [avant])

        for decalage in [90.0, 200.0, 40.0] {
            clip.scroll(to: NSPoint(x: 0, y: decalage))
            t.fenetre.sidebar.view.layoutSubtreeIfNeeded()
            let sous = o.row(at: o.mouseOverride!()!)
            #expect(survolees(o) == [sous], "décalage \(decalage)")
        }
    }

    @Test func entrerSansSortirNeLaisseQuUnSeulJeu() throws {
        let (t, clip) = try barreLongue()
        let o = t.fenetre.sidebar.outline
        o.mouseOverride = { NSPoint(x: 100, y: clip.bounds.minY + 60) }
        try entrer(o.row(at: o.mouseOverride!()!), o)
        clip.scroll(to: NSPoint(x: 0, y: 110))
        // macOS n'envoie pas le « sorti » de l'ancienne ligne : seul « entré » de la nouvelle arrive.
        let sous = o.row(at: o.mouseOverride!()!)
        try entrer(sous, o)
        #expect(survolees(o) == [sous])
    }

    @Test func aucunBoutonQuandLaSourisSortDeLaListe() throws {
        let (t, clip) = try barreLongue()
        let o = t.fenetre.sidebar.outline
        o.mouseOverride = { NSPoint(x: 100, y: clip.bounds.minY + 60) }
        try entrer(o.row(at: o.mouseOverride!()!), o)
        #expect(survolees(o).count == 1)
        o.mouseOverride = { nil }
        clip.scroll(to: NSPoint(x: 0, y: 70))
        #expect(survolees(o).isEmpty)
        // Sortie sans défilement : l'événement « sorti » d'une ligne suffit.
        o.mouseOverride = { NSPoint(x: 100, y: clip.bounds.minY + 60) }
        try entrer(o.row(at: o.mouseOverride!()!), o)
        o.mouseOverride = { nil }
        let row = try #require(o.rowView(atRow: o.row(at: NSPoint(x: 100, y: clip.bounds.minY + 60)), makeIfNecessary: false))
        let e = try #require(NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 0,
                                                    windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        row.mouseExited(with: e)
        #expect(survolees(o).isEmpty)
    }

    private static let dossier = ["Notes/Idée.md": "i", "Notes/Autre.md": "a", "Accueil.md": "a"]

    @Test func unDossierReferméResteFermé() throws {
        let t = try SpaceTemp(Self.dossier)
        let idee = t.url.appendingPathComponent("Notes/Idée.md")
        t.fenetre.open(idee)
        #expect(t.lignes.contains("  Idée"))
        let o = t.fenetre.sidebar.outline
        o.collapseItem(try #require(t.element("Notes")))
        #expect(!t.lignes.contains("  Idée"))
        // Un rechargement (disque modifié, page enregistrée…) ne le rouvre pas.
        t.fenetre.sidebar.reload()
        #expect(!t.lignes.contains("  Idée"))
        t.fenetre.sidebar.diskChanged()
        #expect(!t.lignes.contains("  Idée"))
        #expect(t.fenetre.sidebar.currentPage?.standardizedFileURL == idee.standardizedFileURL)
        #expect(!t.space.expanded.contains { $0.hasSuffix("/Notes") })
    }

    @Test func ouvrirUneAutrePageDuDossierLeRouvre() throws {
        let t = try SpaceTemp(Self.dossier)
        t.fenetre.open(t.url.appendingPathComponent("Notes/Idée.md"))
        let o = t.fenetre.sidebar.outline
        o.collapseItem(try #require(t.element("Notes")))
        t.fenetre.sidebar.reload()
        t.fenetre.open(t.url.appendingPathComponent("Notes/Autre.md"))
        #expect(t.lignes.contains("  Autre"))
        #expect((o.item(atRow: o.selectedRow) as? SidebarItem)?.node?.title == "Autre")
    }

    @Test func depliageManuelRetrouveLaSurbrillance() throws {
        let t = try SpaceTemp(Self.dossier)
        t.fenetre.open(t.url.appendingPathComponent("Notes/Idée.md"))
        let o = t.fenetre.sidebar.outline
        let notes = try #require(t.element("Notes"))
        o.collapseItem(notes)
        t.fenetre.sidebar.reload()
        o.expandItem(try #require(t.element("Notes")))
        #expect((o.item(atRow: o.selectedRow) as? SidebarItem)?.node?.title == "Idée")
    }

    @Test func premiereOuvertureRevelePage() throws {
        let t = try SpaceTemp(Self.dossier)
        // Page connue avant que la vue de la barre ne soit chargée.
        let barre = SidebarController(space: t.space)
        barre.currentPage = t.url.appendingPathComponent("Notes/Idée.md")
        _ = barre.view
        let o = barre.outline
        #expect((o.item(atRow: o.selectedRow) as? SidebarItem)?.node?.title == "Idée")
    }

    @Test func pasDeBoutonsSousLaSourisHorsDeLaZoneVisible() throws {
        let (t, clip) = try barreLongue()
        let o = t.fenetre.sidebar.outline
        clip.scroll(to: NSPoint(x: 0, y: 10))
        o.mouseOverride = { NSPoint(x: 100, y: clip.bounds.minY + 60) }
        try entrer(o.row(at: o.mouseOverride!()!), o)
        #expect(survolees(o).count == 1)
        // Un point sous le bas de la zone visible tombe sur une ligne coupée, mais la souris n'est plus dans la liste.
        o.mouseOverride = { NSPoint(x: 100, y: clip.bounds.maxY + 1) }
        o.updateHover()
        #expect(survolees(o).isEmpty)
    }
}
