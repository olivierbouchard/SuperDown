import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Un fichier enregistré seulement par ⌘S (comme `ManualDocument` dans l'app).
final class DocumentManuelTest: DocumentTexte {
    nonisolated override class var autosavesInPlace: Bool { false }
}

/// Des fichiers dans un dossier temporaire hors de tout Space, ouverts comme des documents (NSDocument).
@MainActor final class DossierHorsSpace {
    let url: URL
    init(_ fichiers: [String: Data]) throws {
        _ = NSApplication.shared
        url = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-hors-space-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for (nom, octets) in fichiers { try octets.write(to: url.appendingPathComponent(nom)) }
    }
    convenience init(textes: [String: String]) throws {
        try self.init(textes.mapValues { Data($0.utf8) })
    }
    deinit { try? FileManager.default.removeItem(at: url) }

    func fichier(_ nom: String) -> URL { url.appendingPathComponent(nom) }

    func document(_ nom: String, manuel: Bool = false) throws -> DocumentTexte {
        let type = manuel ? DocumentManuelTest.self : DocumentTexte.self
        return try type.init(contentsOf: fichier(nom), ofType: "net.daringfireball.markdown")
    }

    func octets(_ nom: String) -> Data { (try? Data(contentsOf: fichier(nom))) ?? Data() }
    func date(_ nom: String) -> Date? { try? fichier(nom).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
}

/// Les onglets maison aussi dans les fenêtres de documents hors Space (Q202) : la même barre que les fenêtres de
/// Space (pastille du titre = onglet actif, petites pastilles, +, ×, raccourcis), un seul éditeur pour la fenêtre, un
/// NSDocument par onglet. Fenêtres jamais affichées.
@MainActor @Suite(.serialized) struct OngletsHorsSpaceTests {
    private func fenetres() -> DocumentWindows {
        let f = DocumentWindows()
        f.bringToFront = { _ in }
        f.nouveauDocument = { DocumentTexte() }
        return f
    }

    private func ouvre(_ f: DocumentWindows, _ docs: DocumentTexte...) -> DocumentWindowController {
        for d in docs { f.place(d) }
        let c = docs.last!.fenetre!
        dessine(c)
        return c
    }

    private func dessine(_ c: DocumentWindowController, largeur: CGFloat = 1000) {
        for _ in 0..<2 {
            c.window?.setFrame(NSRect(x: 0, y: 0, width: largeur, height: 700), display: true)
            c.window?.layoutIfNeeded(); c.window?.displayIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        }
    }

    private func attends(_ secondes: TimeInterval = 3, _ condition: () -> Bool) {
        let fin = Date(timeIntervalSinceNow: secondes)
        while !condition() && Date() < fin { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
    }

    private func dansLaFenetre(_ v: NSView) -> NSRect { v.convert(v.bounds, to: nil) }
    private func noms(_ c: DocumentWindowController) -> [String] { c.titreBarre.inactifs.map(\.titre) }

    private func touche(_ c: DocumentWindowController, _ caracteres: String, _ mods: NSEvent.ModifierFlags) -> Bool {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0,
                                 windowNumber: c.window?.windowNumber ?? 0, context: nil, characters: caracteres,
                                 charactersIgnoringModifiers: caracteres, isARepeat: false, keyCode: 0)!
        return c.window!.performKeyEquivalent(with: e)
    }

    private func tape(_ c: DocumentWindowController, _ texte: String) {
        let tv = c.editor.textView
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        tv.insertText(texte, replacementRange: tv.selectedRange())
        // Fin de l'événement : le groupe d'annulation se ferme, le document se sait modifié.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    }

    private func fermeTout(_ f: DocumentWindows) {
        for c in f.controllers { c.fermeSansQuestion() }
    }

    // MARK: Une seule barre, la même que dans un Space

    /// Plus d'onglets de macOS : la fenêtre refuse leur barre ; la pastille du titre (le nom avec `.md`, Q197) et le
    /// bouton + juste après ; pas de ‹ › (un document n'a pas d'historique).
    @Test func plusDeBarreDOngletsDeMacOS() throws {
        let d = try DossierHorsSpace(textes: ["A.md": "a"])
        let f = fenetres()
        defer { fermeTout(f) }
        let c = ouvre(f, try d.document("A.md"))
        let w = try #require(c.window)
        #expect(w is FenetreOnglets)
        #expect(w.tabbingMode == .disallowed)
        #expect(c.onglets.count == 1)
        #expect(c.titreBarre.titre.stringValue == "A.md")
        #expect(w.title == "A.md", "le titre de la fenêtre (menu Window) garde .md")
        #expect(c.titreBarre.navigation.superview == nil, "pas de ‹ › hors Space")
        #expect(w.representedURL?.lastPathComponent == "A.md", "le fichier reste connu de macOS (Accessibilité)")
        #expect(w.standardWindowButton(.documentIconButton)?.isHidden ?? true, "pas d'icône de document à côté du logo")
        #expect(c.titreBarre.inactifs.isEmpty)
        let pastille = dansLaFenetre(c.titreBarre.pastille), plus = dansLaFenetre(c.titreBarre.plus)
        #expect(pastille.width > 20 && pastille.minX > dansLaFenetre(c.titreBarre.marque).maxX, "la pastille après le logo : \(pastille)")
        #expect(plus.minX == pastille.maxX + TitreBarre.ecartPlus, "+ juste après la pastille : \(plus) \(pastille)")
        #expect(c.titreBarre.fermerActif.isHidden)
        c.titreBarre.survolePastille(true)
        #expect(c.titreBarre.fermerActif.isHidden, "pas de × avec un seul onglet")
    }

    /// Un deuxième fichier hors Space s'ouvre dans un nouvel onglet de la fenêtre au premier plan (comme macOS le
    /// faisait avec `.preferred`) ; le premier devient une petite pastille à gauche.
    @Test func deuxiemeFichierDansUnNouvelOnglet() throws {
        let d = try DossierHorsSpace(textes: ["A.md": "aaa", "B.md": "bbb"])
        let f = fenetres()
        defer { fermeTout(f) }
        let a = try d.document("A.md"), b = try d.document("B.md")
        let c = ouvre(f, a, b)
        #expect(f.controllers.count == 1, "une seule fenêtre")
        #expect(a.fenetre === c && b.fenetre === c)
        #expect(c.onglets.count == 2 && c.onglets.active == 1)
        #expect(c.editor.text == "bbb")
        #expect(c.titreBarre.titre.stringValue == "B.md" && c.window?.title == "B.md")
        #expect(noms(c) == ["A.md"])
        #expect(dansLaFenetre(c.titreBarre.inactifs[0]).maxX < dansLaFenetre(c.titreBarre.pastille).minX)
        #expect(c.document === b, "le document actif est celui de la fenêtre (menus File, point de modification)")
        #expect(a.windowControllers.isEmpty, "un onglet inactif n'a pas de fenêtre à lui")
        #expect(a.editor == nil && b.editor === c.editor, "un seul éditeur, prêté à l'onglet actif")
    }

    /// Un document déjà ouvert dans un onglet inactif (rouvert depuis le Finder : NSDocumentController appelle
    /// `showWindows`) : son onglet est choisi, pas de nouvel onglet.
    @Test func documentDejaOuvertRetrouveSonOnglet() throws {
        let d = try DossierHorsSpace(textes: ["A.md": "aaa", "B.md": "bbb"])
        let f = fenetres()
        defer { fermeTout(f) }
        let a = try d.document("A.md"), b = try d.document("B.md")
        let c = ouvre(f, a, b)
        a.showWindows()
        #expect(c.onglets.count == 2 && c.onglets.active == 0)
        #expect(c.editor.text == "aaa" && c.document === a)
    }

    /// Restauration (et toute demande d'une fenêtre à part) : le document a sa propre fenêtre.
    @Test func nouvelleFenetreQuandOnLaDemande() throws {
        let d = try DossierHorsSpace(textes: ["A.md": "aaa", "B.md": "bbb"])
        let f = fenetres()
        defer { fermeTout(f) }
        let a = try d.document("A.md"), b = try d.document("B.md")
        f.place(a)
        b.nouvelleFenetre = true
        f.place(b)
        #expect(f.controllers.count == 2)
        #expect(a.fenetre !== b.fenetre)
    }

    // MARK: Changer d'onglet

    /// Chaque onglet retrouve son texte, sa sélection et sa position ; une modification d'un fichier qui s'enregistre
    /// tout seul est mise en sûreté en le quittant.
    @Test func chaqueOngletGardeSonTexteEtSaPlace() throws {
        let long = (1...200).map { "Ligne \($0) du document A." }.joined(separator: "\n\n")
        let d = try DossierHorsSpace(textes: ["A.md": long, "B.md": "bbb"])
        let f = fenetres()
        defer { fermeTout(f) }
        let a = try d.document("A.md"), b = try d.document("B.md")
        let c = ouvre(f, a)
        tape(c, "\n\nFin.")
        let selection = NSRange(location: 1200, length: 7)
        c.editor.textView.setSelectedRange(selection)
        c.editor.textView.scrollRangeToVisible(selection)
        dessine(c)
        let haut = try #require(c.editor.ligneDuHaut())
        #expect(haut.location > 0, "la page a défilé")
        f.place(b)
        dessine(c)
        #expect(c.editor.text == "bbb")
        // Tout de suite, pas une seconde plus tard par l'enregistrement automatique.
        attends(0.3) { String(decoding: d.octets("A.md"), as: UTF8.self) == long + "\n\nFin." }
        #expect(String(decoding: d.octets("A.md"), as: UTF8.self) == long + "\n\nFin.", "mise en sûreté en quittant l'onglet")
        #expect(!a.isDocumentEdited)
        c.selectTab(0)
        dessine(c)
        #expect(c.editor.text == long + "\n\nFin.")
        #expect(c.editor.textView.selectedRange() == selection)
        #expect(c.editor.ligneDuHaut()?.location == haut.location, "la même ligne en haut")
        #expect(c.editor.undoManagerProvider?() === a.undoManager, "⌘Z va au document actif")
    }

    /// Un document jamais enregistré (Untitled) garde son texte en mémoire quand on le quitte : aucune question, rien
    /// d'écrit.
    @Test func untitledGardeSonTexte() throws {
        let d = try DossierHorsSpace(textes: ["A.md": "aaa"])
        let f = fenetres()
        defer { fermeTout(f) }
        let a = try d.document("A.md")
        let c = ouvre(f, a)
        c.newTab(nil)
        #expect(c.onglets.count == 2 && c.onglets.active == 1)
        let u = try #require(c.document as? DocumentTexte)
        #expect(u.fileURL == nil && c.editor.text.isEmpty, "⌘T : un document vide, sans fichier")
        var demande = false
        c.askAboutUnsavedChanges = { _, r in demande = true; r(.cancel) }
        tape(c, "brouillon")
        c.selectTab(0)
        #expect(!demande && c.editor.text == "aaa")
        #expect(u.texte == "brouillon" && u.isDocumentEdited)
        c.selectTab(1)
        #expect(c.editor.text == "brouillon")
    }

    /// Un fichier enregistré par ⌘S et modifié : changer d'onglet pose la question Save / Don't Save / Cancel (Q200).
    @Test func fichierManuelDemandeAvantDeChangerDOnglet() throws {
        let d = try DossierHorsSpace(textes: ["A.md": "aaa", "B.md": "bbb"])
        let f = fenetres()
        defer { fermeTout(f) }
        let a = try d.document("A.md", manuel: true), b = try d.document("B.md")
        let c = ouvre(f, a, b)
        c.selectTab(0)
        tape(c, " modifié")
        var reponse = UnsavedChangesChoice.cancel
        var questions = 0
        c.askAboutUnsavedChanges = { doc, r in questions += 1; #expect(doc === a); r(reponse) }
        c.selectTab(1)
        #expect(questions == 1 && c.onglets.active == 0 && c.editor.text == "aaa modifié", "Cancel : on reste")
        reponse = .dontSave
        c.selectTab(1)
        #expect(c.onglets.active == 1 && c.editor.text == "bbb")
        #expect(d.octets("A.md") == Data("aaa".utf8), "Don't Save : rien d'écrit")
        #expect(a.texte == "aaa" && !a.isDocumentEdited, "Don't Save : les modifications sont abandonnées")
        c.selectTab(0)
        tape(c, " gardé")
        reponse = .save
        c.selectTab(1)
        attends { d.octets("A.md") == Data("aaa gardé".utf8) }
        #expect(d.octets("A.md") == Data("aaa gardé".utf8), "Save : écrit")
        #expect(c.onglets.active == 1)
    }

    /// ⌘T, ⌃Tab, ⌃⇧Tab, ⇧⌘] / ⇧⌘[, ⌘1 à ⌘9 (⌘9 : le dernier), comme dans un Space.
    @Test func raccourcisClavier() throws {
        let d = try DossierHorsSpace(textes: ["A.md": "a", "B.md": "b", "C.md": "c"])
        let f = fenetres()
        defer { fermeTout(f) }
        let c = ouvre(f, try d.document("A.md"), try d.document("B.md"), try d.document("C.md"))
        #expect(c.onglets.active == 2)
        #expect(touche(c, "\t", [.control]) && c.onglets.active == 0, "⌃Tab après le dernier : le premier")
        #expect(touche(c, "\t", [.control, .shift]) && c.onglets.active == 2)
        #expect(touche(c, "[", [.command, .shift]) && c.onglets.active == 1)
        #expect(touche(c, "]", [.command, .shift]) && c.onglets.active == 2)
        #expect(touche(c, "1", [.command]) && c.editor.text == "a")
        #expect(touche(c, "9", [.command]) && c.editor.text == "c")
        #expect(!touche(c, "5", [.command]), "pas de 5e onglet : la touche continue son chemin")
        let suivant = NSMenuItem(title: "Show Next Tab", action: #selector(NSWindow.selectNextTab(_:)), keyEquivalent: "")
        #expect(c.window!.validateMenuItem(suivant))
        let fusion = NSMenuItem(title: "Merge All Windows", action: #selector(NSWindow.mergeAllWindows(_:)), keyEquivalent: "")
        #expect(!c.window!.validateMenuItem(fusion))
    }

    /// Les pastilles : clic sur un onglet inactif pour y aller, + pour un nouvel onglet vide.
    @Test func clicsDansLaBarre() throws {
        let d = try DossierHorsSpace(textes: ["A.md": "a", "B.md": "b"])
        let f = fenetres()
        defer { fermeTout(f) }
        let c = ouvre(f, try d.document("A.md"), try d.document("B.md"))
        c.titreBarre.inactifs[0].onSelect?()
        #expect(c.onglets.active == 0 && c.editor.text == "a")
        c.titreBarre.plus.onClick?()
        dessine(c)
        #expect(c.onglets.count == 3 && c.onglets.active == 1, "+ : juste après l'onglet actif")
        #expect(noms(c) == ["A.md", "B.md"])
    }

    // MARK: Fermer

    /// ⌘W ferme l'onglet (celui de droite devient actif), × ou clic du milieu un onglet inactif ; le document fermé
    /// quitte la fenêtre.
    @Test func fermerDesOnglets() throws {
        let d = try DossierHorsSpace(textes: ["A.md": "a", "B.md": "b", "C.md": "c"])
        let f = fenetres()
        defer { fermeTout(f) }
        let a = try d.document("A.md"), b = try d.document("B.md"), cc = try d.document("C.md")
        let c = ouvre(f, a, b, cc)
        c.selectTab(1)
        let fermer = NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        c.window?.performClose(fermer)
        attends { c.onglets.count == 2 }
        #expect(c.onglets.count == 2 && c.editor.text == "c", "l'onglet de droite")
        #expect(b.fenetre == nil && b.windowControllers.isEmpty && b.estFerme)
        #expect(f.controllers.contains { $0 === c }, "la fenêtre reste")
        dessine(c)
        c.titreBarre.inactifs[0].onClose?()
        attends { c.onglets.count == 1 }
        #expect(c.onglets.count == 1 && c.editor.text == "c" && a.fenetre == nil)
        #expect(c.titreBarre.inactifs.isEmpty)
    }

    /// Le clic du milieu ferme l'onglet inactif.
    @Test func clicDuMilieu() throws {
        let d = try DossierHorsSpace(textes: ["A.md": "a", "B.md": "b"])
        let f = fenetres()
        defer { fermeTout(f) }
        let c = ouvre(f, try d.document("A.md"), try d.document("B.md"))
        let v = c.titreBarre.inactifs[0]
        let p = v.convert(NSPoint(x: 10, y: 10), to: nil)
        let e = NSEvent(cgEvent: CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: p, mouseButton: .center)!)!
        v.otherMouseDown(with: e)
        attends { c.onglets.count == 1 }
        #expect(c.onglets.count == 1 && c.editor.text == "b")
    }

    /// Un document fermé d'ailleurs (un Untitled vide fermé à l'ouverture d'un Space, `DocumentCloser`) : son onglet
    /// disparaît, la fenêtre et les autres onglets restent ; seul, il ferme la fenêtre.
    @Test func documentFermeDAilleurs() throws {
        let d = try DossierHorsSpace(textes: ["A.md": "aaa"])
        let f = fenetres()
        defer { fermeTout(f) }
        let a = try d.document("A.md")
        let c = ouvre(f, a)
        c.newTab(nil)
        let u = try #require(c.document as? DocumentTexte)
        c.newTab(nil)
        let v = try #require(c.document as? DocumentTexte)
        u.close()
        #expect(c.onglets.count == 2 && c.document === v, "l'onglet inactif est retiré")
        v.close()
        #expect(f.controllers.contains { $0 === c } && c.onglets.count == 1, "l'onglet actif aussi, la fenêtre reste")
        #expect(c.document === a && c.editor.text == "aaa")
        a.close()
        attends { f.controllers.isEmpty }
        #expect(f.controllers.isEmpty, "le dernier ferme la fenêtre")
    }

    /// RAM : un onglet fermé ne garde rien en vie, ni son document ni son texte.
    @Test func ongletFermeLibereSonDocument() throws {
        let d = try DossierHorsSpace(textes: ["A.md": "a", "B.md": "b", "C.md": "c"])
        let f = fenetres()
        defer { fermeTout(f) }
        let c = ouvre(f, try d.document("A.md"))
        weak var b: DocumentTexte?
        weak var cc: DocumentTexte?
        autoreleasepool {
            let x = try! d.document("B.md"), y = try! d.document("C.md")
            b = x; cc = y
            f.place(x); f.place(y)
            c.selectTab(0)
            c.closeTab(2)
            c.selectTab(1)
            c.closeTab(1)
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        #expect(c.onglets.count == 1)
        #expect(b == nil, "l'onglet actif fermé")
        #expect(cc == nil, "l'onglet inactif fermé")
    }

    /// Le dernier onglet fermé ferme la fenêtre ; le bouton rouge ferme tous les onglets.
    @Test func boutonRougeFermeTout() throws {
        let d = try DossierHorsSpace(textes: ["A.md": "a", "B.md": "b"])
        let f = fenetres()
        let a = try d.document("A.md"), b = try d.document("B.md")
        let c = ouvre(f, a, b)
        c.window?.performClose(c.window?.standardWindowButton(.closeButton))
        attends { f.controllers.isEmpty }
        #expect(f.controllers.isEmpty, "la fenêtre est fermée")
        #expect(a.fenetre == nil && b.fenetre == nil)
        #expect(a.estFerme && b.estFerme, "chaque document est fermé, l'actif compris")
    }

    // MARK: Le fichier n'est jamais réécrit sans raison

    /// Ouverts, passés d'un onglet à l'autre, fermés, sans modification : les fichiers restent identiques octet pour
    /// octet (marque BOM et fins de ligne Windows comprises), date de modification comprise.
    @Test func fichiersJamaisReecrits() throws {
        let bom = Data([0xEF, 0xBB, 0xBF]) + Data("# Titre\r\n\r\nTexte  \r\n- point\r\n".utf8)
        let d = try DossierHorsSpace(["A.md": bom, "B.md": Data("b\n\n\n".utf8), "C.md": Data("c".utf8)])
        let avant = ["A.md", "B.md", "C.md"].map { (d.octets($0), d.date($0)) }
        let f = fenetres()
        let c = ouvre(f, try d.document("A.md"), try d.document("B.md", manuel: true), try d.document("C.md"))
        for i in [0, 1, 2, 0, 2, 1] { c.selectTab(i); dessine(c) }
        c.newTab(nil)
        c.closeTab(c.onglets.active)
        c.closeTab(0)
        attends { c.onglets.count == 2 }
        c.window?.performClose(c.window?.standardWindowButton(.closeButton))
        attends { f.controllers.isEmpty }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.3))
        let apres = ["A.md", "B.md", "C.md"].map { (d.octets($0), d.date($0)) }
        for (x, y) in zip(avant, apres) {
            #expect(x.0 == y.0)
            #expect(x.1 == y.1)
        }
    }

    // MARK: Renommer

    /// Double-clic sur la pastille : seul le nom est choisi ; `.md` est gardé s'il n'est pas tapé, jamais doublé.
    @Test func renommerParLeTitre() throws {
        let d = try DossierHorsSpace(textes: ["Notes.md": "n", "B.md": "b"])
        let f = fenetres()
        defer { fermeTout(f) }
        let n = try d.document("Notes.md")
        let c = ouvre(f, try d.document("B.md"), n)
        let modif = try #require(c.titreBarre.nomAModifier())
        #expect(modif.nom == "Notes.md" && modif.choix == 5)
        #expect(c.titreBarre.onRename("Idées"))
        attends { c.titreBarre.titre.stringValue == "Idées.md" }
        #expect(n.fileURL?.lastPathComponent == "Idées.md")
        #expect(FileManager.default.fileExists(atPath: d.fichier("Idées.md").path))
        #expect(!FileManager.default.fileExists(atPath: d.fichier("Notes.md").path))
        #expect(c.titreBarre.titre.stringValue == "Idées.md")
        #expect(c.titreBarre.onRename("Plan.md"))
        attends { n.fileURL?.lastPathComponent == "Plan.md" }
        #expect(n.fileURL?.lastPathComponent == "Plan.md", "pas de .md.md")
        c.newTab(nil)
        #expect(c.titreBarre.nomAModifier() == nil, "un document sans fichier : rien à renommer")
    }

    // MARK: Relance

    /// Les onglets d'une fenêtre sont retenus avec elle (restauration de macOS) ; à la relance, les fichiers encore là
    /// reviennent dans la même fenêtre, sur l'onglet actif d'alors.
    @Test func ongletsRetenusPourLaRelance() throws {
        let d = try DossierHorsSpace(textes: ["A.md": "a", "B.md": "b", "C.md": "c"])
        let f = fenetres()
        defer { fermeTout(f) }
        let c = ouvre(f, try d.document("A.md"), try d.document("B.md"), try d.document("C.md"))
        c.newTab(nil)
        c.selectTab(1)
        let etat = c.etatRetenu
        #expect(etat.fichiers.map(\.lastPathComponent) == ["A.md", "B.md", "C.md"], "les documents sans fichier ne sont pas retenus")
        #expect(etat.actif == 1)
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        c.window(c.window!, willEncodeRestorableState: coder)
        let lu = try NSKeyedUnarchiver(forReadingFrom: coder.encodedData)
        // La fenêtre rouverte par macOS avec son document actif (B), puis ses autres onglets.
        try FileManager.default.removeItem(at: d.fichier("C.md"))
        let f2 = fenetres()
        f2.ouvrirFichier = { url in try? DocumentTexte(contentsOf: url, ofType: "net.daringfireball.markdown") }
        defer { fermeTout(f2) }
        let b2 = try d.document("B.md")
        b2.nouvelleFenetre = true
        f2.place(b2)
        let c2 = try #require(b2.fenetre)
        c2.window(c2.window!, didDecodeRestorableState: lu)
        #expect(c2.onglets.count == 2, "C.md a disparu : sauté")
        #expect(c2.onglets.items.map { $0.document.fileURL?.lastPathComponent } == ["A.md", "B.md"])
        #expect(c2.onglets.active == 1 && c2.editor.text == "b")
    }
}
