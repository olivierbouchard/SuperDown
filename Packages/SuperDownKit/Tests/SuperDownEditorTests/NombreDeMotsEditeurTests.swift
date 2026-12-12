import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Le nombre de mots en bas de la page (Q152) : caché d'office et alors sans aucun coût (ni vue, ni observateur) ;
/// montré, il suit la frappe et la sélection, en différé ; un clic passe des mots aux caractères. Aucune fenêtre n'est
/// affichée.
@MainActor @Suite struct NombreDeMotsEditeurTests {
    func reglages() -> WordCountSettings { WordCountSettings(defaults: AppDefaults.temporary()) }

    func compteur(_ s: String, kind: DocumentKind = .markdown, montre: Bool = true) -> (EditorController, WordCountController, WordCountSettings) {
        let e = editeur(s)
        if kind != .markdown { e.documentKind = kind }
        let r = reglages()
        r.isShown = montre
        let c = WordCountController(editor: e, settings: r)
        c.locale = Locale(identifier: "en_US")
        return (e, c, r)
    }

    @Test func cacheDOfficeEtSansCout() {
        let r = reglages()
        #expect(!r.isShown, "caché d'office")
        let e = editeur("Un deux trois")
        let c = WordCountController(editor: e, settings: r)
        #expect(c.label == nil, "aucune vue créée")
        #expect(!c.isObserving, "aucun observateur")
        e.taper(" quatre")
        #expect(!c.isPending, "rien de calculé ni de prévu")
        #expect(e.scrollView.subviews.allSatisfy { !($0 is WordCountLabel) })
    }

    @Test func montreSuitLaFrappeEnDiffere() throws {
        let (e, c, _) = compteur("# Titre\n\nUn **deux** trois")
        let label = try #require(c.label)
        #expect(label.superview === e.scrollView, "dans la zone de la page, en bas à droite")
        #expect(label.title == "4 words")
        e.textView.setSelectedRange(NSRange(location: e.text.utf16.count, length: 0))
        e.taper(" quatre cinq")
        #expect(c.isPending, "calcul différé")
        #expect(label.title == "4 words", "pas encore recalculé à la frappe")
        c.flush()
        #expect(!c.isPending)
        #expect(label.title == "6 words")
    }

    @Test func selection() throws {
        let (e, c, _) = compteur("Un deux trois quatre")
        let label = try #require(c.label)
        e.textView.setSelectedRange(NSRange(location: 3, length: 10))
        #expect(c.isPending)
        c.flush()
        #expect(label.title == "2 of 4 words")
        e.textView.setSelectedRange(NSRange(location: 3, length: 0))
        c.flush()
        #expect(label.title == "4 words")
        e.textView.setSelectedRange(NSRange(location: 0, length: 2))
        c.flush()
        #expect(label.title == "1 of 4 words")
    }

    @Test func clicBasculeMotsCaracteresEtMemorise() throws {
        let (e, c, r) = compteur("Un mot")
        let label = try #require(c.label)
        #expect(label.title == "2 words")
        label.performClick(nil)
        #expect(r.showsCharacters, "retenu dans les préférences")
        #expect(label.title == "6 characters")
        e.textView.setSelectedRange(NSRange(location: 0, length: 2))
        c.flush()
        #expect(label.title == "2 of 6 characters")
        label.performClick(nil)
        #expect(!r.showsCharacters)
        #expect(label.title == "1 of 2 words")
    }

    @Test func singulierEtMilliers() throws {
        let (e, c, _) = compteur("Un")
        #expect(c.label?.title == "1 word")
        e.replaceAll(with: Array(repeating: "mot", count: 1234).joined(separator: " "))
        c.flush()
        #expect(c.label?.title == "1,234 words")
    }

    @Test func reglageCacheEtMontre() throws {
        let (e, c, r) = compteur("Un deux")
        let label = try #require(c.label)
        r.isShown = false
        #expect(label.isHidden && !c.isObserving)
        e.taper("trois ")
        #expect(!c.isPending)
        r.isShown = true
        #expect(!label.isHidden && c.isObserving)
        #expect(label.title == "3 words", "recalculé en se montrant")
    }

