import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// ENR-4 (Q97), ENR-5 (Q93), ENR-11 (Q96) et ENR-12 (audit du 2026-11-14).
@MainActor @Suite(.serialized) struct EnregistrementSurSuiteTests {
    func dossierTemp() throws -> URL {
        _ = NSApplication.shared
        let d = FileManager.default.temporaryDirectory
            .appendingPathComponent("superdown-enr-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func lire(_ u: URL) -> String? { try? String(contentsOf: u, encoding: .utf8) }
    func existe(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.path) }

    func taper(_ e: EditorController, _ s: String, at p: Int? = nil) {
        if let p { e.textView.setSelectedRange(NSRange(location: p, length: 0)) }
        for ch in s { e.textView.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }

    func xattrs(_ u: URL) -> [String] {
        let n = listxattr(u.path, nil, 0, 0)
        guard n > 0 else { return [] }
        var buf = [CChar](repeating: 0, count: n)
        listxattr(u.path, &buf, n, 0)
        return buf.split(separator: 0).map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }.sorted()
    }

    // MARK: ENR-4 : tags, liens, droits (Q97)

    @Test func raisonPureDeLectureSeule() {
        #expect(PageSession.readOnlyReason(locked: false, volumeReadOnly: false, writable: true) == nil)
        #expect(PageSession.readOnlyReason(locked: true, volumeReadOnly: false, writable: false) == .finderLocked)
        #expect(PageSession.readOnlyReason(locked: false, volumeReadOnly: true, writable: true) == .other)
        #expect(PageSession.readOnlyReason(locked: false, volumeReadOnly: false, writable: false) == .other)
    }

    @Test func debloquerUnVraiFichierSansChangerSesOctets() throws {
        let t = try SpaceTemp(["A.md": "texte\r\n"])
        let f = t.url.appendingPathComponent("A.md")
        let octets = try Data(contentsOf: f)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: f.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: f.path) }
        t.fenetre.open(f)
        let s = try #require(t.fenetre.session)
        #expect(s.protectionReason == .finderLocked)
        #expect(!t.fenetre.page.lockBanner.isHidden)
        #expect(!t.fenetre.page.unlockButton.isHidden)
        try s.unlock()
        #expect(s.protectionReason == nil)
        #expect(t.fenetre.editor.textView.isEditable)
        #expect(t.fenetre.page.lockBanner.isHidden)
        #expect(try Data(contentsOf: f) == octets)
        #expect(try f.resourceValues(forKeys: [.isUserImmutableKey]).isUserImmutable == false)
    }

    @Test func taperSurUnePageVerrouilleeDemandeEtRespecteLaReponse() throws {
        let t = try SpaceTemp(["A.md": "texte"])
        let f = t.url.appendingPathComponent("A.md")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: f.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: f.path) }
        var demandes = 0
        var accepter = false
        t.fenetre.askToUnlock = { _, repondre in demandes += 1; repondre(accepter) }
        t.fenetre.open(f)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                  windowNumber: 0, context: nil, characters: "x", charactersIgnoringModifiers: "x", isARepeat: false, keyCode: 7))
        t.fenetre.editor.textView.keyDown(with: event)
        #expect(demandes == 1)
        #expect(t.fenetre.session?.isReadOnly == true)
        #expect(t.fenetre.editor.text == "texte")
        accepter = true
        t.fenetre.editor.textView.keyDown(with: event)
        #expect(demandes == 2)
        #expect(t.fenetre.session?.isReadOnly == false)
        #expect(t.fenetre.editor.text == "texte")
    }

    @Test func autreProtectionMontreUnBandeauSansBouton() throws {
        let t = try SpaceTemp(["A.md": "texte"])
        let f = t.url.appendingPathComponent("A.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: f.path)
        t.fenetre.open(f)
        #expect(t.fenetre.session?.protectionReason == .other)
        #expect(!t.fenetre.page.lockBanner.isHidden)
        #expect(t.fenetre.page.unlockButton.isHidden)
        var demandes = 0
        t.fenetre.askToUnlock = { _, repondre in demandes += 1; repondre(true) }
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "x", charactersIgnoringModifiers: "x", isARepeat: false, keyCode: 7))
        t.fenetre.editor.textView.keyDown(with: event)
        #expect(demandes == 0)
        #expect(t.fenetre.editor.text == "texte")
    }

    @Test func echecDeverrouillageEstSignale() throws {
        let t = try SpaceTemp(["A.md": "texte"])
        let f = t.url.appendingPathComponent("A.md")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: f.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: f.path) }
        t.fenetre.open(f)
        var erreurs = 0
        t.fenetre.unlockFile = { _ in throw CocoaError(.fileWriteNoPermission) }
        t.fenetre.showUnlockError = { _ in erreurs += 1 }
        t.fenetre.page.unlockButton.performClick(nil)
        #expect(erreurs == 1)
        #expect(t.fenetre.session?.isReadOnly == true)
        #expect(!t.fenetre.page.lockBanner.isHidden)
    }

    @Test func boutonDeverrouilleSansModifierLeFichier() throws {
        let t = try SpaceTemp(["A.md": "texte"])
        let f = t.url.appendingPathComponent("A.md")
        let avant = try Data(contentsOf: f)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: f.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: f.path) }
        t.fenetre.open(f)
        t.fenetre.page.unlockButton.performClick(nil)
        #expect(t.fenetre.session?.isReadOnly == false)
        #expect(t.fenetre.page.lockBanner.isHidden)
        #expect(try Data(contentsOf: f) == avant)
    }

    @Test func navigationSurPageVerrouilleeNeDemandePas() throws {
        let t = try SpaceTemp(["A.md": "texte"])
        let f = t.url.appendingPathComponent("A.md")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: f.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: f.path) }
        var demandes = 0
        t.fenetre.askToUnlock = { _, repondre in demandes += 1; repondre(false) }
        t.fenetre.open(f)
        let fleche = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "\u{f702}", charactersIgnoringModifiers: "\u{f702}", isARepeat: false, keyCode: 123))
        t.fenetre.editor.textView.keyDown(with: fleche)
        #expect(demandes == 0)
        #expect(t.fenetre.editor.text == "texte")
    }

    @Test func verrouRetireAilleursAuRetourSurLaFenetre() throws {
        let t = try SpaceTemp(["A.md": "texte\n"])
        let f = t.url.appendingPathComponent("A.md")
        let original = try Data(contentsOf: f)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: f.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: f.path) }
        t.fenetre.open(f)
        #expect(t.fenetre.session?.isReadOnly == true)
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: f.path)
        t.fenetre.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        #expect(t.fenetre.session?.isReadOnly == false)
        #expect(t.fenetre.editor.textView.isEditable)
        #expect(t.fenetre.page.lockBanner.isHidden)
        #expect(t.fenetre.window?.subtitle.contains(L("Read Only")) == false)
        #expect(try Data(contentsOf: f) == original)
    }

    @Test func verrouRetireAilleursAvisDeFichier() throws {
        let t = try SpaceTemp(["A.md": "texte"])
        let f = t.url.appendingPathComponent("A.md")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: f.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: f.path) }
        t.fenetre.open(f)
        let s = try #require(t.fenetre.session)
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: f.path)
        s.presentedItemDidChange()
        for _ in 0..<20 where s.isReadOnly { t.attendre(0.1) }
        #expect(!s.isReadOnly)
        #expect(t.fenetre.editor.textView.isEditable)
        #expect(t.fenetre.page.lockBanner.isHidden)
        #expect(t.fenetre.window?.subtitle.contains(L("Read Only")) == false)
        #expect(t.lire("A.md") == "texte")
    }

    @Test func tagsDuFinderEtAttributsGardes() throws {
        let d = try dossierTemp()
        defer { try? FileManager.default.removeItem(at: d) }
        let f = d.appendingPathComponent("a.md")
        try Data("texte\n".utf8).write(to: f)
        try (f as NSURL).setResourceValue(["Rouge"], forKey: .tagNamesKey)
        #expect(setxattr(f.path, "user.perso", "v", 1, 0, 0) == 0)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: f.path)
        let creation = try FileManager.default.attributesOfItem(atPath: f.path)[.creationDate] as? Date
        let e = EditorController(text: "")
        let s = try PageSession(url: f, editor: e)
        taper(e, "X", at: 0)
        #expect(s.save() == .saved)
        s.close()
        var g = f
        g.removeAllCachedResourceValues()
        #expect(lire(f) == "Xtexte\n")
        #expect(try g.resourceValues(forKeys: [.tagNamesKey]).tagNames == ["Rouge"])
        #expect(xattrs(f).contains("user.perso"))
        let apres = try FileManager.default.attributesOfItem(atPath: f.path)
        #expect((apres[.posixPermissions] as? Int) == 0o640)
        #expect(apres[.creationDate] as? Date == creation)
    }

    @Test func lienSymboliqueEcritDansSaCible() throws {
        let d = try dossierTemp()
        defer { try? FileManager.default.removeItem(at: d) }
        let cible = d.appendingPathComponent("vrai/cible.md"), lien = d.appendingPathComponent("lien.md")
        try FileManager.default.createDirectory(at: cible.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("cible\n".utf8).write(to: cible)
        try FileManager.default.createSymbolicLink(at: lien, withDestinationURL: cible)
        let e = EditorController(text: "")
        let s = try PageSession(url: lien, editor: e)
        taper(e, "X", at: 0)
        #expect(s.save() == .saved)
        s.close()
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: lien.path)) != nil)
        #expect(lire(cible) == "Xcible\n")
    }

    @Test func fichierProtegeOuvertEnLectureSeule() throws {
        let t = try SpaceTemp(["Protégé.md": "protégé", "Verrouillé.md": "verrou", "Libre.md": "libre"])
        let protege = t.url.appendingPathComponent("Protégé.md"), verrou = t.url.appendingPathComponent("Verrouillé.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: protege.path)
        // Finder › Get Info › Locked.
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: verrou.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: verrou.path) }
        for u in [protege, verrou] {
            t.fenetre.open(u)
            #expect(t.fenetre.session?.isReadOnly == true)
            #expect(t.fenetre.editor.textView.isEditable == false)
            #expect(t.fenetre.window?.subtitle.contains(L("Read Only")) == false)
            #expect(t.fenetre.session?.save() == .saved)
        }
        #expect(t.lire("Protégé.md") == "protégé")
        #expect(t.lire("Verrouillé.md") == "verrou")
        // La page suivante, ordinaire, redevient modifiable.
        t.fenetre.open(t.url.appendingPathComponent("Libre.md"))
        #expect(t.fenetre.session?.isReadOnly == false)
        #expect(t.fenetre.editor.textView.isEditable)
    }

    // MARK: ENR-5 et ENR-11 : enregistrement manuel (Q93, Q96)

    @Test func volumeReseauEnregistreAvecCommandeS() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"])
        t.fenetre.isOnNetworkVolume = { _ in true }
        t.fenetre.savePolicy = SavePolicy()
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        #expect(t.fenetre.session?.autosaves == false)
        #expect(t.fenetre.window?.subtitle.contains(L("Save with ⌘S")) == true)
        taper(t.fenetre.editor, "!", at: 1)
        t.attendre(1.5)
        t.fenetre.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        #expect(t.lire("A.md") == "a")
        #expect(t.fenetre.window?.isDocumentEdited == true)
        t.fenetre.saveDocument(nil)
        #expect(t.lire("A.md") == "a!")
        #expect(t.fenetre.window?.isDocumentEdited == false)
    }

    @Test func reglageEnregistrementAutomatiqueSurLeReseau() throws {
        let t = try SpaceTemp(["A.md": "a"])
        t.fenetre.isOnNetworkVolume = { _ in true }
        t.fenetre.savePolicy = SavePolicy(autosaveNetworkVolumes: true)
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        #expect(t.fenetre.session?.autosaves == true)
        taper(t.fenetre.editor, "!", at: 1)
        for _ in 0..<15 where t.lire("A.md") != "a!" { t.attendre(0.2) }
        #expect(t.lire("A.md") == "a!")
    }

    @Test func codeEtTexteBrutManuelsDOffice() throws {
        let t = try SpaceTemp(["config.json": "{}", "notes.txt": "n", "A.md": "a"])
        t.fenetre.isOnNetworkVolume = { _ in false }
        t.fenetre.savePolicy = SavePolicy()
        for nom in ["config.json", "notes.txt"] {
            t.fenetre.askAboutUnsavedChanges = { _, rendre in rendre(.dontSave) }
            t.fenetre.open(t.url.appendingPathComponent(nom))
            #expect(t.fenetre.session?.autosaves == false)
            taper(t.fenetre.editor, "x", at: 0)
        }
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        #expect(t.fenetre.session?.autosaves == true)
        t.attendre(1.3)
        #expect(t.lire("config.json") == "{}")
        #expect(t.lire("notes.txt") == "n")
        // Réglé sur « automatique » : le code s'enregistre tout seul.
        t.fenetre.savePolicy = SavePolicy(autosaveCodeAndText: true)
        t.fenetre.open(t.url.appendingPathComponent("config.json"))
        #expect(t.fenetre.session?.autosaves == true)
        taper(t.fenetre.editor, "y", at: 0)
        for _ in 0..<15 where t.lire("config.json") != "y{}" { t.attendre(0.2) }
        #expect(t.lire("config.json") == "y{}")
    }

    @Test func quitterUnePageManuelleDemandeSiOnEnregistre() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"])
        t.fenetre.isOnNetworkVolume = { _ in true }
        t.fenetre.savePolicy = SavePolicy()
        let a = t.url.appendingPathComponent("A.md"), b = t.url.appendingPathComponent("B.md")
        var reponse = UnsavedChangesChoice.cancel
        var demandes = 0
        t.fenetre.askAboutUnsavedChanges = { _, rendre in demandes += 1; rendre(reponse) }
        t.fenetre.open(a)
        // Sans modification : pas de question.
        t.fenetre.open(b)
        #expect(demandes == 0)
        t.fenetre.open(a)
        taper(t.fenetre.editor, "1", at: 1)
        t.fenetre.open(b)
        #expect(demandes == 1)
        #expect(t.fenetre.session?.url.lastPathComponent == "A.md")
        reponse = .dontSave
        t.fenetre.open(b)
        #expect(t.fenetre.session?.url.lastPathComponent == "B.md")
        #expect(t.lire("A.md") == "a")
        reponse = .save
        taper(t.fenetre.editor, "2", at: 1)
        let fenetres = SpaceWindows()
        fenetres.register(t.fenetre)
        #expect(fenetres.shouldTerminate { _ in } == .terminateNow)
        #expect(t.lire("B.md") == "b2")
        #expect(demandes == 3)
    }

    // MARK: ENR-12 : fichier effacé ou déplacé ailleurs

    @Test func remplacementCoordonneNEstPasUnEffacement() throws {
        let t = try SpaceTemp(["A.md": "avant", "B.md": "b"])
        let a = t.url.appendingPathComponent("A.md"), b = t.url.appendingPathComponent("B.md")
        var effacees = 0, conflits = 0
        t.fenetre.askAboutDeletedPage = { _, rendre in effacees += 1; rendre(.close) }
        t.fenetre.askAboutConflict = { _, _ in conflits += 1 }
        // Sans modification : un autre programme remplace le fichier (écriture « atomique » coordonnée) ; la page
        // reprend le nouveau texte au lieu de se fermer.
        t.fenetre.open(a)
        try LibraryOperations.coordinateWriting(a) { try Data("après".utf8).write(to: $0, options: .atomic) }
        for _ in 0..<20 where t.fenetre.editor.text != "après" { t.attendre(0.2) }
        #expect(t.fenetre.session?.url.lastPathComponent == "A.md")
        #expect(t.fenetre.editor.text == "après")
        // Avec une modification : c'est un conflit, pas un effacement.
        t.fenetre.open(b)
        taper(t.fenetre.editor, "moi ", at: 0)
        try LibraryOperations.coordinateWriting(b) { try Data("autre".utf8).write(to: $0, options: .atomic) }
        for _ in 0..<20 where conflits == 0 { t.attendre(0.2) }
        #expect(conflits == 1)
        #expect(effacees == 0)
        #expect(t.fenetre.session?.url.lastPathComponent == "B.md")
        #expect(t.lire("B.md") == "autre")
    }

    func effacerAilleurs(_ u: URL) throws {
        var err: NSError?
        var echec: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: u, options: .forDeleting, error: &err) { v in
            do { try FileManager.default.removeItem(at: v) } catch { echec = error }
        }
        if let e = err ?? echec { throw e }
    }

    // Q122 : « Save a Copy… » remplace « Keep This Page » ; le fichier n'est plus recréé à son ancien chemin.
    @Test func effaceAilleursAvecModificationsEnregistrerUneCopie() throws {
        let t = try SpaceTemp(["A.md": "texte"])
        let a = t.url.appendingPathComponent("A.md")
        let ailleurs = try dossierTemp()
        defer { try? FileManager.default.removeItem(at: ailleurs) }
        let copie = ailleurs.appendingPathComponent("Copie.md")
        var demandes = 0
        t.fenetre.askAboutDeletedPage = { _, rendre in demandes += 1; rendre(.saveCopy) }
        t.fenetre.chooseCopyURL = { _, donner in donner(copie) }
        t.fenetre.open(a)
        taper(t.fenetre.editor, "PRÉCIEUX ", at: 0)
        try effacerAilleurs(a)
        for _ in 0..<20 where t.fenetre.session != nil { t.attendre(0.2) }
        #expect(demandes == 1)
        #expect(lire(copie) == "PRÉCIEUX texte")
        #expect(t.fenetre.session == nil, "la page effacée se ferme")
        t.attendre(0.4)
        #expect(!existe(a), "le fichier n'est pas recréé")
    }

    @Test func effaceAilleursCopieAbandonneeRedemande() throws {
        let t = try SpaceTemp(["A.md": "texte"])
        let a = t.url.appendingPathComponent("A.md")
        var reponses: [DeletedPageChoice] = [.saveCopy, .close]
        var panneaux = 0
        t.fenetre.askAboutDeletedPage = { _, rendre in rendre(reponses.removeFirst()) }
        t.fenetre.chooseCopyURL = { _, donner in panneaux += 1; donner(nil) }
        t.fenetre.open(a)
        taper(t.fenetre.editor, "PRÉCIEUX ", at: 0)
        let s = try #require(t.fenetre.session)
        try effacerAilleurs(a)
        for _ in 0..<20 where t.fenetre.session != nil { t.attendre(0.2) }
        #expect(panneaux == 1)
        #expect(reponses.isEmpty, "le panneau annulé repose la question")
        #expect(t.fenetre.session == nil)
        #expect(!existe(a))
        let secours = try #require(s.recoveryURL)
        #expect(lire(secours) == "PRÉCIEUX texte")
        try? FileManager.default.removeItem(at: secours)
    }

    @Test func effaceAilleursAvecModificationsFermerGardeUneCopieDeSecours() throws {
        let t = try SpaceTemp(["A.md": "texte"])
        let a = t.url.appendingPathComponent("A.md")
        t.fenetre.askAboutDeletedPage = { _, rendre in rendre(.close) }
        t.fenetre.open(a)
        taper(t.fenetre.editor, "PRÉCIEUX ", at: 0)
        let s = try #require(t.fenetre.session)
        try effacerAilleurs(a)
        for _ in 0..<20 where t.fenetre.session != nil { t.attendre(0.2) }
        #expect(t.fenetre.session == nil)
        #expect(!existe(a))
        let copie = try #require(s.recoveryURL)
        #expect(lire(copie) == "PRÉCIEUX texte")
        try? FileManager.default.removeItem(at: copie)
    }

    @Test func effaceAilleursSansModificationFermeSansDemander() throws {
        let t = try SpaceTemp(["A.md": "texte"])
        var demandes = 0
        t.fenetre.askAboutDeletedPage = { _, rendre in demandes += 1; rendre(.close) }
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        try effacerAilleurs(t.url.appendingPathComponent("A.md"))
        for _ in 0..<20 where t.fenetre.session != nil { t.attendre(0.2) }
        #expect(t.fenetre.session == nil)
        #expect(demandes == 0)
    }

    @Test func misALaCorbeilleAilleursAvecModificationsEnregistrerUneCopie() throws {
        let t = try SpaceTemp(["A.md": "texte"])
        let a = t.url.appendingPathComponent("A.md")
        let corbeille = t.url.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: corbeille, withIntermediateDirectories: true)
        let copie = t.url.appendingPathComponent("Copie.md")
        var demandes = 0
        t.fenetre.askAboutDeletedPage = { _, rendre in demandes += 1; rendre(.saveCopy) }
        t.fenetre.chooseCopyURL = { _, donner in donner(copie) }
        t.fenetre.open(a)
        taper(t.fenetre.editor, "MOI ", at: 0)
        try LibraryOperations.move(a, to: corbeille.appendingPathComponent("A.md"))
        for _ in 0..<20 where demandes == 0 { t.attendre(0.2) }
        #expect(demandes == 1)
        #expect(t.lire("Copie.md") == "MOI texte")
        #expect(t.fenetre.session == nil)
        t.attendre(0.4)
        #expect(!existe(a), "le fichier n'est pas recréé à son ancien chemin")
        #expect(t.lire(".Trash/A.md") == "texte")
    }

    func corbeilleDeTest() throws -> (URL, () -> Void) {
        let corbeille = try dossierTemp()
        let avant = LibraryOperations.trashAction
        LibraryOperations.trashAction = { try FileManager.default.moveItem(at: $0, to: corbeille.appendingPathComponent($0.lastPathComponent)) }
        return (corbeille, {
            LibraryOperations.trashAction = avant
            try? FileManager.default.removeItem(at: corbeille)
        })
    }

    @Test func corbeilleDeLaBarreLateraleEnregistreDAbord() throws {
        let t = try SpaceTemp(["A.md": "texte"])
        var demandes = 0
        t.fenetre.askAboutDeletedPage = { _, rendre in demandes += 1; rendre(.close) }
        t.fenetre.askAboutUnsavedChanges = { _, rendre in demandes += 1; rendre(.cancel) }
        let (corbeille, remettre) = try corbeilleDeTest()
        defer { remettre() }
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        taper(t.fenetre.editor, "fin ", at: 0)
        let noeud = try #require(t.element("A")?.node)
        t.fenetre.sidebar.trash(noeud)
        t.attendre(0.8)
        #expect(t.fenetre.session == nil)
        #expect(demandes == 0, "page enregistrée toute seule : pas de question")
        #expect(lire(corbeille.appendingPathComponent("A.md")) == "fin texte")
    }

    // Q123 : la page ouverte, enregistrée par ⌘S et modifiée, mise à la Corbeille depuis la barre latérale : la
    // question de sortie de page d'abord (Save / Don't Save / Cancel).
    func pageManuelleModifiee(_ reponse: UnsavedChangesChoice, modifier: Bool = true) throws -> (t: SpaceTemp, demandes: Int, corbeille: URL, remettre: () -> Void) {
        let t = try SpaceTemp(["A.md": "texte"])
        t.fenetre.isOnNetworkVolume = { _ in true }
        t.fenetre.savePolicy = SavePolicy()
        var demandes = 0
        t.fenetre.askAboutUnsavedChanges = { _, rendre in demandes += 1; rendre(reponse) }
        let (corbeille, remettre) = try corbeilleDeTest()
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        #expect(t.fenetre.session?.autosaves == false)
        if modifier { taper(t.fenetre.editor, "fin ", at: 0) }
        let noeud = try #require(t.element("A")?.node)
        t.fenetre.sidebar.trash(noeud)
        t.attendre(0.4)
        return (t, demandes, corbeille, remettre)
    }

    @Test func corbeilleDUnePageManuelleModifieeAnnuler() throws {
        let r = try pageManuelleModifiee(.cancel)
        defer { r.remettre() }
        #expect(r.demandes == 1)
        #expect(r.t.lire("A.md") == "texte", "rien mis à la Corbeille")
        #expect(!existe(r.corbeille.appendingPathComponent("A.md")))
        #expect(r.t.fenetre.session?.url.lastPathComponent == "A.md")
        #expect(r.t.fenetre.editor.text == "fin texte", "les modifications restent")
    }

    @Test func corbeilleDUnePageManuelleModifieeEnregistrer() throws {
        let r = try pageManuelleModifiee(.save)
        defer { r.remettre() }
        #expect(r.demandes == 1)
        #expect(r.t.fenetre.session == nil)
        #expect(lire(r.corbeille.appendingPathComponent("A.md")) == "fin texte")
    }

    @Test func corbeilleDUnePageManuelleModifieeNePasEnregistrer() throws {
        let r = try pageManuelleModifiee(.dontSave)
        defer { r.remettre() }
        #expect(r.demandes == 1)
        #expect(r.t.fenetre.session == nil)
        #expect(lire(r.corbeille.appendingPathComponent("A.md")) == "texte")
    }

    @Test func corbeilleDUnePageManuelleSansModificationSansQuestion() throws {
        let r = try pageManuelleModifiee(.cancel, modifier: false)
        defer { r.remettre() }
        #expect(r.demandes == 0)
        #expect(r.t.fenetre.session == nil)
        #expect(lire(r.corbeille.appendingPathComponent("A.md")) == "texte")
    }
}
