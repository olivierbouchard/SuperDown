import Foundation
import Testing
@testable import SuperDownCore

/// L'en-tête YAML de la page (décision Q47) : `icon:` et `cover:` lus et écrits, tous les autres champs gardés
/// octet pour octet ; l'en-tête n'est jamais affiché en mode Notion.
@Suite struct EnTetePageLireTests {
    @Test func lireIconEtCover() {
        let s = "---\ntitle: A\nicon: 😀\ncover: Page/photo.png\n---\n\n# Titre"
        #expect(PageHeader.value(.icon, in: s) == "😀")
        #expect(PageHeader.value(.cover, in: s) == "Page/photo.png")
    }

    @Test func guillemetsAcceptes() {
        #expect(PageHeader.value(.icon, in: "---\nicon: \"😀\"\n---\n") == "😀")
        #expect(PageHeader.value(.icon, in: "---\nicon: '😀'\n---\n") == "😀")
        #expect(PageHeader.value(.cover, in: "---\ncover: \"Page/a \\\"b\\\".png\"\n---\n") == "Page/a \"b\".png")
        #expect(PageHeader.value(.cover, in: "---\ncover: 'Page/l''un.png'\n---\n") == "Page/l'un.png")
    }

    @Test func commentaireApresLaValeurEtEspaces() {
        #expect(PageHeader.value(.icon, in: "---\nicon:    😀   # mon emoji\n---\n") == "😀")
        #expect(PageHeader.value(.cover, in: "---\ncover: Page/a#1.png\n---\n") == "Page/a#1.png")
        #expect(PageHeader.value(.cover, in: "---\ncover: Page/mon image.png\n---\n") == "Page/mon image.png")
    }

    @Test func absentVideOuHorsEnTete() {
        #expect(PageHeader.value(.icon, in: "# Titre\n\nicon: 😀") == nil, "sans en-tête")
        #expect(PageHeader.value(.icon, in: "---\ntitle: A\n---\n\nicon: 😀") == nil, "dans le corps, pas dans l'en-tête")
        #expect(PageHeader.value(.icon, in: "---\nicon:\n---\n") == nil, "champ vide")
        #expect(PageHeader.value(.icon, in: "---\niconic: 😀\n  icon: 😀\n---\n") == nil, "autre clé, ligne en retrait")
        #expect(PageHeader.value(.icon, in: "---\nicon:😀\n---\n") == nil, "sans espace après les deux-points, ce n'est pas un champ")
        #expect(PageHeader.value(.icon, in: "---\nicon: 😀\n") == nil, "en-tête jamais fermé")
    }

    @Test func clotureAvecTroisPointsEtFinsDeLigneWindows() {
        #expect(PageHeader.value(.icon, in: "---\nicon: 😀\n...\ntexte") == "😀")
        #expect(PageHeader.value(.cover, in: "---\r\ncover: Page/a.png\r\n---\r\ntexte") == "Page/a.png")
        #expect(PageHeader.value(.icon, in: "---\n---") == nil)
    }

    @Test func champsQuiNeSontPasSimples() {
        #expect(PageHeader.value(.cover, in: "---\ncover:\n  url: a.png\n---\n") == nil)
        #expect(PageHeader.value(.cover, in: "---\ncover: |\n  a.png\n---\n") == nil)
        #expect(PageHeader.value(.icon, in: "---\nicon: [a, b]\n---\n") == nil)
    }

    @Test func lesDeuxValeursDeLEnTete() {
        let v = PageHeader.values(inHeader: "---\nicon: 😀\ncover: a.png\n---\n")
        #expect(v.icon == "😀" && v.cover == "a.png")
    }
}

@Suite struct EnTetePageEcrireTests {
    private func set(_ key: PageHeader.Key, _ value: String, _ text: String) -> String? {
        PageHeader.setting(key, to: value, in: text)?.applied(to: text)
    }

    private func remove(_ key: PageHeader.Key, _ text: String) -> String? {
        PageHeader.removing(key, in: text)?.applied(to: text)
    }

