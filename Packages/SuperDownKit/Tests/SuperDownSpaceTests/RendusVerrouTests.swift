import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

@MainActor @Suite(.serialized) struct RendusVerrouTests {
    @Test func bandeauEtroitGardeTexteEtBoutonVisibles() throws {
        let page = PageViewController(editor: EditorController(text: ""))
        page.view.frame = NSRect(x: 0, y: 0, width: 300, height: 400)
        for raison: PageSession.ProtectionReason in [.finderLocked, .other] {
            page.showProtection(raison)
            page.lockLabel.stringValue = raison == .finderLocked
                ? "Cette page est verrouillée dans le Finder."
                : "Cette page est en lecture seule à cause de ses droits ou d’un volume en lecture seule."
            page.view.layoutSubtreeIfNeeded()
            let texte = page.lockLabel.frame
            let taille = try #require(page.lockLabel.cell).cellSize(forBounds: NSRect(x: 0, y: 0, width: texte.width, height: 1000))
            #expect(taille.height <= texte.height + 1)
            #expect(texte.minY >= 0 && texte.maxY <= page.lockBanner.bounds.height)
            if raison == .finderLocked { #expect(texte.maxX < page.unlockButton.frame.minX) }
        }
    }

    @Test func fondDuBandeauAdapteALApparence() throws {
        let t = try SpaceTemp(["A.md": "texte"])
        let f = t.url.appendingPathComponent("A.md")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: f.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: f.path) }
        for sombre in [false, true] {
            let c = SpaceWindowController(space: t.space, theme: EditorTheme(), preferences: AppDefaults.temporary())
            c.window?.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
            c.open(f)
            c.window?.layoutIfNeeded()
            let banner = c.page.lockBanner
            banner.layoutSubtreeIfNeeded()
            let bitmap = try #require(banner.bitmapImageRepForCachingDisplay(in: banner.bounds))
            banner.cacheDisplay(in: banner.bounds, to: bitmap)
            let couleur = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
            #expect(couleur.alphaComponent > 0.99)
            #expect(sombre ? couleur.redComponent < 0.5 : couleur.redComponent > 0.8)
            c.session?.close()
        }
    }

    @Test func rendusHorsEcran() throws {
        guard let dossier = ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS_VERROU"] else { return }
        let root = URL(fileURLWithPath: dossier, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let t = try SpaceTemp(["A.md": "# Une page\n\nTexte de la page."])
        let f = t.url.appendingPathComponent("A.md")
        for sombre in [false, true] {
            for locked in [true, false] {
                try FileManager.default.setAttributes([.immutable: false, .posixPermissions: 0o644], ofItemAtPath: f.path)
                if locked { try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: f.path) }
                else { try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: f.path) }
                let c = SpaceWindowController(space: t.space, theme: EditorTheme(), preferences: AppDefaults.temporary())
                c.window?.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
                c.open(f)
                c.window?.setContentSize(NSSize(width: 1000, height: 650))
                c.window?.layoutIfNeeded()
                let page = c.page.view
                page.layoutSubtreeIfNeeded()
                let bitmap = try #require(page.bitmapImageRepForCachingDisplay(in: page.bounds))
                page.cacheDisplay(in: page.bounds, to: bitmap)
                let data = try #require(bitmap.representation(using: .png, properties: [:]))
                let nom = "\(locked ? "finder" : "droits")-\(sombre ? "sombre" : "clair").png"
                try data.write(to: root.appendingPathComponent(nom))
                c.session?.close()
            }
        }
        try FileManager.default.setAttributes([.immutable: false, .posixPermissions: 0o644], ofItemAtPath: f.path)
    }
}
