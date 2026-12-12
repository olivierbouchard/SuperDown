import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Versions des pages d'un Space (Q152 10/11, audit ENR-7) : le vrai magasin de versions de macOS (`NSFileVersion`),
/// dans un dossier temporaire réel. Chaque test efface les versions qu'il a ajoutées.
/// Les rendus de la feuille vont dans `build.noindex/banc/versions-des-pages/`.
@MainActor @Suite(.serialized) struct VersionsDesPagesTests {
    // MARK: Aides

    func dossierTemp() throws -> URL {
        _ = NSApplication.shared
        let d = FileManager.default.temporaryDirectory
            .appendingPathComponent("superdown-versions-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Efface les versions de `f` puis le dossier.
    func nettoyer(_ d: URL, _ fichiers: [URL]) {
        for f in fichiers { try? NSFileVersion.removeOtherVersionsOfItem(at: f) }
        try? FileManager.default.removeItem(at: d)
    }

    /// Tape `s` en `p`, ou à la fin du texte.
    func taper(_ e: EditorController, _ s: String, at p: Int? = nil) {
        e.textView.setSelectedRange(NSRange(location: p ?? (e.textView.string as NSString).length, length: 0))
        for ch in s { e.textView.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }

    /// Le texte des versions gardées, la plus récente d'abord.
    func versions(_ f: URL) -> [String] {
        PageVersions.list(f).map { String(decoding: (try? Data(contentsOf: $0.url)) ?? Data(), as: UTF8.self) }
    }

    func contenu(_ d: URL) -> [String] { ((try? FileManager.default.subpathsOfDirectory(atPath: d.path)) ?? []).sorted() }

    /// Une horloge que le test avance.
    final class Horloge {
        var t = Date(timeIntervalSince1970: 2_000_000_000)
        func avancer(_ s: TimeInterval) { t = t.addingTimeInterval(s) }
    }

    func session(_ f: URL, _ h: Horloge, undo: UndoManager? = nil) throws -> (PageSession, EditorController) {
        let e = EditorController(text: "")
        if let undo { e.undoManagerProvider = { undo } }
        let s = try PageSession(url: f, editor: e)
        s.now = { h.t }
        return (s, e)
    }

    // MARK: Garder des versions

    /// La première écriture garde d'abord le texte d'avant, avec sa date ; rien n'est écrit dans le dossier.
    @Test func versionDAvantLaPremiereEcriture() throws {
        let d = try dossierTemp()
        let f = d.appendingPathComponent("a.md")
        defer { nettoyer(d, [f]) }
        try Data("original\n".utf8).write(to: f)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: f.path)
        let h = Horloge()
        let (s, e) = try session(f, h)
        #expect(s.keepsVersions)
        #expect(versions(f).isEmpty)
        taper(e, "X", at: 0)
        #expect(s.save() == .saved)
        #expect(versions(f) == ["original\n"])
        #expect(PageVersions.list(f).first?.modificationDate == date)
        #expect(try String(contentsOf: f, encoding: .utf8) == "Xoriginal\n")
        // Ni fichier caché ni dossier à côté de la page.
        #expect(contenu(d) == ["a.md"])
        s.abandon()
    }

    /// Pas plus d'une version toutes les 10 minutes pendant qu'on écrit.
    @Test func versionsEspaceesDeDixMinutes() throws {
        let d = try dossierTemp()
        let f = d.appendingPathComponent("a.md")
        defer { nettoyer(d, [f]) }
        try Data("v0".utf8).write(to: f)
        let h = Horloge()
        let (s, e) = try session(f, h)
        taper(e, "1")
        s.save()
        h.avancer(60)
        taper(e, "2")
        s.save()
        h.avancer(8 * 60)
        taper(e, "3")
        s.save()
        #expect(versions(f) == ["v0"])
        h.avancer(60)
        taper(e, "4")
        s.save()
        // Dix minutes après la première : le texte d'avant cette écriture.
        #expect(versions(f) == ["v0123", "v0"])
        #expect(try String(contentsOf: f, encoding: .utf8) == "v01234")
        s.abandon()
    }

    /// En quittant une page écrite, son texte final est gardé ; une page seulement lue n'en ajoute aucune, et le
    /// fichier reste identique (octets et date).
    @Test func versionEnQuittantLaPage() throws {
        let d = try dossierTemp()
        let f = d.appendingPathComponent("a.md")
        defer { nettoyer(d, [f]) }
        try Data("v0".utf8).write(to: f)
        let h = Horloge()
        let date = try FileManager.default.attributesOfItem(atPath: f.path)[.modificationDate] as? Date
        do {
            let (s, _) = try session(f, h)
            s.close()
        }
        #expect(versions(f).isEmpty)
        #expect(try Data(contentsOf: f) == Data("v0".utf8))
        #expect(try FileManager.default.attributesOfItem(atPath: f.path)[.modificationDate] as? Date == date)
        do {
            let (s, e) = try session(f, h)
            taper(e, "!")
            s.close()
        }
        #expect(versions(f) == ["v0!", "v0"])
        // Rouverte et écrite tout de suite : le texte du disque est déjà la dernière version, pas de doublon.
        do {
            let (s, e) = try session(f, h)
            taper(e, "?")
            s.save()
            #expect(versions(f) == ["v0!", "v0"])
            s.close()
        }
        #expect(versions(f) == ["v0!?", "v0!", "v0"])
        #expect(contenu(d) == ["a.md"])
    }

    /// Restore : le texte de la version arrive par l'éditeur (⌘Z le défait), le texte d'avant est gardé, et le
    /// fichier reçoit exactement les octets de la version (BOM de la page gardée).
    @Test func restaurationParLEditeur() throws {
        let d = try dossierTemp()
        let f = d.appendingPathComponent("a.md")
        defer { nettoyer(d, [f]) }
        let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
        try Data(bom + Array("# Titre\n\nPremier jet.\n".utf8)).write(to: f)
        let h = Horloge()
        let undo = UndoManager()
        let (s, e) = try session(f, h, undo: undo)
        e.textView.setSelectedRange(NSRange(location: 9, length: 12))
        e.textView.insertText("Tout effacé.", replacementRange: e.textView.selectedRange())
        s.save()
        #expect(try Data(contentsOf: f) == Data(bom + Array("# Titre\n\nTout effacé.\n".utf8)))
        let ancienne = try #require(PageVersions.list(f).first)
        let texte = try #require(PageSession.text(ofVersion: try Data(contentsOf: ancienne.url)))
        #expect(texte == "# Titre\n\nPremier jet.\n")
        // La dernière version a moins de 10 minutes : la restauration garde quand même le texte d'avant.
        h.avancer(30)
        undo.removeAllActions()
        #expect(s.restore(texte, actionName: "Restore Version"))
        #expect(e.text == "# Titre\n\nPremier jet.\n")
        #expect(try Data(contentsOf: f) == Data(bom + Array("# Titre\n\nPremier jet.\n".utf8)))
        #expect(versions(f).first == "\u{FEFF}# Titre\n\nTout effacé.\n" || versions(f).first == "# Titre\n\nTout effacé.\n")
        #expect(versions(f).count == 2)
        // Une modification ordinaire : ⌘Z la défait, sans feuille de conflit.
        #expect(undo.canUndo)
        #expect(undo.undoActionName == "Restore Version")
        undo.undo()
        #expect(e.text == "# Titre\n\nTout effacé.\n")
        #expect(!s.hasConflict)
        #expect(s.save() == .saved)
        #expect(try Data(contentsOf: f) == Data(bom + Array("# Titre\n\nTout effacé.\n".utf8)))
        s.abandon()
    }

    /// Une page en lecture seule ne se restaure pas.
    @Test func pasDeRestaurationEnLectureSeule() throws {
        let d = try dossierTemp()
        let f = d.appendingPathComponent("a.md")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: f.path)
            nettoyer(d, [f])
        }
        try Data("lu".utf8).write(to: f)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: f.path)
        let (s, e) = try session(f, Horloge())
        #expect(s.isReadOnly)
        #expect(!s.restore("autre", actionName: "Restore Version"))
        #expect(e.text == "lu")
        s.abandon()
    }

    /// Renommée puis déplacée dans un sous-dossier : la page garde ses versions (même volume).
    @Test func pageRenommeeGardeSesVersions() throws {
        let d = try dossierTemp()
        let f = d.appendingPathComponent("a.md")
        let g = d.appendingPathComponent("Dossier/b.md")
        defer { nettoyer(d, [f, g]) }
        try Data("v0".utf8).write(to: f)
        let (s, e) = try session(f, Horloge())
        taper(e, "1")
        s.save()
        s.abandon()
        #expect(versions(f) == ["v0"])
        try FileManager.default.createDirectory(at: g.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: f, to: g)
        #expect(versions(g) == ["v0"])
    }

    // MARK: Volumes non pris en charge

    /// Un volume sans versions (réseau, lecture seule) : rien n'est gardé, l'entrée du menu est grisée et dit pourquoi.
    @Test func volumeSansVersions() throws {
        let t = try SpaceTemp(["a.md": "v0"])
        let f = t.url.appendingPathComponent("a.md")
        PageVersions.volumeCheck = { _ in false }
        defer {
            PageVersions.volumeCheck = nil
            try? NSFileVersion.removeOtherVersionsOfItem(at: f)
        }
        t.fenetre.open(f)
        let s = try #require(t.fenetre.session)
        #expect(!s.keepsVersions)
        let item = NSMenuItem(title: "Page History…", action: #selector(SpaceWindowController.showPageHistory(_:)), keyEquivalent: "")
        #expect(!t.fenetre.validateMenuItem(item))
        #expect(item.toolTip?.isEmpty == false)
        taper(t.fenetre.editor, "1")
        s.save()
        s.close()
        #expect(versions(f).isEmpty)
        #expect(t.lire("a.md") == "v01")
    }

    /// Sur un vrai volume exFAT (image disque montée sans s'afficher dans le Finder) : macOS refuse les versions, la
    /// page le sait, l'enregistrement marche et rien d'autre n'est écrit à côté de la page.
    @Test func volumeExFATReel() throws {
        let d = try dossierTemp()
        defer { try? FileManager.default.removeItem(at: d) }
        let image = d.appendingPathComponent("exfat.dmg")
        let point = d.appendingPathComponent("vol", isDirectory: true)
        func hdiutil(_ args: [String]) -> Bool {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return false }
            p.waitUntilExit()
            return p.terminationStatus == 0
        }
        guard hdiutil(["create", "-size", "8m", "-fs", "ExFAT", "-volname", "SDTest", "-o", image.path]),
              hdiutil(["attach", "-nobrowse", "-mountpoint", point.path, image.path]) else {
            Issue.record("hdiutil indisponible")
            return
        }
        defer { _ = hdiutil(["detach", "-force", point.path]) }
        let f = point.appendingPathComponent("a.md")
        try Data("v0".utf8).write(to: f)
        #expect(!PageVersions.isSupported(f))
        let (s, e) = try session(f, Horloge())
        #expect(!s.keepsVersions)
        taper(e, "1")
        #expect(s.save() == .saved)
        s.close()
        #expect(try String(contentsOf: f, encoding: .utf8) == "v01")
        #expect(NSFileVersion.otherVersionsOfItem(at: f)?.isEmpty ?? true)
        // Aucun fichier visible ajouté à côté de la page.
        let noms = try FileManager.default.contentsOfDirectory(atPath: point.path).filter { !$0.hasPrefix(".") }
        #expect(noms == ["a.md"])
    }

    // MARK: La feuille

    func pageAvecVersions() throws -> (SpaceTemp, URL) {
        let t = try SpaceTemp(["Recette.md": "# Crêpes\n\n- 250 g de farine\n- 4 œufs\n- 50 cl de lait\n\n**Repos** : une heure.\n"])
        let f = t.url.appendingPathComponent("Recette.md")
        t.fenetre.open(f)
        let s = try #require(t.fenetre.session)
        let h = Horloge()
        s.now = { h.t }
        let e = t.fenetre.editor
        taper(e, "\n> [!TIP]\n> Ajouter une pincée de sel.", at: (e.text as NSString).length - 1)
        s.save()
        h.avancer(11 * 60)
        e.textView.setSelectedRange(NSRange(location: 0, length: (e.text as NSString).length))
        e.textView.insertText("# Crêpes\n\nTout effacé.\n", replacementRange: e.textView.selectedRange())
        s.save()
        return (t, f)
    }

    @Test func feuilleListeApercuCopierRestaurer() throws {
        let (t, f) = try pageAvecVersions()
        defer { try? NSFileVersion.removeOtherVersionsOfItem(at: f) }
        let w = t.fenetre
        let s = try #require(w.session)
        let item = NSMenuItem(title: "Page History…", action: #selector(SpaceWindowController.showPageHistory(_:)), keyEquivalent: "")
        #expect(w.validateMenuItem(item))
        #expect(item.toolTip == nil)
        let c = w.makePageHistory(for: s)
        _ = c.view
        #expect(c.entries.count == 2)
        #expect(c.table.numberOfRows == 2)
        #expect(c.entries[0].date >= c.entries[1].date)
        #expect(c.entries[1].size == Data("# Crêpes\n\n- 250 g de farine\n- 4 œufs\n- 50 cl de lait\n\n**Repos** : une heure.\n".utf8).count)
        // La plus récente d'abord : le texte juste avant « Tout effacé ».
        #expect(c.selectedText?.contains("pincée de sel") == true)
        #expect(c.preview.text == c.selectedText)
        #expect(!c.preview.textView.isEditable)
        #expect(c.restoreButton.isEnabled)
        // Copy : le passage choisi, sinon toute la version.
        let pb = NSPasteboard(name: NSPasteboard.Name("superdown-versions-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        c.pasteboard = pb
        c.copyVersion(nil)
        #expect(pb.string(forType: .string) == c.selectedText)
        let r = (c.preview.text as NSString).range(of: "4 œufs")
        c.preview.textView.setSelectedRange(r)
        c.copyVersion(nil)
        #expect(pb.string(forType: .string) == "4 œufs")
        // Restore : la page reprend la version par l'éditeur, et le fichier aussi.
        let attendu = try #require(c.selectedText)
        c.restoreVersion(nil)
        #expect(w.editor.text == attendu)
        #expect(t.lire("Recette.md") == attendu)
        #expect(w.editor.textView.undoManager?.canUndo == true)
    }

    @Test func feuilleSansVersion() throws {
        let t = try SpaceTemp(["Neuve.md": "rien"])
        let f = t.url.appendingPathComponent("Neuve.md")
        defer { try? NSFileVersion.removeOtherVersionsOfItem(at: f) }
        t.fenetre.open(f)
        let c = t.fenetre.makePageHistory(for: try #require(t.fenetre.session))
        _ = c.view
        #expect(c.entries.isEmpty)
        #expect(!c.copyButton.isEnabled)
        #expect(!c.restoreButton.isEnabled)
    }

    // MARK: Retouches Q161

    /// Secondes affichées seulement lorsque deux versions ou plus tombent dans la même minute.
    @Test func secondesSeulementQuandDeuxVersionsDansLaMemeMinute() throws {
        let t = try SpaceTemp(["Recette.md": "# Version 0\n"])
        let f = t.url.appendingPathComponent("Recette.md")
        defer { try? NSFileVersion.removeOtherVersionsOfItem(at: f) }

        let cal = Calendar.current
        let t0 = cal.dateInterval(of: .minute, for: Date(timeIntervalSince1970: 1_800_000_000))!.start
        let date1 = t0.addingTimeInterval(10) // 14:00:10 (minute A)
        let date2 = t0.addingTimeInterval(45) // 14:00:45 (minute A, même minute que date1)
        let date3 = t0.addingTimeInterval(12 * 60) // 14:12:00 (minute B, seule)

        try Data("# Version 1\n".utf8).write(to: f)
        try FileManager.default.setAttributes([.modificationDate: date1], ofItemAtPath: f.path)
        guard let c1 = PageVersions.stash(f) else { Issue.record(); return }
        PageVersions.add(c1, for: f)

        try Data("# Version 2\n".utf8).write(to: f)
        try FileManager.default.setAttributes([.modificationDate: date2], ofItemAtPath: f.path)
        guard let c2 = PageVersions.stash(f) else { Issue.record(); return }
        PageVersions.add(c2, for: f)

        try Data("# Version 3\n".utf8).write(to: f)
        try FileManager.default.setAttributes([.modificationDate: date3], ofItemAtPath: f.path)
        guard let c3 = PageVersions.stash(f) else { Issue.record(); return }
        PageVersions.add(c3, for: f)

        t.fenetre.open(f)
        let s = try #require(t.fenetre.session)
        let c = t.fenetre.makePageHistory(for: s)
        _ = c.view

        #expect(c.entries.count == 3)
        // Les versions sont triées de la plus récente à la plus ancienne : date3, date2, date1
        #expect(c.entries[0].date == date3)
        #expect(c.entries[1].date == date2)
        #expect(c.entries[2].date == date1)

        #expect(c.entries[0].showsSeconds == false)
        #expect(c.entries[1].showsSeconds == true)
        #expect(c.entries[2].showsSeconds == true)

        let cell0 = try #require(c.tableView(c.table, viewFor: nil, row: 0) as? NSTableCellView)
        let cell1 = try #require(c.tableView(c.table, viewFor: nil, row: 1) as? NSTableCellView)
        let cell2 = try #require(c.tableView(c.table, viewFor: nil, row: 2) as? NSTableCellView)

        let str0 = try #require(cell0.textField?.stringValue)
        let str1 = try #require(cell1.textField?.stringValue)
        let str2 = try #require(cell2.textField?.stringValue)

        #expect(str0 == PageHistoryController.dateFormatterWithoutSeconds.string(from: date3))
        #expect(str1 == PageHistoryController.dateFormatterWithSeconds.string(from: date2))
        #expect(str2 == PageHistoryController.dateFormatterWithSeconds.string(from: date1))
    }

    /// File › Page History… visible dans un Space (même sur disque non supporté) et caché dans un document seul.
    @Test func pageHistoryVisibleDansSpaceEtCacheHorsSpace() throws {
        let t = try SpaceTemp(["A.md": "texte", "SansVersions.md": "texte"])
        let f = t.url.appendingPathComponent("A.md")
        defer { try? NSFileVersion.removeOtherVersionsOfItem(at: f) }
        t.fenetre.open(f)
        let w = t.fenetre
        let item = NSMenuItem(title: "Page History…", action: #selector(SpaceWindowController.showPageHistory(_:)), keyEquivalent: "")

        // 1. Visible dans une fenêtre de Space avec une page
        #expect(w.validateMenuItem(item))
        #expect(!item.isHidden)

        // 2. Visible même sur un disque sans versions (grisé avec bulle, pas caché)
        PageVersions.volumeCheck = { _ in false }
        defer { PageVersions.volumeCheck = nil }
        let f2 = t.url.appendingPathComponent("SansVersions.md")
        defer { try? NSFileVersion.removeOtherVersionsOfItem(at: f2) }
        t.fenetre.open(f2)
        #expect(!w.validateMenuItem(item))
        #expect(!item.isHidden)
        #expect(item.toolTip != nil)

        // 3. Règle de visibilité : cachée pour un document seul
        let docWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                                 styleMask: [.titled], backing: .buffered, defer: false)
        let docController = NSWindowController(window: docWindow)
        #expect(!PageHistoryVisibility.isVisible(for: docController))
        #expect(!PageHistoryVisibility.isVisible(for: docWindow))
        #expect(!PageHistoryVisibility.isVisible(for: nil))
        #expect(!PageHistoryVisibility.isVisible(isSpace: false))
        #expect(PageHistoryVisibility.isVisible(isSpace: true))
        #expect(PageHistoryVisibility.isVisible(for: w))

        PageHistoryVisibility.updateVisibility(of: item, for: docController)
        #expect(item.isHidden == true)

        PageHistoryVisibility.updateVisibility(of: item, for: w)
        #expect(item.isHidden == false)
    }

    /// Rendus clair et sombre de la feuille avec deux versions dans la même minute dans build.noindex/banc/q161/.
    @Test func rendusQ161() throws {
        let t = try SpaceTemp(["Recette.md": "# Crêpes\n\n- 250 g de farine\n- 4 œufs\n- 50 cl de lait\n\n**Repos** : une heure.\n"])
        let f = t.url.appendingPathComponent("Recette.md")
        defer { try? NSFileVersion.removeOtherVersionsOfItem(at: f) }

        let cal = Calendar.current
        let t0 = cal.dateInterval(of: .minute, for: Date())!.start
        let date1 = t0.addingTimeInterval(12) // même minute
        let date2 = t0.addingTimeInterval(48) // même minute
        let date3 = t0.addingTimeInterval(-15 * 60) // 15 min avant

        try Data("# Crêpes v1\n".utf8).write(to: f)
        try FileManager.default.setAttributes([.modificationDate: date1], ofItemAtPath: f.path)
        guard let c1 = PageVersions.stash(f) else { Issue.record(); return }
        PageVersions.add(c1, for: f)

        try Data("# Crêpes v2\n".utf8).write(to: f)
        try FileManager.default.setAttributes([.modificationDate: date2], ofItemAtPath: f.path)
        guard let c2 = PageVersions.stash(f) else { Issue.record(); return }
        PageVersions.add(c2, for: f)

        try Data("# Crêpes v3\n".utf8).write(to: f)
        try FileManager.default.setAttributes([.modificationDate: date3], ofItemAtPath: f.path)
        guard let c3 = PageVersions.stash(f) else { Issue.record(); return }
        PageVersions.add(c3, for: f)

        t.fenetre.open(f)
        let s = try #require(t.fenetre.session)

        let dossier = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../build.noindex/banc/q161").standardizedFileURL
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        for (nom, apparence) in [("clair", NSAppearance.Name.aqua), ("sombre", .darkAqua)] {
            let c = t.fenetre.makePageHistory(for: s)
            let fenetre = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
            fenetre.appearance = NSAppearance(named: apparence)
            fenetre.contentViewController = c
            fenetre.setContentSize(NSSize(width: 860, height: 560))
            c.table.selectRowIndexes([0], byExtendingSelection: false)
            for _ in 0..<3 {
                fenetre.layoutIfNeeded()
                c.preview.finishStyling()
                fenetre.displayIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            let v = try #require(fenetre.contentView?.superview)
            let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
            v.effectiveAppearance.performAsCurrentDrawingAppearance { v.cacheDisplay(in: v.bounds, to: rep) }
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: dossier.appendingPathComponent("historique-\(nom).png"))
            let fond = try #require(rep.colorAt(x: 4, y: 4)?.usingColorSpace(.sRGB))
            #expect(nom == "clair" ? fond.brightnessComponent > 0.7 : fond.brightnessComponent < 0.35)
            fenetre.contentViewController = nil
        }
    }

    /// Rendus clair et sombre de la feuille, hors écran (fenêtre jamais affichée).
    @Test func rendusClairEtSombre() throws {
        let (t, f) = try pageAvecVersions()
        defer { try? NSFileVersion.removeOtherVersionsOfItem(at: f) }
        let dossier = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../build.noindex/banc/versions-des-pages").standardizedFileURL
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        for (nom, apparence) in [("clair", NSAppearance.Name.aqua), ("sombre", .darkAqua)] {
            let c = t.fenetre.makePageHistory(for: try #require(t.fenetre.session))
            let fenetre = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
            fenetre.appearance = NSAppearance(named: apparence)
            fenetre.contentViewController = c
            fenetre.setContentSize(NSSize(width: 860, height: 560))
            c.table.selectRowIndexes([1], byExtendingSelection: false)
            for _ in 0..<3 {
                fenetre.layoutIfNeeded()
                c.preview.finishStyling()
                fenetre.displayIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            // Le cadre de la fenêtre (son fond compris), pas seulement la vue du contenu.
            let v = try #require(fenetre.contentView?.superview)
            let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
            v.effectiveAppearance.performAsCurrentDrawingAppearance { v.cacheDisplay(in: v.bounds, to: rep) }
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: dossier.appendingPathComponent("historique-\(nom).png"))
            // Le fond suit l'apparence.
            let fond = try #require(rep.colorAt(x: 4, y: 4)?.usingColorSpace(.sRGB))
            #expect(nom == "clair" ? fond.brightnessComponent > 0.7 : fond.brightnessComponent < 0.35)
            fenetre.contentViewController = nil
        }
    }
}