    @Test func remplacerSeuleLaLigneConcernee() {
        let s = "---\ntitle: A\nicon: 🙂\ncover: b.png\ntags: [x, y]\n---\n\n# T"
        #expect(set(.icon, "😀", s) == "---\ntitle: A\nicon: 😀\ncover: b.png\ntags: [x, y]\n---\n\n# T")
        #expect(set(.cover, "Page/c.png", s) == "---\ntitle: A\nicon: 🙂\ncover: Page/c.png\ntags: [x, y]\n---\n\n# T")
    }

    @Test func remplacerGardeLaCleLesEspacesEtLeCommentaire() {
        #expect(set(.icon, "😀", "---\nicon:    🙂   # mon emoji\n---\n") == "---\nicon:    😀   # mon emoji\n---\n")
        #expect(set(.icon, "😀", "---\nicon: \"🙂\"\n---\n") == "---\nicon: 😀\n---\n")
        #expect(set(.icon, "😀", "---\nicon:\n---\n") == "---\nicon: 😀\n---\n")
        #expect(set(.icon, "😀", "---\nicon: # rien\n---\n") == "---\nicon: 😀 # rien\n---\n")
    }

    @Test func memeValeurNeChangeRien() {
        #expect(PageHeader.setting(.icon, to: "😀", in: "---\nicon: 😀\n---\n") == nil)
        #expect(PageHeader.setting(.icon, to: "😀", in: "---\nicon: \"😀\"\n---\n") == nil)
    }

    @Test func ajouterUnChampAvantLaCloture() {
        let s = "---\ntitle: A\n# note\n---\n\n# T"
        #expect(set(.icon, "😀", s) == "---\ntitle: A\n# note\nicon: 😀\n---\n\n# T")
        #expect(set(.icon, "😀", "---\ntitle: A\n...\ntexte") == "---\ntitle: A\nicon: 😀\n...\ntexte")
    }

    @Test func ajouterGardeLesFinsDeLigneWindows() {
        #expect(set(.icon, "😀", "---\r\ntitle: A\r\n---\r\ntexte\r\n") == "---\r\ntitle: A\r\nicon: 😀\r\n---\r\ntexte\r\n")
        #expect(set(.cover, "a.png", "---\r\nicon: 😀\r\n---\r\n") == "---\r\nicon: 😀\r\ncover: a.png\r\n---\r\n")
    }

    @Test func enTeteVide() {
        #expect(set(.icon, "😀", "---\n---\n\n# T") == "---\nicon: 😀\n---\n\n# T")
        #expect(set(.icon, "😀", "---\n---") == "---\nicon: 😀\n---")
        #expect(set(.icon, "😀", "---\r\n---\r\ntexte") == "---\r\nicon: 😀\r\n---\r\ntexte")
    }

    @Test func creerUnEnTeteMinimalEnTeteDeFichier() {
        #expect(set(.icon, "😀", "# Titre\n\nTexte") == "---\nicon: 😀\n---\n# Titre\n\nTexte")
        #expect(set(.icon, "😀", "") == "---\nicon: 😀\n---\n")
        #expect(set(.icon, "😀", "Une ligne sans fin") == "---\nicon: 😀\n---\nUne ligne sans fin")
        #expect(set(.icon, "😀", "# T\r\ntexte\r\n") == "---\r\nicon: 😀\r\n---\r\n# T\r\ntexte\r\n")
        #expect(set(.icon, "😀", "---\nhorizontal\n") == "---\nicon: 😀\n---\n---\nhorizontal\n", "un `---` sans clôture n'est pas un en-tête")
    }

    @Test func retirerSeuleLaLigneConcernee() {
        let s = "---\ntitle: A\nicon: 😀\ncover: b.png\n# note\n---\n\n# T"
        #expect(remove(.icon, s) == "---\ntitle: A\ncover: b.png\n# note\n---\n\n# T")
        #expect(remove(.cover, s) == "---\ntitle: A\nicon: 😀\n# note\n---\n\n# T")
        #expect(remove(.icon, "---\r\nicon: 😀\r\ntitle: A\r\n---\r\n") == "---\r\ntitle: A\r\n---\r\n")
    }

