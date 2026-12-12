import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Suites des encadrés dans l'éditeur (Q144) : menu des types sur l'icône, titres des types d'Obsidian, encadrés
/// repliables (chevron, état jamais écrit), tableau et image qui tiennent dans la boîte.
@MainActor @Suite struct EncadresSuitesEditeurTests {
    let base = EncadresEditeurTests()

    /// La page mise en page dans une fenêtre hors écran (jamais montrée), pour lire les fragments.
    func misEnPage(_ e: EditorController, largeur: CGFloat = 760) throws -> NSWindow {
        e.finishStyling()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: largeur, height: 1100), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.contentView = e.scrollView
        e.scrollView.frame = NSRect(x: 0, y: 0, width: largeur, height: 1100)
        let lm = try #require(e.textView.textLayoutManager)
        lm.ensureLayout(for: lm.documentRange)
        e.textView.layoutSubtreeIfNeeded()
        lm.textViewportLayoutController.layoutViewport()
        return window
    }

    func visibleDe(_ e: EditorController) -> String {
        let ns = e.analysis.string
        var out = [unichar]()
        for i in 0..<ns.length where !e.analysis.hidden.isHidden(i) { out.append(ns.character(at: i)) }
        return String(utf16CodeUnits: out, count: out.count)
    }

    // MARK: Menu des types

    @Test func menuDesCinqTypesTypeActuelCoche() throws {
        let e = editeur("> [!warning] Titre\n> Corps")
        let menu = e.calloutTypeMenu(line: 0)
        #expect(menu.items.map(\.title) == ["Note", "Tip", "Important", "Warning", "Caution"])
        #expect(menu.items.map(\.state) == [.off, .off, .off, .on, .off])
        #expect(menu.items.allSatisfy { $0.image != nil && $0.action == #selector(EditorController.chooseCalloutType(_:)) })
        // Un type d'Obsidian : sa couleur est cochée.
        #expect(editeur("> [!danger]\n> x").calloutTypeMenu(line: 0).items.map(\.state) == [.off, .off, .off, .off, .on])
    }

    @Test func choisirUnTypeReecritLeMotEtSAnnule() throws {
        let s = "> [!note]- Mon titre\n> Corps\n\nFin"
        let (e, undo) = EnTetePageEditeurTests.editeurAnnulable(s, caret: (s as NSString).length)
        let menu = e.calloutTypeMenu(line: 0)
        menu.performActionForItem(at: 3) // Warning
        #expect(e.text == "> [!warning]- Mon titre\n> Corps\n\nFin", "seul le mot change, casse, repli et titre gardés")
        #expect(e.analysis.styles[0].callout == .warning)
        #expect(e.textView.selectedRange().location == (e.text as NSString).length, "le curseur suit")
        #expect(undo.canUndo)
        undo.undo()
        #expect(e.text == s, "⌘Z remet le type d'avant")
        #expect(e.analysis.styles[0].callout == .note)
        // Le même type : rien n'est écrit, rien à annuler.
        let (f, undo2) = EnTetePageEditeurTests.editeurAnnulable("> [!NOTE]\n> x")
        #expect(!f.retypeCallout(line: 0, to: .note))
        #expect(!undo2.canUndo && f.text == "> [!NOTE]\n> x")
    }

    /// Un éditeur dont le menu des types n'est jamais montré : il est seulement noté.
    func editeurSansMenu(_ s: String) -> (EditorController, () -> [NSMenu]) {
        let e = editeur(s)
        var montres: [NSMenu] = []
        e.presentCalloutMenu = { menu, _, _, _ in montres.append(menu) }
        return (e, { montres })
    }

    @Test func clicSurLIconeOuvreLeMenuPasLeCorps() throws {
        let (e, montres) = editeurSansMenu("> [!warning] Titre\n> Corps")
        let w = try misEnPage(e)
        defer { w.contentView = nil }
        let d0 = try #require(base.decoration(e, ligne: 0))
        let padding = e.textView.textContainer?.lineFragmentPadding ?? 0
        let icone = e.textView.textContainerOrigin.x + padding + d0.textStart - CalloutStyle.iconWidth / 2
        // Clic sur l'icône (comme `mouseDown`, par `toggleTask(at:)`) : le menu, le type actuel coché.
        #expect(e.toggleTask(at: CGPoint(x: icone, y: try base.ligneY(e, ligne: 0))))
        #expect(montres().count == 1)
        #expect(montres().first?.items.first { $0.state == .on }?.title == "Warning")
        // Au même x sur le corps : rien.
        #expect(!e.toggleTask(at: CGPoint(x: icone, y: try base.ligneY(e, ligne: 1))))
        #expect(montres().count == 1)
        // Un encadré non repliable n'a pas de chevron.
        #expect(e.calloutChevronFrame(line: 0) == nil)
        #expect(e.text == "> [!warning] Titre\n> Corps", "ouvrir le menu n'écrit rien")
    }

    // MARK: Types d'Obsidian

    @Test func titreDesTypesDObsidian() {
        #expect(CalloutStyle.typeTitle(.caution, marker: Callout.marker(inLine: "> [!danger]")) == "Danger")
        #expect(CalloutStyle.typeTitle(.tip, marker: Callout.marker(inLine: "> [!success]-")) == "Success")
        #expect(CalloutStyle.typeTitle(.note, marker: Callout.marker(inLine: "> [!NOTE]")) == "Note")
        let e = editeur("> [!bug]\n> x\n\n> [!faq] Écrit\n> y")
        #expect(e.analysis.styles[0].callout == .caution && e.analysis.styles[3].callout == .important)
        #expect(Callout.title(line: 3, in: e.analysis) == "Écrit", "un titre écrit l'emporte")
    }

    // MARK: Repli

    @Test func repliéÀLOuvertureDépliéAvecPlus() throws {
        let s = "> [!note]- Replié\n> caché\n> aussi\n\n> [!tip]+ Déplié\n> visible\n\nFin"
        let e = editeur(s)
        #expect(visibleDe(e) == "Replié\nDéplié\nvisible\nFin")
        #expect(e.analysis.styles[0].calloutFolded == true && e.analysis.styles[4].calloutFolded == false)
        #expect(e.calloutStates == [true, false])
        e.finishStyling()
        #expect(Data(e.text.utf8) == Data(s.utf8), "ouvert puis enregistré sans modification : identique")
    }

    @Test func chevronReplieEtDeplieSansToucherAuFichier() throws {
        let s = "Avant\n\n> [!note]+ Titre\n> Corps\n\nAprès"
        let (e, montres) = editeurSansMenu(s)
        let w = try misEnPage(e)
        defer { w.contentView = nil }
        let chevron = try #require(e.calloutChevronFrame(line: 2))
        // À droite du titre, sur sa ligne.
        let titreY = try base.ligneY(e, ligne: 2)
        #expect(abs(chevron.midY - titreY) < 6, "\(chevron) / \(titreY)")
        let d = try #require(base.decoration(e, ligne: 2))
        #expect(chevron.minX > e.textView.textContainerOrigin.x + d.textStart + 20)
        // Le clic replie (comme `mouseDown`, par `toggleTask(at:)`).
        #expect(e.toggleTask(at: CGPoint(x: chevron.midX, y: chevron.midY)))
        #expect(visibleDe(e) == "Avant\nTitre\nAprès")
        #expect(e.text == s, "le `+` n'est pas réécrit")
        _ = try misEnPage(e)
        let ferme = try #require(e.calloutChevronFrame(line: 2))
        #expect(e.toggleTask(at: CGPoint(x: ferme.midX, y: ferme.midY)))
        #expect(visibleDe(e) == "Avant\nTitre\nCorps\nAprès")
        #expect(e.text == s)
        #expect(montres().isEmpty, "le chevron n'ouvre pas le menu")
    }

    @Test func chevronDUnTitreVide() throws {
        let (e, _) = editeurSansMenu("> [!danger]-\n> Corps")
        let w = try misEnPage(e)
        defer { w.contentView = nil }
        let chevron = try #require(e.calloutChevronFrame(line: 0))
        let d = try #require(base.decoration(e, ligne: 0))
        let font = CalloutStyle.titleFont(d.markerFont)
        let largeur = NSAttributedString(string: "Danger", attributes: [.font: font]).size().width
        let finTitre = e.textView.textContainerOrigin.x + (e.textView.textContainer?.lineFragmentPadding ?? 0) + d.textStart + largeur
        #expect(abs(chevron.minX - finTitre - CalloutStyle.chevronGap) < 1.5, "après le titre dessiné « Danger »")
    }

    @Test func frappeAilleursGardeLeRepli() throws {
        let s = "Début\n\n> [!note]- T\n> corps\n\nFin"
        let e = editeur(s, caret: 5)
        e.textView.insertText("x", replacementRange: e.textView.selectedRange())
        #expect(visibleDe(e) == "Débutx\nT\nFin")
        // Le titre d'un repliable qui change ne le déplie pas non plus.
        e.textView.setSelectedRange(NSRange(location: (e.text as NSString).range(of: " T").upperBound, length: 0))
        e.textView.insertText("i", replacementRange: e.textView.selectedRange())
        #expect(visibleDe(e) == "Débutx\nTi\nFin")
        #expect(e.text == "Débutx\n\n> [!note]- Ti\n> corps\n\nFin")
    }

    @Test func curseurDansLeCorpsDeplie() {
        let s = "> [!note]- T\n> corps\n\nFin"
        let e = editeur(s)
        #expect(e.calloutStates == [true])
        // Comme ⌘F qui trouve un mot caché.
        e.openToggles(containing: NSRange(location: (s as NSString).range(of: "corps").location, length: 5))
        #expect(e.calloutStates == [false])
        #expect(visibleDe(e) == "T\ncorps\nFin")
    }

    @Test func repliEnFinDeTexteEtCurseur() throws {
        let s = "Avant\n\n> [!note]- T\n> a\n> b"
        let e = editeur(s, caret: (s as NSString).length)
        e.toggleCalloutFold(line: 2)
        e.toggleCalloutFold(line: 2)
        #expect(visibleDe(e) == "Avant\nT")
        let p = e.textView.selectedRange().location
        #expect(!e.analysis.hidden.isHidden(p) || p == e.analysis.hidden.normalize(p), "le curseur n'est pas dans le corps caché")
    }

    // MARK: Q148

    static let symboles: [(String, [String])] = [
        ("info.circle", ["note", "info", "inconnu"]),
        ("lightbulb", ["tip", "hint"]),
        ("exclamationmark.bubble", ["important"]),
        ("exclamationmark.triangle", ["warning", "attention"]),
        ("exclamationmark.octagon", ["caution"]),
        ("doc.text", ["abstract", "summary", "tldr"]),
        ("checklist", ["todo"]),
        ("checkmark.circle", ["success", "check", "done"]),
        ("questionmark.circle", ["question", "help", "faq"]),
        ("list.bullet", ["example"]),
        ("quote.opening", ["quote", "cite"]),
        ("xmark.circle", ["failure", "fail", "missing"]),
        ("bolt", ["danger", "error"]),
        ("ladybug", ["bug"]),
    ]

    @Test func iconesParNomEtSymbolesDisponibles() throws {
        // Le banc tourne aussi sur macOS plus récent : la table système donne la version d'introduction.
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/name_availability.plist")
        let disponibilite = try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        let symboles = try #require(disponibilite["symbols"] as? [String: String])
        let versions = try #require(disponibilite["year_to_release"] as? [String: [String: String]])
        for (symbole, noms) in Self.symboles {
            let annee = try #require(symboles[symbole])
            let macOS = try #require(versions[annee]?["macOS"])
            #expect(macOS.compare("26.0", options: .numeric) != .orderedDescending, "\(symbole) : macOS \(macOS)")
            #expect(NSImage(systemSymbolName: symbole, accessibilityDescription: nil) != nil, "\(symbole)")
            for nom in noms {
                for casse in [nom, nom.uppercased()] {
                    let m = try #require(Callout.marker(inLine: "> [!\(casse)]"))
                    #expect(CalloutStyle.symbol(m.kind, marker: m) == symbole, "\(casse)")
                }
            }
        }
        #expect(CalloutStyle.symbol(.note) == "info.circle")
        #expect(CalloutKind.allCases.count == 5)
    }

    @Test func toutReplierDetailsEtEncadresSansReecriture() throws {
        let s = "Avant\r\n\r\n<details open>\r\n<summary>Détails</summary>\r\n\r\nCorps details\r\n\r\n</details>\r\n\r\n> [!note]- Fermé\r\n> Corps note\r\n\r\n> [!bug]+ Ouvert\r\n> Corps bug\r\n\r\n> [!tip] Fixe\r\n> Corps fixe\r\n"
        let e = editeur(s)
        var modifications = 0
        e.onChange = { modifications += 1 }
        let dossier = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dossier) }
        let fichier = dossier.appendingPathComponent("encadres.md")
        let octets = Data(s.utf8)
        try octets.write(to: fichier)
        #expect(e.toggleStates == [true] && e.calloutStates == [true, false])
        for (details, encadres) in [(false, true), (true, false), (false, true)] {
            // Le sélecteur du menu et du raccourci, sans NSEvent synthétique.
            e.textView.toggleAllFolds(nil)
            #expect(e.toggleStates == [details])
            #expect(e.calloutStates == [encadres, encadres])
            let visible = visibleDe(e)
            #expect(visible.contains("Corps details") == details)
            #expect(visible.contains("Corps note") == !encadres)
            #expect(visible.contains("Corps bug") == !encadres)
            #expect(visible.contains("Corps fixe"))
            #expect(Data(e.text.utf8) == octets)
            #expect(modifications == 0, "le repli ne marque pas le document modifié")
            try Data(e.text.utf8).write(to: fichier)
            #expect(try Data(contentsOf: fichier) == octets)
        }
        // Un details fermé et un encadré ouvert : c'est encore « tout replier ».
        e.calloutStates = [true, false]
        e.restyleAll()
        e.toggleAllFolds()
        #expect(e.toggleStates == [false] && e.calloutStates == [true, true])
    }

    @Test func toutReplierEncadresSeulsEtModeBrut() {
        let e = editeur("> [!note]-\n> a\n\n> [!bug]-\n> b")
        e.toggleAllFolds()
        #expect(e.calloutStates == [false, false])
        e.toggleAllFolds()
        #expect(e.calloutStates == [true, true])
        e.isRaw = true
        e.toggleAllFolds()
        #expect(e.calloutStates == [true, true])
    }

    @Test func rendusTousTypesObsidianQ148() throws {
        let noms = Self.symboles.flatMap { $0.1 }.filter { $0 != "inconnu" }
        let dossier = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../build.noindex/banc/encadres-q148").standardizedFileURL
        // Quatre planches par apparence pour garder tous les encadrés dans la capture de 1100 pt.
        for debut in stride(from: 0, to: noms.count, by: 8) {
            let s = noms[debut..<min(debut + 8, noms.count)].map {
                "> [!\($0)]\n> Corps de [!\($0)]."
            }.joined(separator: "\n\n") + "\n\nFin des types."
            for apparence in [NSAppearance.Name.aqua, .darkAqua] {
                let (image, _) = try base.rendu(editeur(s), apparence: apparence)
                if ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS"] == "1" {
                    try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
                    let mode = apparence == .aqua ? "clair" : "sombre"
                    try image.write(to: dossier.appendingPathComponent("types-\(debut / 8 + 1)-\(mode).png"))
                }
            }
        }
    }

    // MARK: Tableau et image dans un encadré

    @Test func tableauEtImageTiennentDansLaBoite() throws {
        let s = "> [!NOTE]\n> Corps\n>\n> | A | B | C |\n> |---|---|---|\n> | un texte assez long pour remplir la colonne | deux colonnes de texte qui débordent | trois cellules encore plus larges |\n>\n> ![image](absente.png)\n\n| A |\n|---|\n| x |"
        let e = editeur(s)
        let w = try misEnPage(e)
        defer { w.contentView = nil }
        let container = try #require(e.textView.textContainer)
        let boiteInterieure = container.size.width - container.lineFragmentPadding - CalloutStyle.trailing
        let f = try #require(e.titleFragment(line: 5))
        let v = try #require(f.tableViewport)
        #expect(v.content > v.visible, "le tableau est plus large que la boîte : il défile")
        #expect(v.left + v.visible <= boiteInterieure + 0.5, "le tableau s'arrête à la marge intérieure de la boîte")
        // Hors encadré, rien ne change : jusqu'au bord de la colonne.
        let hors = try #require(e.titleFragment(line: 11)?.tableViewport)
        #expect(abs(hors.left + hors.visible - (container.size.width - container.lineFragmentPadding)) < 0.5)
        // L'image (ici le cadre d'une image absente) : la largeur de la boîte, sans déborder.
        let image = try #require(e.imageDisplay(line: 7))
        let d = try #require(base.decoration(e, ligne: 7))
        #expect(d.textStart + image.size.width <= e.columnWidth - CalloutStyle.trailing + 0.5,
                "\(d.textStart) + \(image.size.width) > \(e.columnWidth) - \(CalloutStyle.trailing)")
    }

    // MARK: Rendus

    /// Types d'Obsidian, encadré replié et déplié, tableau et image dans un encadré, en clair et en sombre. Avec
    /// `SUPERDOWN_RENDUS=1`, les images vont dans `build.noindex/banc/encadres-suites/`.
    @Test func rendusDesSuites() throws {
        var s = "Types d'Obsidian :\n\n"
        for nom in ["info", "success", "question", "attention", "danger", "bug", "quote"] {
            s += "> [!\(nom)]\n> Corps de `[!\(nom)]`.\n\n"
        }
        s += "> [!example]- Un encadré replié (le chevron à droite du titre)\n> Corps caché.\n\n"
        s += "> [!tip]+ Un encadré déplié\n> Corps visible.\n\n"
        s += "> [!NOTE]\n> Un tableau et une image dans un encadré :\n>\n> | Colonne A | Colonne B | Colonne C |\n> |---|---|---|\n> | un texte assez long pour remplir la colonne | deux colonnes de texte qui débordent | trois |\n>\n> ![image](absente.png)\n\nAprès."
        let dossier = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../build.noindex/banc/encadres-suites").standardizedFileURL
        for nom in [NSAppearance.Name.aqua, .darkAqua] {
            let e = editeur(s)
            #expect(e.calloutStates == [true, false])
            let (image, _) = try base.rendu(e, apparence: nom)
            if ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS"] == "1" {
                try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
                try image.write(to: dossier.appendingPathComponent(nom == .aqua ? "encadres-suites-clair.png" : "encadres-suites-sombre.png"))
            }
        }
    }
}
