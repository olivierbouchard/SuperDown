import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Une fenêtre jamais affichée qui se dit active : AppKit y pose son vrai curseur (`NSTextInsertionIndicator`).
private final class FenetreActive: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

nonisolated private let tableauEtTrait = """
| a | b |
|---|---|
| c | d |

texte ici

# Titre

---

| e | f |
|---|---|
| g | h |

fin
"""

/// Issue Gitea #22 : le curseur d'une ligne sans texte doit avoir la hauteur de celui d'une ligne écrite du même genre.
@MainActor @Suite(.serialized) struct HauteurDuCurseurEditeurTests {
    private func ouvrir(_ texte: String, kind: DocumentKind = .markdown, theme: EditorTheme = EditorTheme())
        -> (EditorController, NSWindow) {
        _ = NSApplication.shared
        let e = EditorController(text: texte, kind: kind)
        e.theme = theme
        let w = FenetreActive(contentRect: NSRect(x: 0, y: 0, width: 800, height: 900), styleMask: [.titled],
                              backing: .buffered, defer: false)
        w.contentView = e.scrollView
        w.makeFirstResponder(e.textView)
        return (e, w)
    }

    /// La hauteur du curseur posé à `position` (qui doit y rester).
    private func hauteur(_ e: EditorController, _ position: Int) throws -> CGFloat {
        try curseur(e, position).height
    }

    /// Le rectangle du curseur posé à `position` (qui doit y rester).
    private func curseur(_ e: EditorController, _ position: Int) throws -> NSRect {
        e.textView.setSelectedRange(NSRange(location: position, length: 0))
        try #require(e.textView.selectedRange() == NSRange(location: position, length: 0))
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        e.textView.updateInsertionPointStateAndRestartTimer(true)
        return try indicateur(e).frame
    }

    private func indicateur(_ e: EditorController) throws -> NSView {
        try #require(e.textView.subviews.first { $0 is NSTextInsertionIndicator })
    }

    /// La ligne de texte qui porte `position` : son cadre et sa ligne de base, dans la zone de texte.
    private func ligne(_ e: EditorController, _ position: Int) throws -> (cadre: NSRect, base: CGFloat) {
        let lm = try #require(e.textView.textLayoutManager)
        let cs = try #require(lm.textContentManager as? NSTextContentStorage)
        let l = try #require(cs.location(cs.documentRange.location, offsetBy: position))
        let f = try #require(lm.textLayoutFragment(for: l))
        let t = try #require(f.textLineFragments.first)
        let cadre = t.typographicBounds.offsetBy(dx: f.layoutFragmentFrame.minX,
                                                 dy: f.layoutFragmentFrame.minY + e.textView.textContainerOrigin.y)
        return (cadre, cadre.minY + t.glyphOrigin.y)
    }

    private func apres(_ repere: String, dans texte: String) -> Int { (texte as NSString).range(of: repere).upperBound }

    /// La hauteur du curseur après la première apparition de `repere` (au début du texte sans repère).
    private func hauteur(_ texte: String, apres repere: String?, kind: DocumentKind = .markdown,
                         theme: EditorTheme = EditorTheme()) throws -> CGFloat {
        let (e, w) = ouvrir(texte, kind: kind, theme: theme)
        defer { _ = w }
        let r = repere.map { (texte as NSString).range(of: $0) }
        return try hauteur(e, r.map(\.upperBound) ?? 0)
    }

    nonisolated struct Cas: Sendable, CustomTestStringConvertible {
        let nom: String
        /// Le document avec la ligne sans texte, et ce qui précède le curseur (`nil` : curseur au début).
        let vide: String
        let curseurVide: String?
        /// Le document avec la même ligne écrite, et ce qui précède le curseur.
        let ecrit: String
        let curseurEcrit: String
        var testDescription: String { nom }
        init(_ nom: String, _ vide: String, _ curseurVide: String?, _ ecrit: String, _ curseurEcrit: String) {
            self.nom = nom; self.vide = vide; self.curseurVide = curseurVide; self.ecrit = ecrit; self.curseurEcrit = curseurEcrit
        }
    }

