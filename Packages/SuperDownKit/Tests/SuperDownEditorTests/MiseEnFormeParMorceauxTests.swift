import AppKit
import Testing
@testable import SuperDownCore
@testable import SuperDownEditor

/// La mise en forme par morceaux (ENR-10, décision Q111) : la partie visible d'abord, le reste en arrière-plan. Le
/// résultat doit être celui de la mise en forme d'un seul coup, caractère par caractère, et le rendu le même.
@MainActor @Suite(.serialized) struct MiseEnFormeParMorceauxTests {
    static let blocs: [String] = [
        "# Titre un",
        "## Titre deux avec **gras** et `code`",
        "Un paragraphe avec du **gras**, de l'*italique*, du ~~barré~~, un [lien](https://example.com) et du `code`.",
        "Paragraphe\nsur deux lignes avec _emphase_ et \\*étoile échappée\\*.",
        "- un\n- deux\n  - trois\n    - quatre",
        "- [ ] à faire\n- [x] fait **gras**",
        "1. premier\n2. second",
        "> Une citation\n> sur deux lignes avec **gras**",
        "| a | b | c |\n|---|:-:|--:|\n| 1 | **2** | 3 |\n| x<br>y | `|` | long texte de cellule |\n| 4 | 5 | 6 |\n| 7 | 8 | 9 |",
        "```swift\nlet x = 1\n\n// commentaire\nfunc f() -> Int { 42 }\nlet s = \"chaîne\"\n```",
        "```\nsans langage\nligne deux\n```",
        "***",
        "<div>\nbloc HTML\n</div>",
        "![image](images/absente.png)",
        "Texte avec ![petite](a.png) image et un [[Lien wiki]].",
        "Une équation $E = mc^2$ dans la phrase.",
        "Émojis 😀 et accents àéîõü avant **gras 🎉**.",
        "Paragraphe simple.",
        "Du **gras sur\ndeux lignes** et un [lien sur\ndeux lignes](https://example.com).",
        "<details>\n<summary>Repliable</summary>\n\nCorps du repliable **gras**\n</details>",
    ]

    struct Graine: RandomNumberGenerator {
        var state: UInt64
        /// SplitMix64 : les 64 bits sont bons (`Int.random(in:using:)` se sert des bits du haut).
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    static func document(graine: UInt64, blocs n: Int) -> String {
        var g = Graine(state: graine)
        var out = graine % 3 == 0 ? "---\ntitre: Essai\n---\n\n" : ""
        for _ in 0..<n {
            out += blocs[Int.random(in: 0..<blocs.count, using: &g)]
            out += ["\n\n", "\n", "\n\n\n"][Int.random(in: 0..<3, using: &g)]
        }
        return out
    }

    /// Mise en forme d'un seul coup (le chemin d'avant).
    static func dUnSeulCoup(_ texte: String, theme: EditorTheme = EditorTheme()) -> EditorController {
        let e = EditorController(text: "")
        e.styleTuning.lazyThreshold = .max
        e.theme = theme
        e.replaceAll(with: texte)
        #expect(!e.isStylingPending)
        return e
    }

    /// Par morceaux de `morceau` lignes, la partie visible réduite à quelques lignes : presque tout attend.
    static func parMorceaux(_ texte: String, morceau: Int, theme: EditorTheme = EditorTheme()) -> EditorController {
        let e = EditorController(text: "")
        e.styleTuning = StyleTuning(lazyThreshold: 5, chunkLines: morceau, visibleBefore: 2, visibleAfter: 6)
        e.theme = theme
        e.replaceAll(with: texte)
        return e
    }

    /// Deux valeurs d'attribut égales pour le rendu (une décoration se compare par son contenu, la grille d'un
    /// tableau par ses colonnes).
    static func egales(_ a: Any, _ b: Any) -> Bool {
        if let x = a as? BlockDecoration, let y = b as? BlockDecoration {
            guard x.style == y.style, x.textStart == y.textStart, x.blockStart == y.blockStart, x.quoteStart == y.quoteStart,
                  x.markerFont == y.markerFont, x.emptyContent == y.emptyContent, x.equation == y.equation,
                  (x.image == nil) == (y.image == nil) else { return false }
            if let i = x.image, let j = y.image, i.size != j.size || i.state != j.state || i.name != j.name { return false }
            switch (x.table, y.table) {
            case (nil, nil): return true
            case let (s?, t?):
                return s.columns == t.columns && s.grid.offset == t.grid.offset && s.header == t.header
                    && s.first == t.first && s.last == t.last && s.top == t.top && s.below == t.below
            default: return false
            }
        }
        if let x = a as? NSObject, let y = b as? NSObject, !(x is BlockDecoration) { return x.isEqual(y) }
        return String(describing: a) == String(describing: b)
    }