    @Test func codeEtTexteSansMasque() throws {
        let s = "# pas un **titre**"
        let (_, md, rm) = compteur(s)
        let (_, txt, rt) = compteur(s, kind: .plainText)
        let (_, code, _) = compteur(s, kind: .code(.python))
        #expect(md.label?.title == "3 words")
        rm.showsCharacters = true
        #expect(md.label?.title == "12 characters", "markdown : « pas un titre », sans les symboles cachés")
        rt.showsCharacters = true
        #expect(txt.label?.title == "18 characters", "texte brut : tout compte, symboles compris")
        #expect(code.label?.title == "3 words")
    }

    @Test func grosFichierAttendPlusLongtemps() {
        #expect(WordCountController.delay(forLength: 1_000) < WordCountController.delay(forLength: 2_000_000))
        #expect(WordCountController.delay(forLength: 2_000_000) <= 1)
    }

    /// Rendu hors écran de la page avec l'étiquette, en clair et en sombre (fenêtre jamais affichée) : de l'encre dans le
    /// coin en bas à droite. Avec `SUPERDOWN_RENDUS=1`, les images vont dans `build.noindex/banc/nombre-de-mots/`.
    @Test func renduClairEtSombre() throws {
        let texte = "# Nombre de mots\n\nUne page avec du **gras**, un [lien](https://example.com) et une liste :\n\n- un\n- deux\n"
        let dossier = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../build.noindex/banc/nombre-de-mots").standardizedFileURL
        for (nom, fichier) in [(NSAppearance.Name.aqua, "clair"), (.darkAqua, "sombre")] {
            for selection in [false, true] {
                let (e, c, _) = compteur(texte)
                if selection {
                    e.textView.setSelectedRange((texte as NSString).range(of: "Une page avec"))
                    c.flush()
                }
                e.finishStyling()
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 320), styleMask: [.titled],
                                      backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: nom)
                window.contentView = e.scrollView
                defer { window.contentView = nil }
                e.scrollView.frame = NSRect(x: 0, y: 0, width: 640, height: 320)
                e.scrollView.layoutSubtreeIfNeeded()
                let lm = try #require(e.textView.textLayoutManager)
                lm.ensureLayout(for: lm.documentRange)
                lm.textViewportLayoutController.layoutViewport()
                #expect(!window.isVisible)
                let label = try #require(c.label)
                let v = e.scrollView
                // En bas à droite, à sa taille (texte entier, pas tronqué).
                let bas = v.isFlipped ? v.bounds.maxY - label.frame.maxY : label.frame.minY - v.bounds.minY
                #expect(abs(v.bounds.maxX - label.frame.maxX - 18) < 1 && abs(bas - 8) < 1, "en bas à droite : \(label.frame)")
                #expect(label.frame.width >= label.intrinsicContentSize.width, "texte entier")
                // La fenêtre s'agrandit : l'étiquette reste dans le coin.
                e.scrollView.frame = NSRect(x: 0, y: 0, width: 700, height: 360)
                #expect(abs(v.bounds.maxX - label.frame.maxX - 18) < 1, "suit la largeur : \(label.frame)")
                e.scrollView.frame = NSRect(x: 0, y: 0, width: 640, height: 320)
                let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
                v.effectiveAppearance.performAsCurrentDrawingAppearance { v.cacheDisplay(in: v.bounds, to: rep) }
                // De l'encre (texte gris) dans le cadre de l'étiquette.
                let echelle = CGFloat(rep.pixelsWide) / v.bounds.width
                let cadre = v.convert(label.bounds, from: label)
                let yHaut = v.isFlipped ? cadre.minY : v.bounds.height - cadre.maxY
                let fond = rep.colorAt(x: Int((cadre.minX + 1) * echelle), y: Int((yHaut + 1) * echelle))
                var encre = 0
                for x in stride(from: Int(cadre.minX * echelle), to: Int(cadre.maxX * echelle), by: 1) {
                    for y in stride(from: Int(yHaut * echelle), to: Int((yHaut + cadre.height) * echelle), by: 1) {
                        guard let p = rep.colorAt(x: x, y: y), let f = fond else { continue }
                        if abs(p.brightnessComponent - f.brightnessComponent) > 0.2 { encre += 1 }
                    }
                }
                #expect(encre > 20, "texte visible dans l'étiquette (\(fichier), sélection : \(selection))")
                if ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS"] == "1" {
                    try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
                    let png = try #require(rep.representation(using: .png, properties: [:]))
                    try png.write(to: dossier.appendingPathComponent("nombre-de-mots-\(fichier)\(selection ? "-selection" : "").png"))
                }
            }
        }
    }
}
