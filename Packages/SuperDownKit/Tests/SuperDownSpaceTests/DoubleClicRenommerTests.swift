import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore

@MainActor @Suite struct DoubleClicRenommerTests {
    @Test func reglePureZoneEtDelai() {
        let cellBounds = NSRect(x: 0, y: 0, width: 240, height: 24)
        let textFrame = NSRect(x: 24, y: 4, width: 60, height: 16)

        // Flèche (triangle) à gauche de la cellule
        #expect(SidebarRenameRule.isPointOnName(pointInCell: NSPoint(x: -5, y: 12), textFrame: textFrame, cellBounds: cellBounds) == false)
        // Icône (x: 2..18)
        #expect(SidebarRenameRule.isPointOnName(pointInCell: NSPoint(x: 10, y: 12), textFrame: textFrame, cellBounds: cellBounds) == false)
        // Sur le texte du nom (x: 24..84)
        #expect(SidebarRenameRule.isPointOnName(pointInCell: NSPoint(x: 30, y: 12), textFrame: textFrame, cellBounds: cellBounds) == true)
        #expect(SidebarRenameRule.isPointOnName(pointInCell: NSPoint(x: 80, y: 12), textFrame: textFrame, cellBounds: cellBounds) == true)
        // Espace vide à droite du nom (x: 85..240)
        #expect(SidebarRenameRule.isPointOnName(pointInCell: NSPoint(x: 120, y: 12), textFrame: textFrame, cellBounds: cellBounds) == false)
        #expect(SidebarRenameRule.isPointOnName(pointInCell: NSPoint(x: 200, y: 12), textFrame: textFrame, cellBounds: cellBounds) == false)

        // Hors des limites verticales de la cellule
        #expect(SidebarRenameRule.isPointOnName(pointInCell: NSPoint(x: 30, y: -2), textFrame: textFrame, cellBounds: cellBounds) == false)
        #expect(SidebarRenameRule.isPointOnName(pointInCell: NSPoint(x: 30, y: 26), textFrame: textFrame, cellBounds: cellBounds) == false)

        // Règle du délai : fixe, 0,3 s entre les deux appuis (et non le délai de double-clic de macOS)
        #expect(SidebarRenameRule.maxDoubleClickInterval == 0.3)
        #expect(SidebarRenameRule.isDoubleClick(clickCount: 1, interval: 0.1) == false)
        #expect(SidebarRenameRule.isDoubleClick(clickCount: 2, interval: 0.15) == true)
        #expect(SidebarRenameRule.isDoubleClick(clickCount: 2, interval: 0.3) == true)
        #expect(SidebarRenameRule.isDoubleClick(clickCount: 2, interval: 0.35) == false)
        #expect(SidebarRenameRule.isDoubleClick(clickCount: 2, interval: 0.4) == false)
        // Intervalle inconnu : jamais de renommage
        #expect(SidebarRenameRule.isDoubleClick(clickCount: 2, interval: nil) == false)
    }

    @Test func intervalleMesureEntreLesDeuxAppuis() throws {
        let outline = SidebarOutlineView()
        #expect(outline.noteMouseDown(at: 100.0) == nil)
        let interval = outline.noteMouseDown(at: 100.2)
        #expect(abs(try #require(interval) - 0.2) < 1e-9)
        // L'intervalle se mesure toujours depuis l'appui précédent
        #expect(abs(try #require(outline.noteMouseDown(at: 100.9)) - 0.7) < 1e-9)
    }

