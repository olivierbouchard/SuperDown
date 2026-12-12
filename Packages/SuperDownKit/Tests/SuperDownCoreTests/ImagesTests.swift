import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SuperDownCore

/// Les images (décisions 0.3.0, points 2, 3 et 4) : repérage dans le texte, gestes, rangement des fichiers collés
/// ou glissés, liens réécrits quand la page change de nom, images venues d'ailleurs.
@Suite struct ImagesAnalyseTests {
    @Test func imageSeuleSurSaLigneEstUnBloc() {
        let s = "Avant\n\n![Un chat](Page/chat.png)\n\nAprès"
        let a = analyse(s)
        #expect(a.styles[2].kind == .image)
        #expect(a.images.count == 1)
        #expect(a.images[0].line == 2)
        #expect(a.images[0].source == "Page/chat.png")
        #expect(a.images[0].alt == "Un chat")
        #expect(a.images[0].syntax == .markdown)
        #expect(visible(s) == "Avant\n\nAprès", "le code de l'image n'est jamais visible")
    }

    @Test func imageDansUnePhraseEstUneEtiquette() {
        let s = "Voir ![le chat](chat.png) ici"
        let a = analyse(s)
        #expect(a.styles[0].kind == .text)
        #expect(a.images.count == 1)
        #expect(a.images[0].line == nil)
        #expect(visible(s) == "Voir le chat ici")
        #expect(a.spans.contains { $0.style == .image("chat.png") && ($0.range.location, $0.range.length) == (7, 7) })
    }

    @Test func etiquetteSansTexteAlternatifMontreLeNomDuFichier() {
        #expect(visible("Voir ![](Mon%20dossier/chat.png) ici") == "Voir chat.png ici")
    }

    @Test func balisesImgAvecLargeur() {
        let s = "<img src=\"Page/chat.png\" width=\"300\">"
        let a = analyse(s)
        #expect(a.styles[0].kind == .image)
        #expect(a.images.first?.syntax == .html)
        #expect(a.images.first?.source == "Page/chat.png")
        #expect(a.images.first?.width == 300)
        #expect(visible(s) == "")
    }

    @Test func syntaxeObsidian() {
        let a = analyse("![[photo 1.png]]\n\n![[plan.jpg|200]]")
        #expect(a.styles[0].kind == .image)
        #expect(a.styles[2].kind == .image)
        #expect(a.images.map(\.syntax) == [.wiki, .wiki])
        #expect(a.images.map(\.source) == ["photo 1.png", "plan.jpg"])
        #expect(a.images[1].width == 200)
        #expect(visible("![[photo 1.png]]") == "")
        #expect(visible("Voir ![[photo.png]] ici") == "Voir photo.png ici")
    }

    @Test func imageDuWebEtCheminAvecChevrons() {
        let a = analyse("![](https://exemple.org/a.png)\n\n![](<Mon dossier/b.png>)")
        #expect(a.images.map(\.source) == ["https://exemple.org/a.png", "Mon dossier/b.png"])
        #expect(a.styles[2].kind == .image)
    }

    @Test func imageDansLeCodeNEstPasUneImage() {
        let a = analyse("```\n![](a.png)\n```\n\n`![[b.png]]`")
        #expect(a.images.isEmpty)
    }

    @Test func imageDansUnElementDeListe() {
        let a = analyse("- ![](a.png)")
        #expect(a.styles[0].kind == .image)
        #expect(a.styles[0].indent == 1)
    }
}

@Suite struct ImagesGestesTests {
    let doc = "Avant\n\n![](Page/a.png)\n\nAprès"
    /// Le curseur sur la ligne de l'image (sa seule position : la fin de la ligne).
    var surImage: Int { ("Avant\n\n![](Page/a.png)" as NSString).length }

    @Test func leCurseurNAQuUnePositionSurLImage() {
        let a = analyse(doc)
        #expect(a.hidden.normalize(9) == surImage)
        #expect(a.hidden.position(after: 5) == surImage, "→ depuis la fin d'« Avant » sélectionne l'image")
        #expect(a.hidden.position(before: surImage) == 5)
    }