    nonisolated static let cas: [Cas] = [
        Cas("document vide", "", nil, "abc", "ab"),
        Cas("dernière ligne vide", "abc\n\n", "abc\n\n", "abc\n\ndef", "de"),
        Cas("dernière ligne vide après un titre", "# a\n\n", "# a\n\n", "# a\n\ndef", "de"),
        Cas("dernière ligne vide, CRLF", "abc\r\n\r\n", "abc\r\n\r\n", "abc\r\n\r\ndef", "de"),
        Cas("seule ligne vide", "\n", "\n", "abc", "ab"),
        Cas("ligne vide au milieu", "a\n\n\n\nb", "a\n\n", "a\n\ncc\n\nb", "c"),
        Cas("puce", "- ", "- ", "- abc", "- ab"),
        Cas("puce en fin de fichier", "- a\n- \n", "- a\n- ", "- a\n- bc\n", "b"),
        Cas("numéro", "1. ", "1. ", "1. abc", "1. ab"),
        Cas("case à cocher", "- [ ] ", "- [ ] ", "- [ ] abc", "ab"),
        Cas("citation", "> ", "> ", "> abc", "ab"),
        Cas("titre 1", "# ", "# ", "# abc", "ab"),
        Cas("titre 2", "## ", "## ", "## abc", "ab"),
        Cas("titre 3", "### ", "### ", "### abc", "ab"),
        Cas("titre 4", "#### ", "#### ", "#### abc", "ab"),
        Cas("encadré", "> [!note]\n> \n", "[!note]\n> ", "> [!note]\n> abc\n", "ab"),
        Cas("bloc de code", "```\n\n```", "```\n", "```\nabc\n```", "ab"),
        Cas("note de bas de page", "a[^1]\n\n[^1]: ", "[^1]: ", "a[^1]\n\n[^1]: xyz", "xy"),
        Cas("cellule seule en fin de fichier", "| a |\n|---|\n|   |\n", "|---|\n| ", "| a |\n|---|\n| bc |\n", "| b"),
    ]

    @Test(arguments: cas)
    func ligneSansTexte(_ c: Cas) throws {
        let reference = try hauteur(c.ecrit, apres: c.curseurEcrit)
        let vide = try hauteur(c.vide, apres: c.curseurVide)
        #expect(reference > 15)
        #expect(abs(vide - reference) < 0.01, "vide \(vide), écrit \(reference)")
    }

    @Test(arguments: [EditorFont.default, .serif, .mono], [CGFloat(13), 16, 20])
    func policesEtTailles(police: EditorFont, taille: CGFloat) throws {
        let theme = EditorTheme(fontSize: taille, font: police)
        for c in Self.cas where ["document vide", "dernière ligne vide", "puce", "titre 1", "bloc de code"].contains(c.nom) {
            let reference = try hauteur(c.ecrit, apres: c.curseurEcrit, theme: theme)
            let vide = try hauteur(c.vide, apres: c.curseurVide, theme: theme)
            #expect(abs(vide - reference) < 0.01, "\(c.nom) : vide \(vide), écrit \(reference)")
        }
    }

    /// Au début d'une ligne écrite, devant des symboles cachés : la même hauteur qu'au milieu.
    @Test(arguments: [("abc def", "abc "), ("# abc def", "abc "), ("- abc def", "abc "), ("> abc def", "abc "),
                      ("- [ ] abc def", "abc "), ("**abc** def", "def")])
    func debutDeLigneEcrite(texte: String, repere: String) throws {
        let (e, w) = ouvrir(texte)
        let debut = e.analysis.hidden.snap(NSRange(location: 0, length: 0)).location
        #expect(try hauteur(e, debut) == hauteur(e, (texte as NSString).range(of: repere).upperBound))
        _ = w
    }

    @Test(arguments: [DocumentKind.plainText, .code(.swift)])
    func fichierQuiNestPasDuMarkdown(kind: DocumentKind) throws {
        let reference = try hauteur("abc", apres: "ab", kind: kind)
        #expect(try abs(hauteur("", apres: nil, kind: kind) - reference) < 0.01)
        #expect(try abs(hauteur("abc\n", apres: "abc\n", kind: kind) - reference) < 0.01)
    }

    @Test func modeBrut() throws {
        let (e, w) = ouvrir("abc\n")
        e.isRaw = true
        let reference = try hauteur(e, 1)
        #expect(try abs(hauteur(e, 4) - reference) < 0.01)
        e.isRaw = false
        let miseEnForme = try hauteur(e, 1)
        #expect(miseEnForme != reference)
        _ = w
    }

    @Test(arguments: ["", "a\n\n"])
    func changementDeTaillePageOuverte(texte: String) throws {
        let (e, w) = ouvrir(texte)
        let fin = e.storage.length
        let avant = try hauteur(e, fin)
        e.theme = EditorTheme(fontSize: 24)
        let reference = try hauteur("abc", apres: "ab", theme: EditorTheme(fontSize: 24))
        #expect(avant < reference)
        #expect(try abs(hauteur(e, fin) - reference) < 0.01)
        _ = w
    }