    @Test func retirerLeDernierChampRetireLEnTeteSeulementSiRienNeReste() {
        #expect(remove(.icon, "---\nicon: 😀\n---\n# Titre") == "# Titre")
        #expect(remove(.icon, "---\r\nicon: 😀\r\n---\r\n# Titre") == "# Titre")
        #expect(remove(.icon, "---\nicon: 😀\n---") == "")
        #expect(remove(.icon, "---\nicon: 😀\n# note\n---\n# Titre") == "---\n# note\n---\n# Titre", "un commentaire reste : l'en-tête est gardé")
        #expect(remove(.icon, "---\nicon: 😀\ncover: a.png\n---\n# Titre") == "---\ncover: a.png\n---\n# Titre")
        #expect(remove(.icon, "---\nicon: 😀\n\n---\n# Titre") == "---\n\n---\n# Titre", "une ligne vide reste : l'en-tête est gardé")
    }

    @Test func creerPuisRetirerRendLeFichierIdentique() {
        for original in ["# Titre\n\nTexte\n", "", "Sans fin", "a\r\nb\r\n", "---\nhorizontal\n", "\n\n# Après des lignes vides"] {
            let created = set(.icon, "😀", original)
            #expect(created != nil)
            #expect(created.flatMap { remove(.icon, $0) } == original)
        }
    }

    @Test func retirerCeQuiNExistePasOuQuiNEstPasSimple() {
        #expect(PageHeader.removing(.icon, in: "# Titre") == nil)
        #expect(PageHeader.removing(.icon, in: "---\ntitle: A\n---\n") == nil)
        #expect(PageHeader.removing(.cover, in: "---\ncover:\n  url: a.png\n---\n") == nil)
        #expect(PageHeader.setting(.cover, to: "b.png", in: "---\ncover:\n  url: a.png\n---\n") == nil, "un champ en retrait n'est pas réécrit")
        #expect(PageHeader.setting(.cover, to: "b.png", in: "---\ncover: |\n  a.png\n---\n") == nil)
    }

    @Test func valeursAvecCaracteresSpeciauxSontEntreGuillemetsEtSeRelisent() {
        for path in ["Page/photo.png", "Page/ma photo.png", "Page/a #1.png", "Page/a: b.png", "Page/\"x\".png", "#haut.png", " espace.png", "Page/é-ü.png", "Page/a\\b.png"] {
            let out = set(.cover, path, "---\ntitle: A\n---\n")
            #expect(out != nil, "\(path)")
            #expect(out.flatMap { PageHeader.value(.cover, in: $0) } == path, "\(path)")
        }
        #expect(set(.cover, "Page/ma photo.png", "---\n---\n") == "---\ncover: Page/ma photo.png\n---\n", "pas de guillemets inutiles")
        #expect(set(.cover, "Page/a #1.png", "---\n---\n") == "---\ncover: \"Page/a #1.png\"\n---\n")
    }

    @Test func leCurseurResteSurLeMemeTexte() {
        let s = "# Titre\n\nTexte"
        let edit = PageHeader.setting(.icon, to: "😀", in: s, selection: NSRange(location: 3, length: 0))
        #expect(edit?.caret == 3 + ("---\nicon: 😀\n---\n" as NSString).length)
        let s2 = "---\nicon: 😀\n---\n# Titre"
        let end = ("---\nicon: 😀\n---\n" as NSString).length
        let back = PageHeader.removing(.icon, in: s2, selection: NSRange(location: end + 2, length: 0))
        #expect(back?.caret == 2)
        let atEnd = PageHeader.removing(.icon, in: s2, selection: NSRange(location: end, length: 0))
        #expect(atEnd?.caret == 0)
    }
}