    /// La première position dont les attributs diffèrent (`nil` : tout est égal).
    static func difference(_ a: NSTextStorage, _ b: NSTextStorage) -> String? {
        guard a.string == b.string else { return "textes différents" }
        var i = 0
        while i < a.length {
            var ra = NSRange(), rb = NSRange()
            let x = a.attributes(at: i, effectiveRange: &ra)
            let y = b.attributes(at: i, effectiveRange: &rb)
            guard Set(x.keys) == Set(y.keys) else {
                return "position \(i) : clés \(x.keys.map(\.rawValue).sorted()) / \(y.keys.map(\.rawValue).sorted()) « \((a.string as NSString).substring(with: (a.string as NSString).lineRange(for: NSRange(location: i, length: 0)))) »"
            }
            for (k, v) in x where !egales(v, y[k]!) {
                return "position \(i) : \(k.rawValue) \(v) / \(y[k]!) « \((a.string as NSString).substring(with: (a.string as NSString).lineRange(for: NSRange(location: i, length: 0)))) »"
            }
            i = min(ra.upperBound, rb.upperBound)
        }
        return nil
    }

    // MARK: Attributs et rendu

    @Test(arguments: [1, 3, 7, 40])
    func memesAttributsQueDUnSeulCoup(_ morceau: Int) {
        for graine in UInt64(1)...10 {
            let t = Self.document(graine: graine, blocs: 50)
            let e = Self.parMorceaux(t, morceau: morceau)
            #expect(e.isStylingPending, "graine \(graine)")
            e.finishStyling()
            #expect(!e.isStylingPending)
            let ref = Self.dUnSeulCoup(t)
            #expect(Self.difference(e.storage, ref.storage) == nil, "graine \(graine), morceaux de \(morceau)")
        }
    }

    /// La partie déjà mise en forme (celle du début) est juste avant même que le reste ne soit fait.
    @Test func partieVisibleJusteTout() throws {
        let t = Self.document(graine: 5, blocs: 60)
        let e = Self.parMorceaux(t, morceau: 4)
        let ref = Self.dUnSeulCoup(t)
        let styled = IndexSet(integersIn: 0..<e.analysis.lines.count).subtracting(e.unstyledLines)
        let first = try #require(styled.rangeView.first)
        #expect(first.lowerBound == 0 && first.count >= 6)
        let end = e.analysis.lines.nextStarts[first.upperBound - 1]
        let a = e.storage.attributedSubstring(from: NSRange(location: 0, length: end))
        let b = ref.storage.attributedSubstring(from: NSRange(location: 0, length: end))
        #expect(Self.difference(NSTextStorage(attributedString: a), NSTextStorage(attributedString: b)) == nil)
    }

