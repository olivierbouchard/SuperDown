import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Ce que la copie met dans le presse-papiers (issue #23) : du markdown, sans les lignes vides cachées qui
/// apparaîtraient en trop au début ou au milieu d'une liste collée ailleurs.
@MainActor @Suite struct CopieTexteEditeurTests {
    /// Copie la sélection et rend le texte, après avoir vérifié chaque type écrit.
    func copie(_ e: EditorController, _ range: NSRange, sourceLocation: SourceLocation = #_sourceLocation) -> String {
        e.textView.setSelectedRange(range)
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        pb.clearContents()
        #expect(e.textView.writeSelection(to: pb, types: e.textView.writablePasteboardTypes), sourceLocation: sourceLocation)
        let types = pb.types ?? []
        #expect(Set(types.map(\.rawValue)) == ["public.utf8-plain-text", "NSStringPboardType"], sourceLocation: sourceLocation)
        let textes = types.map { pb.string(forType: $0) ?? "<rien>" }
        #expect(Set(textes).count == 1, "les types disent la même chose : \(textes)", sourceLocation: sourceLocation)
        #expect(pb.pasteboardItems?.count == 1, sourceLocation: sourceLocation)
        return pb.string(forType: .string) ?? "<rien>"
    }

    func tout(_ e: EditorController, sourceLocation: SourceLocation = #_sourceLocation) -> String {
        copie(e, NSRange(location: 0, length: (e.text as NSString).length), sourceLocation: sourceLocation)
    }

    /// De `debut` (première occurrence) à la fin de `fin` (dernière occurrence).
    func de(_ debut: String, a fin: String, _ e: EditorController) -> NSRange {
        let s = e.text as NSString
        let a = s.range(of: debut).location
        return NSRange(location: a, length: s.range(of: fin, options: .backwards).upperBound - a)
    }

    @Test func listeSimpleAeree() {
        let fichier = "- un\n- deux\n\n- trois\n- quatre"
        let e = editeur(fichier)
        #expect(tout(e) == "- un\n- deux\n- trois\n- quatre")
        #expect(e.text == fichier, "copier ne touche pas au fichier")
    }

    @Test func tripleClicSurLePremierElement() {
        let e = editeur("intro\n\n- un\n- deux")
        e.textView.setSelectedRange(NSRange(location: 9, length: 0))
        e.textView.selectParagraph(nil)
        let r = e.textView.selectedRange()
        #expect(r.location == 6, "la sélection part de la ligne vide cachée")
        #expect(copie(e, r) == "- un\n")
    }

    @Test func listeEntiereDepuisLaLigneVideCachee() {
        let e = editeur("intro\n\n- un\n\n- deux")
        #expect(copie(e, NSRange(location: 6, length: (e.text as NSString).length - 6)) == "- un\n- deux")
    }

    @Test func depuisLaFinDeLaLigneDAvant() {
        let e = editeur("intro\n\n- un\n- deux")
        // Le saut de ligne qu'on voit reste, la ligne vide cachée part.
        #expect(copie(e, NSRange(location: 5, length: (e.text as NSString).length - 5)) == "\n- un\n- deux")
    }

    @Test func listeImbriquee() {
        let e = editeur("- a\n\n  - a1\n\n  - a2\n\n- b\n\n  1. b1\n\n- c")
        #expect(tout(e) == "- a\n  - a1\n  - a2\n- b\n  1. b1\n- c")
    }

    @Test func casesACocher() {
        let e = editeur("- [ ] à faire\n\n- [x] fait\n\n  - [ ] dessous\n\n- [ ] fin")
        #expect(tout(e) == "- [ ] à faire\n- [x] fait\n  - [ ] dessous\n- [ ] fin")
    }

    @Test func listeNumerotee() {
        let e = editeur("1. un\n\n2. deux\n\n   \n3. trois")
        #expect(tout(e) == "1. un\n2. deux\n   \n3. trois", "deux lignes vides : la visible reste, avec ses espaces")
    }

    @Test func selectionPartielle() {
        let e = editeur("- premier\n\n- deuxième\n\n- troisième")
        #expect(copie(e, de("mier", a: "troi", e)) == "mier\n- deuxième\n- troi")
        // Finit au début de l'élément suivant : la sélection prend son symbole caché, sans ligne vide.
        #expect(copie(e, NSRange(location: 2, length: 9)) == "premier\n- ")
    }

    @Test func ligneVideVisibleGardee() {
        let e = editeur("- a\n\n\n- b")
        #expect(tout(e) == "- a\n\n- b")
    }

    @Test func lesAutresLignesVidesRestent() {
        for source in [
            "un\n\ndeux",
            "# Titre\n\n- a\n- b\n\nfin",
            "- a\n\n  suite de a\n- b",
            "- a\n\n  ```\n  x\n\n\n  y\n  ```\n- b",
            "```\n- a\n\n- b\n```",
            "- a\n\n> citation",
            "> - a\n>\n> - b",
        ] {
            #expect(tout(editeur(source)) == source)
        }
    }

    @Test func apresUnBlocDansUnElement() {
        let e = editeur("- a\n\n  ```\n  x\n  ```\n\n- b\n\n  suite\n\n- c")
        #expect(tout(e) == "- a\n\n  ```\n  x\n  ```\n- b\n\n  suite\n- c")
    }

    @Test func finsDeLigneWindows() {
        let e = editeur("intro\r\n\r\n- a\r\n\r\n- b")
        #expect(tout(e) == "intro\r\n\r\n- a\r\n- b")
        #expect(copie(e, NSRange(location: 7, length: (e.text as NSString).length - 7)) == "- a\r\n- b")
    }

    @Test func rienQueDuVide() {
        let e = editeur("un\n\ndeux")
        #expect(copie(e, NSRange(location: 3, length: 1)) == "\n")
    }

    @Test func modeBrutCopieExactement() {
        let source = "intro\n\n- a\n\n- b"
        let e = editeur(source)
        e.isRaw = true
        #expect(copie(e, NSRange(location: 6, length: (source as NSString).length - 6)) == "\n- a\n\n- b")
    }
}