    @Test func retourArriereEnleveLImageDeLaPage() {
        #expect(geste(doc) { EditRules.backspace(at: surImage, in: $0) }! == ("Avant\n\nAprès", 5))
        #expect(geste("![](a.png)") { EditRules.backspace(at: 10, in: $0) }! == ("", 0))
        #expect(geste("Avant\n\n![](a.png)") { EditRules.backspace(at: 17, in: $0) }! == ("Avant", 5))
        #expect(geste("![](a.png)\n\nAprès") { EditRules.backspace(at: 10, in: $0) }! == ("Après", 0))
    }

    @Test func suppEnleveAussiLImage() {
        #expect(geste(doc) { EditRules.deleteForward(at: surImage, in: $0) }! == ("Avant\n\nAprès", 7))
    }

    @Test func retourArriereApresUneImageLaSelectionne() {
        let apres = (doc as NSString).range(of: "Après").location
        #expect(geste(doc) { EditRules.backspace(at: apres, in: $0) }! == (doc, surImage))
    }

    @Test func suppAvantUneImageLaSelectionne() {
        #expect(geste(doc) { EditRules.deleteForward(at: 5, in: $0) }! == (doc, surImage))
    }

    @Test func entreeSurLImageOuvreUnParagrapheDessous() {
        #expect(geste(doc) { EditRules.newline(at: surImage, in: $0) }! == ("Avant\n\n![](Page/a.png)\n\n\n\nAprès", surImage + 2))
    }

    @Test func insererDesImagesCommeBlocs() {
        let liens = ["![](P/a.png)"]
        // Document vide : l'image prend la ligne.
        #expect(EditRules.insertImages(liens, at: 0, in: analyse("")).applied(to: "") == "![](P/a.png)")
        // Ligne vide visible : l'image la remplace.
        let vide = "A\n\n\n\nB"
        #expect(EditRules.insertImages(liens, at: 3, in: analyse(vide)).applied(to: vide) == "A\n\n![](P/a.png)\n\nB")
        // Au milieu d'un paragraphe : l'image se range après le bloc, rien n'est coupé.
        let e = EditRules.insertImages(liens + ["![](P/b.png)"], at: 2, in: analyse("abcd\n\nB"))
        #expect(e.applied(to: "abcd\n\nB") == "abcd\n\n![](P/a.png)\n\n![](P/b.png)\n\nB")
        #expect(e.caret == ("abcd\n\n![](P/a.png)\n\n![](P/b.png)" as NSString).length, "la dernière image est sélectionnée")
        // Deux lignes d'un même paragraphe : l'image ne s'y recolle pas.
        #expect(EditRules.insertImages(liens, at: 1, in: analyse("a\nb")).applied(to: "a\nb") == "a\nb\n\n![](P/a.png)")
        // Bloc suivi d'un autre sans ligne vide (titre puis paragraphe) : l'image ne se recolle pas au suivant.
        #expect(EditRules.insertImages(liens, at: 2, in: analyse("# T\nPara")).applied(to: "# T\nPara") == "# T\n\n![](P/a.png)\n\nPara")
        // Fin de ligne Windows gardée.
        #expect(EditRules.insertImages(liens, at: 1, in: analyse("a\r\n\r\nb")).applied(to: "a\r\n\r\nb") == "a\r\n\r\n![](P/a.png)\r\n\r\nb")
    }
}

