import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Issue Gitea #2, bug 2 : le fichier change sur le disque pendant que la page est ouverte (un autre programme, une
/// synchronisation) : `replaceAll(with:)` remplace tout le texte par un texte sans attributs ; seules les lignes dont
/// l'empreinte change étaient remises en forme, les autres restaient nues : l'image perdait sa vue, le titre sa police.
@MainActor @Suite(.serialized) struct RechargementImageTests {
    static let texte = "# Titre\n\nUn mot.\n\n![photo](Page/photo.png)\n\nFin.\n"

    func page(_ texte: String) throws -> (EditorController, NSWindow) {
        let p = try PageAvecImages()
        try p.image("Page/photo.png", 1200, 800)
        let e = p.editeur(texte)
        let w = e.dansUneFenetre(hauteur: 900)
        e.attendreImages()
        return (e, w)
    }

    func affiche(_ w: NSWindow) {
        w.layoutIfNeeded()
        w.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    }

    @Test func rechargementGardeImageEtMiseEnForme() throws {
        let (e, w) = try page(Self.texte)
        affiche(w)
        #expect(e.imageViews.count == 1)
        let police = e.storage.attribute(.font, at: 2, effectiveRange: nil) as? NSFont
        #expect(police != nil)
        e.replaceAll(with: Self.texte + "Ajout.\n")
        e.attendreImages()
        affiche(w)
        // L'image : sa vue est là, avec son image.
        #expect(e.imageViews.count == 1)
        #expect(e.imageViews.first?.bitmap != nil)
        #expect(e.affichage(4) != nil)
        // Le titre : la même police qu'avant.
        #expect((e.storage.attribute(.font, at: 2, effectiveRange: nil) as? NSFont) == police)
    }

    /// Le texte lu est toujours exactement celui du disque, quel que soit le passage qui diffère (début, fin, tout,
    /// paires de substitution coupées en deux, texte vide).
    @Test(arguments: [
        ("abc", "abXc"), ("abc", "Xabc"), ("abc", "abcX"), ("abc", ""), ("", "abc"), ("abc", "xyz"), ("aaa", "aa"),
        ("a😀b", "a😁b"), ("😀", "😀😀"), ("x😀y", "x😀😀y"), ("# T\n\nUn.\n", "# T\n\nUn.\n\nDeux.\n"),
    ])
    func rechargementRendLeTexteExact(avant: String, apres: String) {
        let e = editeur(avant, caret: 1)
        e.replaceAll(with: apres)
        #expect(e.text == apres)
        #expect(e.storage.string == apres)
        #expect(e.analysis.lines.length == (apres as NSString).length)
        e.replaceAll(with: avant)
        #expect(e.text == avant)
    }
}