    /// Écrire, aller à la ligne, tout effacer, annuler : la ligne vide garde la hauteur du texte.
    @Test func pendantLaFrappe() throws {
        let reference = try hauteur("abc", apres: "ab")
        let (e, w) = ouvrir("# Titre")
        let rien = NSRange(location: NSNotFound, length: 0)
        e.textView.setSelectedRange(NSRange(location: 0, length: e.storage.length))
        e.textView.deleteBackward(nil)
        e.textView.setSelectedRange(NSRange(location: 0, length: e.storage.length))
        e.textView.insertText("", replacementRange: rien)
        try #require(e.storage.length == 0)
        #expect(try abs(hauteur(e, 0) - reference) < 0.01)
        e.textView.insertText("abc", replacementRange: rien)
        #expect(try abs(hauteur(e, 3) - reference) < 0.01)
        e.textView.insertNewline(nil)
        #expect(try abs(hauteur(e, e.textView.selectedRange().location) - reference) < 0.01)
        e.textView.insertNewline(nil)
        #expect(try abs(hauteur(e, e.textView.selectedRange().location) - reference) < 0.01)
        e.textView.deleteBackward(nil)
        e.textView.deleteBackward(nil)
        e.textView.deleteBackward(nil)
        e.textView.deleteBackward(nil)
        e.textView.deleteBackward(nil)
        e.textView.deleteBackward(nil)
        #expect(try abs(hauteur(e, e.textView.selectedRange().location) - reference) < 0.01)
        _ = w
    }

    // MARK: En-tête de tableau et trait (marge dans la ligne)

    @Test(arguments: [EditorFont.default, .serif, .mono], [CGFloat(13), 16, 20])
    func enTeteDeTableau(police: EditorFont, taille: CGFloat) throws {
        let theme = EditorTheme(fontSize: taille, font: police)
        let t = tableauEtTrait
        let (e, w) = ouvrir(t, theme: theme)
        let corps = apres("| c", dans: t), reference = try curseur(e, corps)
        #expect(try abs(reference.height - hauteur(t, apres: "texte", theme: theme)) < 0.01)
        let ecart = try ligne(e, corps).base - reference.minY
        // Début et fin de chaque cellule des deux en-têtes (le premier en tête de page).
        for position in [2, apres("| a", dans: t), apres("| a | ", dans: t), apres("| e", dans: t)] {
            let c = try curseur(e, position)
            #expect(abs(c.height - reference.height) < 0.01, "en \(position) : \(c.height), corps \(reference.height)")
            // Posé sur le texte comme dans le corps : même distance à la ligne de base.
            #expect(try abs(ligne(e, position).base - c.minY - ecart) < 0.01, "en \(position)")
        }
        _ = w
    }

    @Test(arguments: [EditorFont.default, .serif, .mono], [CGFloat(13), 16, 20])
    func trait(police: EditorFont, taille: CGFloat) throws {
        let theme = EditorTheme(fontSize: taille, font: police)
        for t in [tableauEtTrait, "---\n\nfin", "> ---\n\nfin"] {
            let (e, w) = ouvrir(t, theme: theme)
            let position = t == tableauEtTrait ? apres("# Titre\n\n---", dans: t) : apres("---", dans: t)
            let c = try curseur(e, position)
            #expect(try abs(c.height - hauteur("abc", apres: "ab", theme: theme)) < 0.01, "\(t.prefix(8)) : \(c.height)")
            // Au milieu de la ligne du trait.
            #expect(try abs(c.midY - ligne(e, position).cadre.midY) < 0.01)
            _ = w
        }
    }

    /// AppKit repose son curseur à chaque mise en page, et en venant d'une ligne plus haute (titre) : il reste ajusté,
    /// et les autres lignes gardent le leur.
    @Test func resteAjuste() throws {
        let t = tableauEtTrait
        let (e, w) = ouvrir(t)
        let enTete = apres("| e", dans: t), titre = apres("# Ti", dans: t), trait = apres("# Titre\n\n---", dans: t)
        let corps = apres("| c", dans: t)
        let attendus = try [enTete, titre, trait, corps].map { p -> NSRect in
            let (neuf, f) = ouvrir(t)
            defer { _ = f }
            return try curseur(neuf, p)
        }
        #expect(attendus[1].height > 35)
        #expect(attendus[0].height == attendus[3].height && attendus[2].height == attendus[3].height)
        for (p, k) in [(titre, 1), (enTete, 0), (trait, 2), (titre, 1), (trait, 2), (enTete, 0), (corps, 3), (enTete, 0)] {
            #expect(try curseur(e, p) == attendus[k], "en \(p)")
        }
        // Mise en page et dessin, puis une autre largeur : AppKit replace le curseur.
        e.textView.needsLayout = true
        w.displayIfNeeded()
        #expect(try indicateur(e).frame == attendus[0])
        w.setContentSize(NSSize(width: 700, height: 900))
        w.displayIfNeeded()
        #expect(try indicateur(e).frame.height == attendus[0].height)
        #expect(try abs(indicateur(e).frame.minY - attendus[0].minY) < 0.01)
        // Une frappe dans la cellule.
        e.textView.insertText("z", replacementRange: NSRange(location: NSNotFound, length: 0))
        w.displayIfNeeded()
        #expect(try indicateur(e).frame.height == attendus[0].height)
        #expect(try abs(indicateur(e).frame.minY - attendus[0].minY) < 0.01)
        _ = w
    }

