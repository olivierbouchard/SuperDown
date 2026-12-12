import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// ENR-1 et ENR-2 (audit du 2026-11-14, décisions Q94 et Q95) : un enregistrement qui échoue n'est plus avalé, et
/// une version modifiée ailleurs n'est plus jamais écrasée.
@MainActor @Suite(.serialized) struct EnregistrementSurTests {
    // MARK: Aides

    func dossierTemp() throws -> URL {
        _ = NSApplication.shared
        let d = FileManager.default.temporaryDirectory
            .appendingPathComponent("superdown-enr-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Un dossier sans droit d'écriture : comme un partage en lecture seule, ou un volume qui refuse.
    func lectureSeule(_ d: URL, _ oui: Bool) throws {
        try FileManager.default.setAttributes([.posixPermissions: oui ? 0o555 : 0o755], ofItemAtPath: d.path)
    }

    func lire(_ u: URL) -> String? { try? String(contentsOf: u, encoding: .utf8) }
    func existe(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.path) }

    func taper(_ e: EditorController, _ s: String, at p: Int? = nil) {
        if let p { e.textView.setSelectedRange(NSRange(location: p, length: 0)) }
        for ch in s { e.textView.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }

    /// Les fichiers « conflit » posés à côté de `stem`.
    func conflits(_ d: URL, _ stem: String) -> [URL] {
        let noms = (try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []
        return noms.filter { $0.hasPrefix("\(stem) (conflict ") }.sorted().map { d.appendingPathComponent($0) }
    }

    // MARK: ENR-1 : échec d'écriture

    @Test func echecDEcritureRenduEtCopieDeSecours() throws {
        let d = try dossierTemp()
        defer { try? lectureSeule(d, false); try? FileManager.default.removeItem(at: d) }
        let f = d.appendingPathComponent("a.md")
        try Data("original\n".utf8).write(to: f)
        let e = EditorController(text: "")
        let s = try PageSession(url: f, editor: e)
        defer { s.close() }
        var avis: [Error] = []
        s.onSaveFailure = { avis.append($0) }
        try lectureSeule(d, true)
        taper(e, "TRAVAIL ", at: 0)
        #expect(s.save() == .failed)
        #expect(s.saveError != nil)
        #expect(avis.count == 1)
        #expect(!s.isSafe)
        #expect(lire(f) == "original\n")
        // La copie de secours est hors du dossier de la page (dans Application Support de l'app).
        let copie = try #require(s.recoveryURL)
        #expect(!copie.path.hasPrefix(d.path))
        #expect(lire(copie) == "TRAVAIL original\n")
        // Un nouvel échec : la copie suit le texte, sans nouvelle alerte (une seule par épisode).
        taper(e, "X", at: 0)
        #expect(s.save() == .failed)
        #expect(avis.count == 1)
        #expect(lire(copie) == "XTRAVAIL original\n")
        // Les droits reviennent : l'enregistrement passe, l'erreur s'efface, la copie de secours aussi.
        try lectureSeule(d, false)
        #expect(s.save() == .saved)
        #expect(s.saveError == nil)
        #expect(s.isSafe)
        #expect(lire(f) == "XTRAVAIL original\n")
        #expect(!existe(copie))
    }

    @Test func dossierSupprimePendantLEdition() throws {
        let d = try dossierTemp()
        defer { try? FileManager.default.removeItem(at: d) }
        let sous = d.appendingPathComponent("Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: sous, withIntermediateDirectories: true)
        let f = sous.appendingPathComponent("a.md")
        try Data("texte\n".utf8).write(to: f)
        let e = EditorController(text: "")
        let s = try PageSession(url: f, editor: e)
        taper(e, "PRÉCIEUX ", at: 0)
        try FileManager.default.removeItem(at: sous)
        #expect(s.save() == .failed)
        #expect(!s.isSafe)
        let copie = try #require(s.recoveryURL)
        #expect(lire(copie) == "PRÉCIEUX texte\n")
        s.close()
        #expect(!existe(sous))
        try? FileManager.default.removeItem(at: copie)
    }

    @Test func changerDePageBloqueTantQueLeTexteNEstPasEnSurete() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"])
        defer { try? lectureSeule(t.url, false) }
        let a = t.url.appendingPathComponent("A.md"), b = t.url.appendingPathComponent("B.md")
        var demandes: [SaveFailureContext] = []
        t.fenetre.askAboutSaveFailure = { _, contexte, reponse in
            demandes.append(contexte)
            reponse(.cancel)
        }
        t.fenetre.open(a)
        taper(t.fenetre.editor, "!", at: 1)
        try lectureSeule(t.url, true)
        t.fenetre.open(b)
        #expect(demandes == [.leaving])
        #expect(t.fenetre.session?.url.lastPathComponent == "A.md")
        #expect(t.fenetre.editor.text == "a!")
        // Réessayer : encore en échec, l'alerte revient ; les droits reviennent, Réessayer passe et B s'ouvre.
        demandes = []
        t.fenetre.askAboutSaveFailure = { _, contexte, reponse in
            demandes.append(contexte)
            if demandes.count == 2 { try? lectureSeule(t.url, false) }
            reponse(demandes.count <= 2 ? .retry : .cancel)
        }
        t.fenetre.open(b)
        #expect(demandes == [.leaving, .leaving])
        #expect(t.fenetre.session?.url.lastPathComponent == "B.md")
        #expect(t.lire("A.md") == "a!")
    }

    @Test func abandonnerLaisseLeDisqueEtGardeLaCopieDeSecours() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"])
        defer { try? lectureSeule(t.url, false) }
        t.fenetre.askAboutSaveFailure = { _, _, reponse in reponse(.discard) }
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        taper(t.fenetre.editor, "!", at: 1)
        try lectureSeule(t.url, true)
        let session = try #require(t.fenetre.session)
        t.fenetre.open(t.url.appendingPathComponent("B.md"))
        #expect(t.fenetre.session?.url.lastPathComponent == "B.md")
        try lectureSeule(t.url, false)
        #expect(t.lire("A.md") == "a")
        let copie = try #require(session.recoveryURL)
        #expect(lire(copie) == "a!")
        try? FileManager.default.removeItem(at: copie)
    }

    @Test func enregistrerUneCopiePuisChangerDePage() throws {
        let t = try SpaceTemp(["A.md": "a", "B.md": "b"])
        defer { try? lectureSeule(t.url, false) }
        let ailleurs = try dossierTemp()
        defer { try? FileManager.default.removeItem(at: ailleurs) }
        let cible = ailleurs.appendingPathComponent("Copie de A.md")
        var choix = 0
        t.fenetre.askAboutSaveFailure = { _, _, reponse in reponse(.saveCopy) }
        t.fenetre.chooseCopyURL = { _, rendre in choix += 1; rendre(cible) }
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        taper(t.fenetre.editor, "!", at: 1)
        try lectureSeule(t.url, true)
        t.fenetre.open(t.url.appendingPathComponent("B.md"))
        #expect(choix == 1)
        #expect(lire(cible) == "a!")
        #expect(t.fenetre.session?.url.lastPathComponent == "B.md")
    }

    @Test func fermerLaFenetreBloqueTantQueLeTexteNEstPasEnSurete() throws {
        let t = try SpaceTemp(["A.md": "a"])
        defer { try? lectureSeule(t.url, false) }
        let fenetre = try #require(t.fenetre.window)
        var reponse = SaveFailureChoice.cancel
        var demandes = 0
        t.fenetre.askAboutSaveFailure = { _, contexte, rendre in
            #expect(contexte == .leaving)
            demandes += 1
            rendre(reponse)
        }
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        #expect(t.fenetre.windowShouldClose(fenetre))
        taper(t.fenetre.editor, "!", at: 1)
        try lectureSeule(t.url, true)
        #expect(!t.fenetre.windowShouldClose(fenetre))
        #expect(demandes == 1)
        #expect(t.fenetre.session != nil)
        // Abandonné : la fenêtre peut se fermer, et le disque garde son texte.
        reponse = .discard
        #expect(t.fenetre.windowShouldClose(fenetre))
        #expect(demandes == 2)
        try lectureSeule(t.url, false)
        #expect(t.lire("A.md") == "a")
        // La réponse vient plus tard (feuille ouverte) : la fenêtre attend, puis se ferme d'elle-même.
        taper(t.fenetre.editor, "?", at: 1)
        try lectureSeule(t.url, true)
        var plusTard: ((SaveFailureChoice) -> Void)?
        t.fenetre.askAboutSaveFailure = { _, _, rendre in plusTard = rendre }
        #expect(!t.fenetre.windowShouldClose(fenetre))
        plusTard?(.discard)
        #expect(t.fenetre.session == nil)
    }

    @Test func quitterAttendQueLeTexteSoitEnSurete() throws {
        let t = try SpaceTemp(["A.md": "a"])
        defer { try? lectureSeule(t.url, false) }
        let fenetres = SpaceWindows()
        fenetres.register(t.fenetre)
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        // Tout est en sûreté : on quitte tout de suite, la page est enregistrée.
        taper(t.fenetre.editor, "1", at: 1)
        #expect(fenetres.shouldTerminate { _ in Issue.record("pas de réponse différée attendue") } == .terminateNow)
        #expect(t.lire("A.md") == "a1")
        // Échec, la personne annule : on ne quitte pas.
        taper(t.fenetre.editor, "2", at: 2)
        try lectureSeule(t.url, true)
        t.fenetre.askAboutSaveFailure = { _, _, rendre in rendre(.cancel) }
        #expect(fenetres.shouldTerminate { _ in Issue.record("pas de réponse différée attendue") } == .terminateCancel)
        #expect(!fenetres.isTerminating)
        // La réponse vient plus tard (feuille ouverte) : on attend, puis on quitte si elle abandonne.
        var plusTard: ((SaveFailureChoice) -> Void)?
        t.fenetre.askAboutSaveFailure = { _, _, rendre in plusTard = rendre }
        var quitte: Bool?
        #expect(fenetres.shouldTerminate { quitte = $0 } == .terminateLater)
        #expect(quitte == nil)
        plusTard?(.discard)
        #expect(quitte == true)
    }

    @Test func echecDeLEnregistrementAutomatiqueVisibleUneFois() throws {
        let t = try SpaceTemp(["A.md": "a"])
        defer { try? lectureSeule(t.url, false) }
        var demandes: [SaveFailureContext] = []
        t.fenetre.askAboutSaveFailure = { _, contexte, rendre in demandes.append(contexte); rendre(.cancel) }
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        try lectureSeule(t.url, true)
        taper(t.fenetre.editor, "!", at: 1)
        for _ in 0..<15 where demandes.isEmpty { t.attendre(0.2) }
        #expect(demandes == [.autosave])
        taper(t.fenetre.editor, "?", at: 2)
        t.attendre(1.5)
        #expect(demandes == [.autosave])
        #expect(t.fenetre.session?.saveError != nil)
    }

    // MARK: ENR-2 : modification faite ailleurs

    @Test func nomDuFichierConflit() throws {
        let d = try dossierTemp()
        defer { try? FileManager.default.removeItem(at: d) }
        var c = DateComponents()
        (c.year, c.month, c.day, c.hour, c.minute, c.second) = (2026, 11, 14, 15, 32, 47)
        let date = try #require(Calendar.current.date(from: c))
        let page = d.appendingPathComponent("Nom.md")
        let premier = PageSession.conflictURL(for: page, date: date)
        #expect(premier.lastPathComponent == "Nom (conflict 2026-11-14 15.32).md")
        try Data().write(to: premier)
        #expect(PageSession.conflictURL(for: page, date: date).lastPathComponent == "Nom (conflict 2026-11-14 15.32) 2.md")
    }

    @Test func modificationSurLeDisqueEntreDeuxEnregistrements() throws {
        let d = try dossierTemp()
        defer { try? FileManager.default.removeItem(at: d) }
        let f = d.appendingPathComponent("a.md")
        try Data("ligne 1\n".utf8).write(to: f)
        let e = EditorController(text: "")
        let s = try PageSession(url: f, editor: e)
        defer { s.close() }
        var avis = 0
        s.onConflict = { avis += 1 }
        // Un autre Mac change le fichier ; macOS ne prévient pas (volume réseau) : seule la relecture le voit.
        try Data("ligne 1\nAUTRE\n".utf8).write(to: f)
        taper(e, "moi ", at: 0)
        #expect(s.save() == .conflict)
        #expect(avis == 1)
        #expect(s.hasConflict)
        #expect(!s.isSafe)
        #expect(lire(f) == "ligne 1\nAUTRE\n")
        // Aucune écriture tant que le conflit est ouvert, et pas de seconde alerte.
        taper(e, "x", at: 0)
        #expect(s.save() == .conflict)
        #expect(avis == 1)
        #expect(lire(f) == "ligne 1\nAUTRE\n")
        // Garder ma version : la nôtre reste à sa place, l'autre va dans un fichier « conflit » à côté.
        #expect(s.resolveConflict(keepMine: true) == .saved)
        #expect(!s.hasConflict)
        #expect(lire(f) == "xmoi ligne 1\n")
        let autres = conflits(d, "a")
        #expect(autres.count == 1)
        #expect(autres.first.flatMap(lire) == "ligne 1\nAUTRE\n")
    }

    @Test func aucuneEcriturePendantUnConflitMemeSiLAutreRevientEnArriere() throws {
        let d = try dossierTemp()
        defer { try? FileManager.default.removeItem(at: d) }
        let f = d.appendingPathComponent("a.md")
        try Data("ligne 1\n".utf8).write(to: f)
        let e = EditorController(text: "")
        let s = try PageSession(url: f, editor: e)
        defer { s.close() }
        try Data("ligne 1\nAUTRE\n".utf8).write(to: f)
        taper(e, "moi ", at: 0)
        #expect(s.save() == .conflict)
        // L'autre côté remet le fichier comme avant : le conflit reste ouvert, toujours rien d'écrit.
        try Data("ligne 1\n".utf8).write(to: f)
        #expect(s.save() == .conflict)
        #expect(lire(f) == "ligne 1\n")
        #expect(s.hasConflict)
    }

    @Test func memeTexteSurLeDisqueNEstPasUnConflit() throws {
        let d = try dossierTemp()
        defer { try? FileManager.default.removeItem(at: d) }
        let f = d.appendingPathComponent("a.md")
        try Data("a".utf8).write(to: f)
        let e = EditorController(text: "")
        let s = try PageSession(url: f, editor: e)
        defer { s.close() }
        try Data("ab".utf8).write(to: f)
        taper(e, "b", at: 1)
        #expect(s.save() == .saved)
        #expect(!s.hasConflict)
        #expect(conflits(d, "a").isEmpty)
    }

    @Test func laMinuterieNEcritPasPendantUnConflit() throws {
        let t = try SpaceTemp(["A.md": "ligne 1\n"])
        let a = t.url.appendingPathComponent("A.md")
        var demandes = 0
        var rendre: ((ConflictChoice) -> Void)?
        t.fenetre.askAboutConflict = { _, r in demandes += 1; rendre = r }
        t.fenetre.open(a)
        taper(t.fenetre.editor, "moi ", at: 0)
        // Une modification faite par un autre programme (pas un remplacement : celui-là passe pour un effacement).
        try LibraryOperations.coordinateWriting(a, options: []) { try Data("ligne 1\nAUTRE\n".utf8).write(to: $0) }
        t.attendre(2.5)
        #expect(demandes == 1)
        #expect(t.lire("A.md") == "ligne 1\nAUTRE\n")
        taper(t.fenetre.editor, "x", at: 0)
        t.attendre(1.5)
        #expect(demandes == 1)
        #expect(t.lire("A.md") == "ligne 1\nAUTRE\n")
        rendre?(.keepMine)
        #expect(t.lire("A.md") == "xmoi ligne 1\n")
        #expect(conflits(t.url, "A").first.flatMap(lire) == "ligne 1\nAUTRE\n")
    }

    @Test func prendreLAutreVersionGardeLaNotreACote() throws {
        let t = try SpaceTemp(["A.md": "ligne 1\n"])
        let a = t.url.appendingPathComponent("A.md")
        var rendre: ((ConflictChoice) -> Void)?
        t.fenetre.askAboutConflict = { _, r in rendre = r }
        t.fenetre.open(a)
        taper(t.fenetre.editor, "moi ", at: 0)
        try Data("ligne 1\nAUTRE\n".utf8).write(to: a)
        t.fenetre.session?.save()
        let r = try #require(rendre)
        r(.useOther)
        #expect(t.fenetre.editor.text == "ligne 1\nAUTRE\n")
        #expect(t.lire("A.md") == "ligne 1\nAUTRE\n")
        #expect(conflits(t.url, "A").first.flatMap(lire) == "moi ligne 1\n")
        #expect(t.fenetre.session?.hasConflict == false)
    }

    @Test func quitterLaPagePendantUnConflitGardeLesDeux() throws {
        let t = try SpaceTemp(["A.md": "ligne 1\n", "B.md": "b"])
        let a = t.url.appendingPathComponent("A.md")
        t.fenetre.askAboutConflict = { _, _ in }
        t.fenetre.open(a)
        taper(t.fenetre.editor, "moi ", at: 0)
        try Data("ligne 1\nAUTRE\n".utf8).write(to: a)
        t.fenetre.session?.save()
        #expect(t.fenetre.session?.hasConflict == true)
        t.fenetre.open(t.url.appendingPathComponent("B.md"))
        #expect(t.fenetre.session?.url.lastPathComponent == "B.md")
        #expect(t.lire("A.md") == "moi ligne 1\n")
        #expect(conflits(t.url, "A").first.flatMap(lire) == "ligne 1\nAUTRE\n")
    }

    // MARK: Le fichier n'est jamais réécrit sans raison

    @Test func ouvertPuisFermeSansChangementIdentiqueOctetPourOctet() throws {
        let d = try dossierTemp()
        defer { try? FileManager.default.removeItem(at: d) }
        let texte = "# Titre\r\n\r\nDeux espaces  \r\nNFD: e\u{301} NFC: \u{E9}\r\n\tTab\u{2028}sep\u{00A0}fin"
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(Data(texte.utf8))
        let f = d.appendingPathComponent("a.md")
        try data.write(to: f)
        let avant = try FileManager.default.attributesOfItem(atPath: f.path)
        let e = EditorController(text: "")
        let s = try PageSession(url: f, editor: e)
        #expect(s.isSafe)
        #expect(s.save() == .saved)
        s.close()
        let apres = try FileManager.default.attributesOfItem(atPath: f.path)
        #expect(try Data(contentsOf: f) == data)
        #expect(apres[.modificationDate] as? Date == avant[.modificationDate] as? Date)
        #expect(apres[.systemFileNumber] as? Int == avant[.systemFileNumber] as? Int)
        #expect(conflits(d, "a").isEmpty)
    }
}