    /// Tout le document dessiné hors écran, page par page (TextKit 2 ne dessine que la partie visible) : une image
    /// PNG par page de 600 pt.
    static func rendu(_ e: EditorController) throws -> [Data] {
        e.finishStyling()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = e.scrollView
        defer { window.contentView = nil }
        e.scrollView.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        let lm = try #require(e.textView.textLayoutManager)
        lm.ensureLayout(for: lm.documentRange)
        e.textView.layoutSubtreeIfNeeded()
        var pages: [Data] = []
        var y: CGFloat = 0
        while y < e.textView.frame.height, pages.count < 60 {
            e.textView.scroll(NSPoint(x: 0, y: y))
            lm.textViewportLayoutController.layoutViewport()
            e.textView.layoutSubtreeIfNeeded()
            let r = e.textView.visibleRect
            let rep = try #require(e.textView.bitmapImageRepForCachingDisplay(in: r))
            e.textView.effectiveAppearance.performAsCurrentDrawingAppearance { e.textView.cacheDisplay(in: r, to: rep) }
            pages.append(try #require(rep.representation(using: .png, properties: [:])))
            y += 600
        }
        return pages
    }

    @Test func memeRendu() throws {
        for graine: UInt64 in [2, 9] {
            let t = Self.document(graine: graine, blocs: 40)
            let e = Self.parMorceaux(t, morceau: 3)
            let ref = Self.dUnSeulCoup(t)
            #expect(!e.analysis.tables.isEmpty, "le document a des tableaux")
            let a = try Self.rendu(e)
            let b = try Self.rendu(ref)
            #expect(a.count > 3, "plusieurs pages")
            #expect(a.count == b.count, "graine \(graine)")
            for (k, (x, y)) in zip(a, b).enumerated() where x != y {
                Issue.record("graine \(graine), page \(k) différente")
            }
        }
    }

    /// Les morceaux ne coupent jamais un tableau ni un bloc de code.
    @Test func morceauxAlignesSurLesBlocs() {
        let t = String(repeating: Self.blocs[8] + "\n\n" + Self.blocs[9] + "\n\nTexte.\n\n", count: 6)
        let e = Self.parMorceaux(t, morceau: 1)
        for table in e.analysis.tables {
            let r = table.startLine..<(table.endLine + 1)
            for l in r { #expect(e.alignedLines(l..<(l + 1)) == r, "ligne \(l)") }
        }
        let code = e.analysis.styles.indices.filter { e.analysis.styles[$0].kind == .code }
        let firstBlock = code.prefix { $0 - code[0] < 6 }
        #expect(e.alignedLines(firstBlock[2]..<(firstBlock[2] + 1)) == firstBlock.first!..<(firstBlock.last! + 1))
    }

    // MARK: Frappe pendant la mise en forme

    /// Des modifications partout (zone en forme, zone en attente, tableau à moitié en attente, lignes ajoutées et
    /// retirées), puis la fin de la mise en forme : comme les mêmes modifications d'un seul coup.
    @Test func modificationsPendantLaMiseEnForme() {
        let t = Self.document(graine: 4, blocs: 40) + Self.blocs[8] + "\n\n" + Self.document(graine: 6, blocs: 40)
        let e = Self.parMorceaux(t, morceau: 5)
        let ref = Self.dUnSeulCoup(t)
        // Chaque modification est calculée sur le texte du moment.
        let edits: [(EditorController) -> Edit] = [
            { _ in Edit([.init(NSRange(location: 3, length: 0), "mot ")], caret: 3) },
            { c in Edit([.init(NSRange(location: c.storage.length / 2, length: 0), "\n\n## Nouveau titre\n\n")], caret: c.storage.length / 2) },
            { c in
                let cell = c.analysis.tables[c.analysis.tables.count / 2].rows.last!.cells[0].content.location
                return Edit([.init(NSRange(location: cell, length: 0), "cellule")], caret: cell)
            },
            { c in Edit([.init(NSRange(location: c.storage.length - 40, length: 25), "")], caret: c.storage.length - 40) },
            { c in
                let l = c.analysis.lines.line(containing: c.storage.length / 3)
                let at = c.analysis.lines.starts[l]
                return Edit([.init(NSRange(location: at, length: 0), "| x | y |\n|---|---|\n| 1 | 2 |\n\n")], caret: at)
            },
        ]
        for edit in edits {
            let m = edit(ref)
            e.apply(m, scrollToCaret: false)
            ref.apply(m, scrollToCaret: false)
            #expect(e.text == ref.text)
        }
        #expect(e.isStylingPending)
        e.finishStyling()
        #expect(Self.difference(e.storage, ref.storage) == nil)
    }

    // MARK: Sauts et défilement

    /// Recherche ou saut : la sélection posée loin est mise en forme aussitôt, avant le reste.
    @Test func selectionLointaineMiseEnFormeAussitot() throws {
        let t = Self.document(graine: 8, blocs: 60) + "Cible lointaine **ici**.\n\n" + Self.document(graine: 15, blocs: 60)
        let e = Self.parMorceaux(t, morceau: 4)
        let ref = Self.dUnSeulCoup(t)
        let ns = t as NSString
        let target = ns.range(of: "Cible lointaine")
        try #require(target.location != NSNotFound)
        let line = e.analysis.lines.line(containing: target.location)
        #expect(e.unstyledLines.contains(line))
        e.textView.setSelectedRange(target)
        #expect(!e.unstyledLines.contains(line))
        let lineRange = NSRange(location: e.analysis.lines.starts[line], length: e.analysis.lines.nextStarts[line] - e.analysis.lines.starts[line])
        #expect(Self.difference(NSTextStorage(attributedString: e.storage.attributedSubstring(from: lineRange)),
                                NSTextStorage(attributedString: ref.storage.attributedSubstring(from: lineRange))) == nil)
        #expect(e.isStylingPending)
    }

    @Test func defilementVersUnePlageLointaine() throws {
        let t = Self.document(graine: 10, blocs: 60) + "# Titre lointain\n\n" + Self.document(graine: 16, blocs: 60)
        let e = Self.parMorceaux(t, morceau: 4)
        let ns = t as NSString
        let target = ns.range(of: "Titre lointain")
        try #require(target.location != NSNotFound)
        let line = e.analysis.lines.line(containing: target.location)
        #expect(e.unstyledLines.contains(line))
        e.textView.scrollRangeToVisible(target)
        #expect(!e.unstyledLines.contains(line))
    }