/// L'en-tête n'est jamais affiché en mode Notion (le mode brut le montre : voir `EnTetePageEditeurTests`).
@Suite struct EnTetePageAnalyseTests {
    @Test func enTeteCacheEnModeNotion() {
        let s = "---\ntitre: x\nicon: 😀\n---\n\n# Titre"
        #expect(visible(s) == "Titre")
        let a = analyse(s)
        for l in 0...3 { #expect(a.styles[l].isHidden, "ligne \(l)") }
        #expect(a.styles[5].kind == .heading(1))
    }

    @Test func enTeteVideOuFermeParTroisPoints() {
        #expect(visible("---\n---\n\nTexte") == "Texte")
        #expect(visible("---\ntitre: x\n...\nTexte") == "Texte")
        #expect(visible("---\r\ntitre: x\r\n---\r\nTexte") == "Texte")
    }

    @Test func pageSansTexteGardeUneLigneOuEcrire() {
        let a = analyse("---\nicon: 😀\n---\n")
        #expect(a.styles[0].isHidden && a.styles[2].isHidden)
        #expect(a.styles[3].kind == .empty, "la ligne d'après l'en-tête reste visible : c'est là qu'on écrit")
        #expect(a.hidden.normalize(0) == a.lines.starts[3], "le curseur se pose après l'en-tête")
    }

    @Test func enTeteSansLigneApresResteVisible() {
        // Rien après la clôture : aucune ligne où écrire, l'en-tête reste affiché tel quel plutôt que de piéger le curseur.
        let a = analyse("---\nicon: 😀\n---")
        #expect(a.styles[0].kind == .raw && a.styles[2].kind == .raw)
    }

    @Test func sansEnTeteRienNeChange() {
        #expect(visible("# Titre\n\nTexte") == "Titre\nTexte")
        #expect(analyse("---\nTexte\n").styles[0].kind == .rule, "un `---` sans clôture n'est pas un en-tête")
    }
}

/// La couverture choisie suit la convention des images collées : copiée dans le dossier de la page (`Page/`), nom
/// gardé (`photo-2.png` s'il est pris) ; `cover:` reçoit le chemin relatif au `.md`.
@Suite struct EnTetePageCouvertureTests {
    private func dossier() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("couverture-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    @Test func couvertureRangeeCommeUneImageCollee() throws {
        let d = try dossier()
        defer { try? FileManager.default.removeItem(at: d) }
        let page = d.appendingPathComponent("Ma page.md")
        let source = d.appendingPathComponent("vacances à la mer.png")
        let octets = Data([1, 2, 3, 4])
        try octets.write(to: source)
        let chemin = try ImageImport.storeCover(source, forPage: page)
        #expect(chemin == "Ma page/vacances à la mer.png", "chemin relatif au .md, pas encodé : c'est une valeur YAML")
        #expect(try Data(contentsOf: d.appendingPathComponent(chemin)) == octets, "octets gardés tels quels")
        #expect(FileManager.default.fileExists(atPath: source.path), "l'original reste où il était")
        #expect(try ImageImport.storeCover(source, forPage: page) == "Ma page/vacances à la mer-2.png")
    }

    @Test func pasUneImageEstRefusee() throws {
        let d = try dossier()
        defer { try? FileManager.default.removeItem(at: d) }
        let texte = d.appendingPathComponent("notes.txt")
        try Data([1]).write(to: texte)
        #expect(throws: ImageImport.ImportError.self) { try ImageImport.storeCover(texte, forPage: d.appendingPathComponent("P.md")) }
    }

    @Test func lEcritureDansLEnTeteSeRelitEtSeResout() throws {
        let d = try dossier()
        defer { try? FileManager.default.removeItem(at: d) }
        let page = d.appendingPathComponent("Page.md")
        let source = d.appendingPathComponent("a b.png")
        try Data([1]).write(to: source)
        let chemin = try ImageImport.storeCover(source, forPage: page)
        let texte = PageHeader.setting(.cover, to: chemin, in: "# T")!.applied(to: "# T")
        #expect(texte == "---\ncover: Page/a b.png\n---\n# T")
        let relu = try #require(PageHeader.value(.cover, in: texte))
        #expect(ImageResolver.resolve(relu, syntax: .markdown, page: page) == .file(d.appendingPathComponent("Page/a b.png")))
    }
}
