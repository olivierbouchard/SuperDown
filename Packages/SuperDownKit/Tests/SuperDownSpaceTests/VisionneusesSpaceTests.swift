import AppKit
import QuickLookUI
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Les visionneuses dans la fenêtre d'un Space (jamais affichée) : un clic sur un autre fichier montre l'aperçu
/// Quick Look ou la page simple à la place de la page, et revenir à une page libère la vue d'aperçu.
@MainActor @Suite(.serialized) struct VisionneusesSpaceTests {
    static let fichiers = ["A.md": "Texte de A", "B.md": "Texte de B", "photo.png": "x", "doc.pdf": "p", "archive.zip": "zzzz"]

    /// Un Space avec ses autres fichiers visibles, toutes les visionneuses cochées.
    static func espace(enabled: Set<ViewerFamily> = Set(ViewerFamily.allCases)) throws -> SpaceTemp {
        SpaceWindows.shared.enabledViewers = enabled
        let t = try SpaceTemp(fichiers)
        t.fenetre.setShowOtherFiles(true)
        return t
    }

    func clic(_ t: SpaceTemp, _ titre: String) throws {
        t.fenetre.sidebar.activate(try #require(t.element(titre)), newTab: false)
    }

    @Test func rienDeChargeTantQuAucunFichierNEstOuvert() throws {
        let t = try Self.espace()
        #expect(t.fenetre.page.fileViewer == nil)
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        #expect(t.fenetre.page.fileViewer == nil)
    }

    @Test func clicSurUneImageMontreQuickLookALaPlaceDeLaPage() throws {
        let t = try Self.espace()
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        #expect(!t.fenetre.editor.scrollView.isHidden)
        try clic(t, "photo.png")
        let v = try #require(t.fenetre.page.fileViewer)
        #expect(v.previewView != nil && v.infoView == nil)
        #expect(v.shownURL?.lastPathComponent == "photo.png")
        #expect(t.fenetre.editor.scrollView.isHidden)
        #expect(t.fenetre.window?.title == "photo.png")
        #expect(t.fenetre.session == nil)
        #expect(t.fenetre.shownFile?.lastPathComponent == "photo.png")
        #expect(t.fenetre.sidebar.outline.selectedRow == t.fenetre.sidebar.outline.row(forItem: t.element("photo.png")))
    }

    @Test func lApercuResteDansSaZone() throws {
        let t = try Self.espace()
        let fenetre = try #require(t.fenetre.window)
        fenetre.setContentSize(NSSize(width: 900, height: 600))
        try clic(t, "photo.png")
        fenetre.contentView?.layoutSubtreeIfNeeded()
        let v = try #require(t.fenetre.page.fileViewer)
        let p = try #require(v.previewView)
        let zone = v.bounds
        #expect(zone.width > 100 && zone.height > 100)
        #expect(zone.contains(p.frame), "aperçu \(p.frame) hors de sa zone \(zone)")
        #expect(v.convert(p.frame, to: nil).maxX <= fenetre.contentLayoutRect.maxX + 0.5)
        #expect(p.frame.height <= zone.height - 34 + 0.5)
    }

    @Test func fichierSansFamilleMontreLaPageSimple() throws {
        let t = try Self.espace()
        try clic(t, "archive.zip")
        let v = try #require(t.fenetre.page.fileViewer)
        #expect(v.previewView == nil)
        let info = try #require(v.infoView)
        #expect(info.nameLabel.stringValue == "archive.zip")
        #expect(info.sizeLabel.stringValue == ByteCountFormatter.string(fromByteCount: 4, countStyle: .file))
        #expect(info.iconView.image != nil)
        #expect(info.openWithButton.title == L("Open With…"))
        #expect(info.showInFinderButton.title == L("Show in Finder"))
        #expect(t.fenetre.window?.title == "archive.zip")
    }

    @Test func familleDecocheeMontreLaPageSimple() throws {
        let t = try Self.espace(enabled: Set(ViewerFamily.allCases).subtracting([.images]))
        try clic(t, "photo.png")
        let v = try #require(t.fenetre.page.fileViewer)
        #expect(v.previewView == nil && v.infoView != nil)
        try clic(t, "doc.pdf")
        #expect(t.fenetre.page.fileViewer?.previewView != nil && t.fenetre.page.fileViewer?.infoView == nil)
    }

    @Test func retourAUnePageRendLEditeurEtLibereLApercu() throws {
        let t = try Self.espace()
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        // Les objets que la fenêtre rend restent tenus jusqu'à la fin de la fonction par sa réserve : on observe dans
        // des réserves à part pour voir si la fenêtre elle-même garde l'aperçu.
        weak var apercu: QLPreviewView?
        weak var visionneuse: FileViewerView?
        try autoreleasepool { try clic(t, "photo.png") }
        autoreleasepool {
            apercu = t.fenetre.page.fileViewer?.previewView
            visionneuse = t.fenetre.page.fileViewer
        }
        #expect(apercu != nil && visionneuse != nil)
        try autoreleasepool { try clic(t, "B") }
        #expect(t.fenetre.page.fileViewer == nil)
        t.attendre(0.5)
        #expect(visionneuse == nil)
        #expect(apercu == nil)
        #expect(!t.fenetre.editor.scrollView.isHidden)
        #expect(t.fenetre.editor.text == "Texte de B")
        #expect(t.fenetre.window?.title == "B.md")
    }

    @Test func uneSeuleVueDApercuReutilisee() throws {
        let t = try Self.espace()
        try clic(t, "photo.png")
        let premiere = try #require(t.fenetre.page.fileViewer?.previewView)
        try clic(t, "doc.pdf")
        #expect(t.fenetre.page.fileViewer?.previewView === premiere)
        #expect(t.fenetre.page.fileViewer?.shownURL?.lastPathComponent == "doc.pdf")
        // Page simple puis aperçu : la vue d'aperçu est rendue au retour de l'aperçu, pas gardée pour rien.
        try clic(t, "archive.zip")
        #expect(t.fenetre.page.fileViewer?.previewView == nil)
    }

    @Test func fichierVuDansLHistorique() throws {
        let t = try Self.espace()
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        try clic(t, "photo.png")
        t.fenetre.open(t.url.appendingPathComponent("B.md"))
        t.fenetre.goBack(nil)
        #expect(t.fenetre.shownFile?.lastPathComponent == "photo.png")
        #expect(t.fenetre.page.fileViewer?.previewView != nil)
        t.fenetre.goBack(nil)
        #expect(t.fenetre.shownFile == nil && t.fenetre.page.fileViewer == nil)
        #expect(t.fenetre.editor.text == "Texte de A")
        t.fenetre.goForward(nil)
        t.fenetre.goForward(nil)
        #expect(t.fenetre.editor.text == "Texte de B")
        #expect(t.fenetre.shownFile == nil)
    }

    @Test func decocherUneCaseChangeLeFichierOuvert() throws {
        let t = try Self.espace()
        try clic(t, "photo.png")
        #expect(t.fenetre.page.fileViewer?.previewView != nil)
        SpaceWindows.shared.enabledViewers = Set(ViewerFamily.allCases).subtracting([.images])
        // La fenêtre du test n'est pas dans la liste des fenêtres du Space : on lui passe le message à la main.
        t.fenetre.viewersChanged()
        #expect(t.fenetre.page.fileViewer?.previewView == nil && t.fenetre.page.fileViewer?.infoView != nil)
    }

    @Test func fichierRenommeOuMisALaCorbeille() throws {
        let t = try Self.espace()
        try clic(t, "photo.png")
        let neuf = t.url.appendingPathComponent("image.png")
        try FileManager.default.moveItem(at: t.url.appendingPathComponent("photo.png"), to: neuf)
        t.fenetre.pageMoved(from: t.url.appendingPathComponent("photo.png"), to: neuf)
        #expect(t.fenetre.shownFile?.lastPathComponent == "image.png")
        #expect(t.fenetre.window?.title == "image.png")
        t.fenetre.pageMoved(from: neuf, to: URL(fileURLWithPath: "/Users/x/.Trash/image.png"))
        #expect(t.fenetre.shownFile == nil && t.fenetre.page.fileViewer == nil)
    }

    @Test func couleurFichiersSelonVisionneusesEtMiseAJourEnDirect() throws {
        let t = try Self.espace()
        let outline = t.fenetre.sidebar.outline
        let rowPhoto = outline.row(forItem: try #require(t.element("photo.png")))
        let rowPdf = outline.row(forItem: try #require(t.element("doc.pdf")))
        let rowZip = outline.row(forItem: try #require(t.element("archive.zip")))
        let rowA = outline.row(forItem: try #require(t.element("A")))

        let cellPhoto = try #require(outline.view(atColumn: 0, row: rowPhoto, makeIfNecessary: true) as? SidebarCell)
        let cellPdf = try #require(outline.view(atColumn: 0, row: rowPdf, makeIfNecessary: true) as? SidebarCell)
        let cellZip = try #require(outline.view(atColumn: 0, row: rowZip, makeIfNecessary: true) as? SidebarCell)
        let cellA = try #require(outline.view(atColumn: 0, row: rowA, makeIfNecessary: true) as? SidebarCell)

        #expect(cellA.textField?.textColor == .labelColor)
        #expect(cellPhoto.textField?.textColor == .labelColor)
        #expect(cellPdf.textField?.textColor == .labelColor)
        #expect(cellZip.textField?.textColor == .secondaryLabelColor)

        // Décocher Images dans Settings met la barre à jour tout de suite
        SpaceWindows.shared.enabledViewers = Set(ViewerFamily.allCases).subtracting([.images])
        t.fenetre.viewersChanged()

        let cellPhotoApres = try #require(outline.view(atColumn: 0, row: rowPhoto, makeIfNecessary: true) as? SidebarCell)
        let cellPdfApres = try #require(outline.view(atColumn: 0, row: rowPdf, makeIfNecessary: true) as? SidebarCell)
        #expect(cellPhotoApres.textField?.textColor == .secondaryLabelColor)
        #expect(cellPdfApres.textField?.textColor == .labelColor)

        // Recocher Images remet la couleur normale tout de suite
        SpaceWindows.shared.enabledViewers = Set(ViewerFamily.allCases)
        t.fenetre.viewersChanged()
        let cellPhotoRemis = try #require(outline.view(atColumn: 0, row: rowPhoto, makeIfNecessary: true) as? SidebarCell)
        #expect(cellPhotoRemis.textField?.textColor == .labelColor)
    }
}