@Suite struct ImagesImportTests {
    func dossierTemporaire() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-images-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Une image de 4 × 2 pixels rouges dans le format demandé.
    func imageDonnees(_ type: UTType) throws -> Data {
        let ctx = CGContext(data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 2))
        let out = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(dest))
        return out as Data
    }

    func typeDe(_ url: URL) -> String? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceGetType(src) as String?
    }

    @Test func imageGlisseeGardeSonNomEtSesOctets() throws {
        let d = try dossierTemporaire()
        let page = d.appendingPathComponent("Ma page.md")
        let png = try imageDonnees(.png)
        let source = d.appendingPathComponent("photo de vacances.png")
        try png.write(to: source)
        let lien = try ImageImport.store(.file(source), forPage: page)
        #expect(lien == "![](Ma%20page/photo%20de%20vacances.png)")
        let copie = d.appendingPathComponent("Ma page/photo de vacances.png")
        #expect(try Data(contentsOf: copie) == png, "octets gardés tels quels")
        #expect(FileManager.default.fileExists(atPath: source.path), "l'original reste où il était")
        // Nom pris : photo de vacances-2.png.
        #expect(try ImageImport.store(.file(source), forPage: page) == "![](Ma%20page/photo%20de%20vacances-2.png)")
    }

    @Test func imageColleeSansNom() throws {
        let d = try dossierTemporaire()
        let page = d.appendingPathComponent("Page.md")
        var c = DateComponents()
        (c.year, c.month, c.day, c.hour, c.minute, c.second) = (2026, 10, 18, 3, 5, 12)
        let date = Calendar.current.date(from: c)!
        let png = try imageDonnees(.png)
        #expect(try ImageImport.store(.data(png, .png), forPage: page, now: date) == "![](Page/image-20261018-030512.png)")
        #expect(try Data(contentsOf: d.appendingPathComponent("Page/image-20261018-030512.png")) == png)
        #expect(try ImageImport.store(.data(png, .png), forPage: page, now: date) == "![](Page/image-20261018-030512-2.png)")
    }

    @Test func formatsGardesOuConvertis() throws {
        let d = try dossierTemporaire()
        let page = d.appendingPathComponent("Page.md")
        for (type, ext) in [(UTType.jpeg, "jpg"), (.gif, "gif")] {
            let data = try imageDonnees(type)
            let lien = try ImageImport.store(.data(data, type), forPage: page)
            #expect(lien.hasSuffix("." + ext + ")"))
            let nom = String(lien.dropFirst("![](Page/".count).dropLast())
            #expect(try Data(contentsOf: d.appendingPathComponent("Page/" + nom)) == data, "\(ext) : octets gardés")
        }
        // TIFF → PNG, HEIC → JPEG.
        let tiff = try ImageImport.store(.data(try imageDonnees(.tiff), .tiff), forPage: page)
        #expect(tiff.hasSuffix(".png)"))
        #expect(typeDe(d.appendingPathComponent("Page/" + String(tiff.dropFirst(9).dropLast()))) == UTType.png.identifier)
        let heicSource = d.appendingPathComponent("IMG_0001.HEIC")
        try imageDonnees(.heic).write(to: heicSource)
        #expect(try ImageImport.store(.file(heicSource), forPage: page) == "![](Page/IMG_0001.jpg)")
        #expect(typeDe(d.appendingPathComponent("Page/IMG_0001.jpg")) == UTType.jpeg.identifier)
    }

    @Test func cheminEncode() {
        #expect(ImageImport.encodedPath("Été (2026)/a b#1%.png") == "Été%20%282026%29/a%20b%231%25.png")
        // Les chaînes Swift se comparent à l'équivalence près : on compare les octets.
        #expect(Array(ImageImport.encodedPath("e\u{301}te\u{301}.png").utf8) == Array("\u{E9}t\u{E9}.png".utf8), "accents gardés, en NFC")
    }
}

@Suite struct ImagesLiensTests {
    @Test func renommerNeReecritQueLesLiensDeLaPage() {
        let s = "# T\n\n![a](Vieux%20nom/a.png)\n\nTexte Vieux nom/ ![b](Autre/b.png) ![](<Vieux nom/c d.png>)\n\n<img src=\"Vieux nom/e.png\" width=\"20\">"
        let r = ImageLinks.rewritten(s, folder: "Vieux nom", to: "Nouveau (nom)")
        #expect(r == "# T\n\n![a](Nouveau%20%28nom%29/a.png)\n\nTexte Vieux nom/ ![b](Autre/b.png) ![](<Nouveau (nom)/c d.png>)\n\n<img src=\"Nouveau%20%28nom%29/e.png\" width=\"20\">")
        #expect(ImageLinks.rewritten("![](Autre/a.png) Vieux nom", folder: "Vieux nom", to: "X") == nil, "rien à changer : pas de réécriture")
    }

