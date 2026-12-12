import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

final class FakeDraggingInfo: NSObject, NSDraggingInfo {
    var draggingPasteboard: NSPasteboard
    var draggingSource: Any?
    var draggingDestinationWindow: NSWindow? = nil
    var draggingSourceOperationMask: NSDragOperation = .move
    var draggingLocation: NSPoint = .zero
    var draggedImageLocation: NSPoint = .zero
    var draggedImage: NSImage? = nil
    var draggingSequenceNumber: Int = 0
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination: Bool = false
    var numberOfValidItemsForDrop: Int = 1
    var springLoadingHighlight: NSSpringLoadingHighlight = .none

    init(source: Any?, pasteboard: NSPasteboard) {
        self.draggingSource = source
        self.draggingPasteboard = pasteboard
        super.init()
    }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey : Any] = [:], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}

@MainActor @Suite(.serialized) struct GlisserFichierSpaceTests {
    @Test func pressePapiersContientURLDuFichier() throws {
        let t = try SpaceTemp([
            "Accueil.md": "a",
            "Dossier/SousPage.md": "s",
            "photo.png": "x",
            "Favori.md": "f"
        ])
        t.fenetre.setShowOtherFiles(true)
        let favURL = t.url.appendingPathComponent("Favori.md")
        try t.space.setFavorite(favURL, true)
        t.fenetre.sidebar.reload()

        let o = t.fenetre.sidebar.outline
        let ds = try #require(o.dataSource as? SidebarController)

        // 1. Page .md
        let pageItem = try #require(t.element("Accueil"))
        let pageWriter = try #require(ds.outlineView(o, pasteboardWriterForItem: pageItem))
        let pageURL = try #require(pageWriter as? NSURL)
        #expect((pageURL as URL).standardizedFileURL.path == t.url.appendingPathComponent("Accueil.md").standardizedFileURL.path)
        let pb = NSPasteboard.withUniqueName()
        pb.writeObjects([pageWriter])
        #expect(pb.types?.contains(NSPasteboard.PasteboardType("public.file-url")) == true)
        let urls = pb.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        #expect(urls.map(\.standardizedFileURL.path) == [t.url.appendingPathComponent("Accueil.md").standardizedFileURL.path])

        // 2. Dossier / Groupe
        let dossierItem = try #require(t.element("Dossier"))
        let dossierWriter = try #require(ds.outlineView(o, pasteboardWriterForItem: dossierItem))
        let dossierURL = try #require(dossierWriter as? NSURL)
        #expect((dossierURL as URL).standardizedFileURL.path == t.url.appendingPathComponent("Dossier").standardizedFileURL.path)

        // 3. Autre fichier
        let photoItem = try #require(t.element("photo.png"))
        let photoWriter = try #require(ds.outlineView(o, pasteboardWriterForItem: photoItem))
        let photoURL = try #require(photoWriter as? NSURL)
        #expect((photoURL as URL).standardizedFileURL.path == t.url.appendingPathComponent("photo.png").standardizedFileURL.path)

        // 4. Favori
        let favItem = try #require((0..<o.numberOfRows).compactMap { o.item(atRow: $0) as? SidebarItem }.first {
            if case .favorite(let u) = $0.kind { return u.lastPathComponent == "Favori.md" }
            return false
        })
        let favWriter = try #require(ds.outlineView(o, pasteboardWriterForItem: favItem))
        let favPURL = try #require(favWriter as? NSURL)
        #expect((favPURL as URL).standardizedFileURL.path == favURL.standardizedFileURL.path)

        // 5. Section : son type propre, sans URL de fichier
        let secItem = try #require((0..<o.numberOfRows).compactMap { o.item(atRow: $0) as? SidebarItem }.first { $0.isSection })
        let sectionWriter = try #require(ds.outlineView(o, pasteboardWriterForItem: secItem))
        let sectionPB = NSPasteboard.withUniqueName()
        defer { sectionPB.releaseGlobally() }
        sectionPB.writeObjects([sectionWriter])
        #expect(sectionPB.availableType(from: [.fileURL]) == nil)
    }

    @Test func operationsPermisesHorsAppCopieSeulement() throws {
        let t = try SpaceTemp(["Accueil.md": "a"])
        let o = t.fenetre.sidebar.outline
        let session = NSDraggingSession.perform(NSSelectorFromString("alloc")).takeRetainedValue() as! NSDraggingSession
        let opOutside = (o as NSDraggingSource).draggingSession(session, sourceOperationMaskFor: .outsideApplication)
        #expect(opOutside == .copy)
    }

    @Test func glisserInterneDeplacementInchange() throws {
        let t = try SpaceTemp(["Accueil.md": "a", "Dossier/": ""])
        let o = t.fenetre.sidebar.outline
        let ds = try #require(o.dataSource as? SidebarController)

        // Opération interne : .move
        let session = NSDraggingSession.perform(NSSelectorFromString("alloc")).takeRetainedValue() as! NSDraggingSession
        let opWithin = (o as NSDraggingSource).draggingSession(session, sourceOperationMaskFor: .withinApplication)
        #expect(opWithin == .move)

        // validateDrop interne sur Dossier
        let accueilItem = try #require(t.element("Accueil"))
        let dossierItem = try #require(t.element("Dossier"))
        let writer = try #require(ds.outlineView(o, pasteboardWriterForItem: accueilItem))
        let pb = NSPasteboard.withUniqueName()
        pb.writeObjects([writer])

        let draggingInfo = FakeDraggingInfo(source: o, pasteboard: pb)
        let op = ds.outlineView(o, validateDrop: draggingInfo, proposedItem: dossierItem, proposedChildIndex: NSOutlineViewDropOnItemIndex)
        #expect(op == .move)

        // validateDrop externe refusé
        let fakeExternalInfo = FakeDraggingInfo(source: nil, pasteboard: pb)
        let opExt = ds.outlineView(o, validateDrop: fakeExternalInfo, proposedItem: dossierItem, proposedChildIndex: NSOutlineViewDropOnItemIndex)
        #expect(opExt == [])

        // acceptDrop déplace le fichier
        let ok = ds.outlineView(o, acceptDrop: draggingInfo, item: dossierItem, childIndex: NSOutlineViewDropOnItemIndex)
        #expect(ok)
        #expect(t.existe("Dossier/Accueil.md"))
        #expect(!t.existe("Accueil.md"))
    }
}