    /// La barre de défilement tirée jusqu'en bas : ce que TextKit met en page dans la partie visible est en forme.
    @Test func defilementJusquEnBas() throws {
        let t = Self.document(graine: 11, blocs: 200)
        let e = Self.parMorceaux(t, morceau: 4)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.contentView = e.scrollView
        e.scrollView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        e.textView.layoutSubtreeIfNeeded()
        let lm = try #require(e.textView.textLayoutManager)
        e.textView.scroll(NSPoint(x: 0, y: max(0, e.textView.frame.height - 600)))
        // La mise en forme faite au début de la mise en page l'invalide : TextKit la refait (l'app aussi, au passage
        // suivant), cette fois sur le texte en forme.
        lm.textViewportLayoutController.layoutViewport()
        if lm.textViewportLayoutController.viewportRange == nil { lm.textViewportLayoutController.layoutViewport() }
        let viewport = try #require(lm.textViewportLayoutController.viewportRange)
        let cs = try #require(lm.textContentManager)
        let start = cs.offset(from: cs.documentRange.location, to: viewport.location)
        let end = cs.offset(from: cs.documentRange.location, to: viewport.endLocation)
        #expect(start > (t as NSString).length / 2, "la partie visible est bien vers la fin")
        let lines = e.analysis.lines.line(containing: start)..<(e.analysis.lines.line(containing: max(start, end - 1)) + 1)
        #expect(!e.unstyledLines.intersects(integersIn: lines))
        // Mis en forme avant la mise en page, pas rattrapé après (sinon une image du texte brut pourrait s'afficher).
        #expect(e.lateViewportStylings == 0)
        // Les paragraphes mis en page sont ceux de la mise en forme d'un seul coup (faits après la mise en forme).
        let ref = Self.dUnSeulCoup(t)
        var differents = 0
        var vus = 0
        lm.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            let o = cs.offset(from: cs.documentRange.location, to: fragment.rangeInElement.location)
            if o >= end { return false }
            guard let p = fragment.textElement as? NSTextParagraph else { return true }
            vus += 1
            let r = NSRange(location: o, length: p.attributedString.length)
            if Self.difference(NSTextStorage(attributedString: p.attributedString),
                               NSTextStorage(attributedString: ref.storage.attributedSubstring(from: r))) != nil { differents += 1 }
            return true
        }
        #expect(vus > 10)
        #expect(differents == 0)
        window.contentView = nil
    }

    // MARK: Arrière-plan, thème, mode brut

    @Test func arrierePlanFinitTout() {
        let t = Self.document(graine: 12, blocs: 80)
        let e = Self.parMorceaux(t, morceau: 6)
        e.styleTuning.sliceBudget = 0
        #expect(e.isStylingPending)
        // Un tour fait un morceau et rend la main (la frappe passe entre deux tours).
        let avant = e.unstyledLines.count
        e.styleBackgroundSlice()
        #expect(e.unstyledLines.count < avant)
        #expect(e.isStylingPending)
        #expect(e.backgroundStylingScheduled, "le tour suivant est demandé")
        let limit = Date().addingTimeInterval(20)
        while e.isStylingPending, Date() < limit {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        #expect(!e.isStylingPending)
        #expect(Self.difference(e.storage, Self.dUnSeulCoup(t).storage) == nil)
    }

    @Test func changementDeThemeParMorceaux() {
        let t = Self.document(graine: 13, blocs: 60)
        let e = Self.parMorceaux(t, morceau: 5)
        e.finishStyling()
        var theme = EditorTheme()
        theme.fontSize = 19
        theme.font = .serif
        e.theme = theme
        #expect(e.isStylingPending)
        e.finishStyling()
        #expect(Self.difference(e.storage, Self.dUnSeulCoup(t, theme: theme).storage) == nil)
    }

    @Test func modeBrutPuisRetour() {
        let t = Self.document(graine: 14, blocs: 60)
        let e = Self.parMorceaux(t, morceau: 5)
        e.isRaw = true
        #expect(!e.isStylingPending)
        e.isRaw = false
        #expect(e.isStylingPending)
        e.finishStyling()
        #expect(Self.difference(e.storage, Self.dUnSeulCoup(t).storage) == nil)
    }

    /// Un petit document reste mis en forme d'un seul coup, comme avant (rien en attente).
    @Test func petitDocumentDUnSeulCoup() {
        let e = EditorController(text: Self.document(graine: 3, blocs: 30))
        #expect(!e.isStylingPending)
    }
}