    @Test func renommerEtDupliquerUnePage() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-liens-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d.appendingPathComponent("Page"), withIntermediateDirectories: true)
        let page = d.appendingPathComponent("Page.md")
        try "Intro\n\n![](Page/a.png)\n".write(to: page, atomically: true, encoding: .utf8)
        try Data([1]).write(to: d.appendingPathComponent("Page/a.png"))
        let renamed = try LibraryOperations.rename(Library.node(for: page)!, to: "Voyage")
        #expect(try String(contentsOf: renamed.file!, encoding: .utf8) == "Intro\n\n![](Voyage/a.png)\n")
        let copy = try LibraryOperations.duplicate(renamed)
        #expect(try String(contentsOf: copy.file!, encoding: .utf8) == "Intro\n\n![](Voyage%20copy/a.png)\n")
        #expect(try String(contentsOf: renamed.file!, encoding: .utf8) == "Intro\n\n![](Voyage/a.png)\n", "l'original n'est pas touché")
    }

    @Test func pageSansImageNEstPasReecrite() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-liens-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d.appendingPathComponent("Page"), withIntermediateDirectories: true)
        let page = d.appendingPathComponent("Page.md")
        try "Texte".write(to: page, atomically: true, encoding: .utf8)
        let old = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: page.path)
        let renamed = try LibraryOperations.rename(Library.node(for: page)!, to: "Autre")
        let date = try renamed.file!.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        #expect(date == old)
    }
}

@Suite struct ImagesResolutionTests {
    @Test func cheminsLocauxEtWeb() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-res-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d.appendingPathComponent("Mon dossier"), withIntermediateDirectories: true)
        let page = d.appendingPathComponent("Page.md")
        #expect(ImageResolver.resolve("Mon%20dossier/a.png", syntax: .markdown, page: page) == .file(d.appendingPathComponent("Mon dossier/a.png")))
        #expect(ImageResolver.resolve("Mon dossier/a.png", syntax: .markdown, page: page) == .file(d.appendingPathComponent("Mon dossier/a.png")))
        #expect(ImageResolver.resolve("/tmp/x.png", syntax: .markdown, page: page) == .file(URL(fileURLWithPath: "/tmp/x.png")))
        #expect(ImageResolver.resolve("https://exemple.org/a.png", syntax: .markdown, page: page) == .remote(URL(string: "https://exemple.org/a.png")!))
        #expect(ImageResolver.resolve("a.png", syntax: .markdown, page: nil) == nil, "document jamais enregistré : pas de dossier")
    }

    @Test func syntaxeObsidianCherchePageDAbordPuisToutLeSpace() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-res-\(UUID().uuidString)")
        let fm = FileManager.default
        try fm.createDirectory(at: d.appendingPathComponent("Page"), withIntermediateDirectories: true)
        try fm.createDirectory(at: d.appendingPathComponent("Pièces jointes/2026"), withIntermediateDirectories: true)
        try Data([1]).write(to: d.appendingPathComponent("Pièces jointes/2026/photo.png"))
        try Data([1]).write(to: d.appendingPathComponent("Pièces jointes/2026/aussi.png"))
        try Data([1]).write(to: d.appendingPathComponent("Page/aussi.png"))
        let page = d.appendingPathComponent("Page.md")
        #expect(ImageResolver.findWiki("aussi.png", page: page, roots: [d]) == d.appendingPathComponent("Page/aussi.png"))
        #expect(ImageResolver.findWiki("photo.png", page: page, roots: [d])?.standardizedFileURL == d.appendingPathComponent("Pièces jointes/2026/photo.png").standardizedFileURL)
        #expect(ImageResolver.findWiki("absente.png", page: page, roots: [d]) == nil)
    }
}