    @Test func doubleClicSurNomSeulementDemarreRenommage() throws {
        let t = try SpaceTemp(["Dossier/SousPage.md": "x"])
        let sidebar = t.fenetre.sidebar
        let outline = sidebar.outline
        let row = outline.row(forItem: try #require(t.element("Dossier")))
        #expect(row >= 0)
        let cell = try #require(outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell)
        cell.layoutSubtreeIfNeeded()

        let textF = cell.nameFrame
        #expect(!textF.isEmpty)

        // 1. Double-clic sur l'icône : ne démarre PAS le renommage
        sidebar.handleDoubleClick(row: row, pointInCell: NSPoint(x: 10, y: 12), clickCount: 2, interval: 0.2)
        #expect(cell.textField?.currentEditor() == nil)

        // 2. Double-clic sur l'espace vide : ne démarre PAS le renommage
        sidebar.handleDoubleClick(row: row, pointInCell: NSPoint(x: textF.maxX + 40, y: 12), clickCount: 2, interval: 0.2)
        #expect(cell.textField?.currentEditor() == nil)

        // 3. Double-clic sur la flèche (x < 0) : ne démarre PAS le renommage
        sidebar.handleDoubleClick(row: row, pointInCell: NSPoint(x: -5, y: 12), clickCount: 2, interval: 0.2)
        #expect(cell.textField?.currentEditor() == nil)

        // 4. Simple clic sur le texte (clickCount: 1) : ne démarre PAS le renommage
        sidebar.handleDoubleClick(row: row, pointInCell: NSPoint(x: textF.midX, y: 12), clickCount: 1, interval: 0.2)
        #expect(cell.textField?.currentEditor() == nil)

        // 5. Vrai double-clic sur le texte du nom (clickCount: 2, 0,15 s) : démarre le renommage
        sidebar.handleDoubleClick(row: row, pointInCell: NSPoint(x: textF.midX, y: 12), clickCount: 2, interval: 0.15)
        #expect(cell.textField?.currentEditor() != nil)
    }

    @Test func doubleClicLentOuSansMesureNeRenommePas() throws {
        let t = try SpaceTemp(["Dossier/SousPage.md": "x"])
        let sidebar = t.fenetre.sidebar
        let outline = sidebar.outline
        let row = outline.row(forItem: try #require(t.element("Dossier")))
        let cell = try #require(outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell)
        cell.layoutSubtreeIfNeeded()
        let sur = NSPoint(x: cell.nameFrame.midX, y: 12)

        // 0,35 s et 0,4 s entre les deux appuis : trop lent
        sidebar.handleDoubleClick(row: row, pointInCell: sur, clickCount: 2, interval: 0.35)
        #expect(cell.textField?.currentEditor() == nil)
        sidebar.handleDoubleClick(row: row, pointInCell: sur, clickCount: 2, interval: 0.4)
        #expect(cell.textField?.currentEditor() == nil)
        // Intervalle non mesuré : pas de renommage
        sidebar.handleDoubleClick(row: row, pointInCell: sur, clickCount: 2, interval: nil)
        #expect(cell.textField?.currentEditor() == nil)
        // 0,3 s pile : renomme
        sidebar.handleDoubleClick(row: row, pointInCell: sur, clickCount: 2, interval: 0.3)
        #expect(cell.textField?.currentEditor() != nil)
    }

    /// Un simple clic sur le nom d'une ligne déjà choisie ne renomme jamais (comportement « click to edit » de
    /// NSTableView) ; seuls le double-clic rapide et Entrée renomment.
    @Test func simpleClicSurLigneChoisieNeRenommePas() throws {
        let t = try SpaceTemp(["Dossier/SousPage.md": "x"])
        let sidebar = t.fenetre.sidebar
        let outline = sidebar.outline
        let row = outline.row(forItem: try #require(t.element("Dossier")))
        outline.selectRowIndexes([row], byExtendingSelection: false)
        let cell = try #require(outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell)
        cell.layoutSubtreeIfNeeded()
        let field = try #require(cell.textField)

        // Le clic sur le champ d'une ligne choisie ne lui donne pas le focus.
        let clic = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1))
        #expect(outline.validateProposedFirstResponder(field, for: clic) == false)
        #expect(field.currentEditor() == nil)

        // Le double-clic rapide renomme toujours.
        sidebar.handleDoubleClick(row: row, pointInCell: NSPoint(x: cell.nameFrame.midX, y: 12), clickCount: 2, interval: 0.1)
        #expect(field.currentEditor() != nil)
    }

    @Test func entreeRenommeLaLigneChoisie() throws {
        let t = try SpaceTemp(["Dossier/SousPage.md": "x"])
        let outline = t.fenetre.sidebar.outline
        let row = outline.row(forItem: try #require(t.element("Dossier")))
        outline.selectRowIndexes([row], byExtendingSelection: false)
        let cell = try #require(outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell)
        let entree = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        outline.keyDown(with: entree)
        #expect(cell.textField?.currentEditor() != nil)
    }
}