    /// Page ouverte sur un tableau, ou la zone de texte reprise après un autre champ : le curseur est ajusté sans qu'on
    /// le déplace.
    @Test func ajusteDesLOuvertureEtAuRetour() throws {
        let (e, w) = ouvrir(tableauEtTrait)
        w.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        #expect(try abs(indicateur(e).frame.height - 21.6) < 0.01)
        w.makeFirstResponder(nil)
        w.displayIfNeeded()
        w.makeFirstResponder(e.textView)
        w.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        #expect(try abs(indicateur(e).frame.height - 21.6) < 0.01)
        _ = w
    }

    /// Seul le rectangle de la ligne entière est ramené au texte : un curseur posé ailleurs n'est pas déplacé.
    @Test(arguments: ["| e", "# Titre\n\n---"])
    func curseurPoseAilleursLaisse(repere: String) throws {
        let (e, w) = ouvrir(tableauEtTrait)
        let position = apres(repere, dans: tableauEtTrait)
        _ = try curseur(e, position)
        let entiere = try ligne(e, position).cadre
        // Ailleurs avec la hauteur de la ligne, et à sa place avec une autre hauteur.
        for rect in [NSRect(x: 60, y: entiere.minY + 40, width: 0, height: entiere.height),
                     NSRect(x: 60, y: entiere.minY, width: 0, height: entiere.height - 3)] {
            try indicateur(e).frame = rect
            #expect(try indicateur(e).frame == rect)
        }
        _ = w
    }

    /// Replacer le curseur ne relance pas la mise en page : au repos, il ne bouge plus.
    @Test(arguments: ["| a", "# Titre\n\n---"])
    func immobileAuRepos(repere: String) throws {
        let (e, w) = ouvrir(tableauEtTrait)
        _ = try curseur(e, apres(repere, dans: tableauEtTrait))
        for _ in 0..<3 { w.displayIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        let vue = try indicateur(e)
        vue.postsFrameChangedNotifications = true
        let compte = Compte()
        let jeton = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: vue, queue: nil) { _ in
            compte.n += 1
        }
        defer { NotificationCenter.default.removeObserver(jeton) }
        for _ in 0..<6 { w.displayIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        #expect(compte.n == 0)
        _ = w
    }

    /// Le curseur seul change : chaque ligne des tableaux, du trait et du texte garde sa place et sa hauteur (valeurs
    /// relevées sur la 0.8.39), curseur passé partout.
    @Test func miseEnPageInchangee() throws {
        let t = tableauEtTrait
        let (e, w) = ouvrir(t)
        func releve() throws -> [String] {
            let lm = try #require(e.textView.textLayoutManager)
            var r: [String] = []
            lm.enumerateTextLayoutFragments(from: lm.documentRange.location, options: [.ensuresLayout]) { f in
                let c = f.layoutFragmentFrame
                let l = f.textLineFragments.first?.typographicBounds ?? .zero
                r.append(String(format: "%.1f %.1f / %.1f %.1f", c.minY, c.height, l.minY, l.height))
                return true
            }
            return r
        }
        let avant = try releve()
        #expect(avant == [
            "0.0 35.0 / 0.0 29.0", "35.0 0.0 / 0.0 0.0", "35.0 41.6 / 6.0 21.6", "76.6 0.0 / 0.0 0.0",
            "76.6 27.6 / 6.0 21.6", "104.2 0.0 / 0.0 0.0", "104.2 60.5 / 22.0 38.5", "164.7 0.0 / 0.0 0.0",
            "164.7 29.6 / 4.0 25.6", "194.3 0.0 / 0.0 0.0", "194.3 43.0 / 8.0 29.0", "237.3 0.0 / 0.0 0.0",
            "237.4 41.6 / 6.0 21.6", "279.0 0.0 / 0.0 0.0", "279.0 27.6 / 6.0 21.6",
        ])
        for repere in ["| a", "| c", "texte", "# Ti", "# Titre\n\n---", "| e", "| g", "fin"] {
            _ = try curseur(e, apres(repere, dans: t))
            w.displayIfNeeded()
        }
        #expect(try releve() == avant)
        _ = w
    }
}

private final class Compte: @unchecked Sendable { var n = 0 }
