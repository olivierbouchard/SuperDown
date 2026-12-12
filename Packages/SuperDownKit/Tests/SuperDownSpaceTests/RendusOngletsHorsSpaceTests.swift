import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Rendus hors écran des onglets maison des fenêtres de documents hors Space (Q202), en clair et en sombre, et mesure
/// de ce que coûte un onglet inactif. Ne tournent que si on le demande (variables d'environnement) : rien ne s'affiche.
@MainActor @Suite(.serialized) struct RendusOngletsHorsSpaceTests {
    private func dessine(_ c: DocumentWindowController, largeur: CGFloat = 1000) {
        for _ in 0..<3 {
            c.window?.setFrame(NSRect(x: 0, y: 0, width: largeur, height: 700), display: true)
            c.window?.layoutIfNeeded(); c.window?.displayIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
    }

    private func capture(_ c: DocumentWindowController, hauteur: CGFloat = 120) throws -> Data {
        let cadre = try #require(c.window?.contentView?.superview)
        let r = NSRect(x: 0, y: cadre.bounds.height - hauteur, width: cadre.bounds.width, height: hauteur)
        let rep = try #require(cadre.bitmapImageRepForCachingDisplay(in: r))
        cadre.cacheDisplay(in: r, to: rep)
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    private func fenetres() -> DocumentWindows {
        let f = DocumentWindows()
        f.bringToFront = { _ in }
        f.nouveauDocument = { DocumentTexte() }
        return f
    }

    @Test func rendusHorsEcran() throws {
        guard let dossier = ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS_ONGLETS_HORS_SPACE"] else { return }
        let sortie = URL(fileURLWithPath: dossier, isDirectory: true)
        try FileManager.default.createDirectory(at: sortie, withIntermediateDirectories: true)
        let noms = ["Journal de bord", "Idées de projets", "Lectures 2026"]
        var fichiers: [String: String] = [:]
        for n in noms { fichiers[n + ".md"] = "# \(n)\n\nUn paragraphe pour le document « \(n) ».\n\n- Premier point\n- Second point\n" }
        let d = try DossierHorsSpace(textes: fichiers)
        for sombre in [false, true] {
            let suffixe = sombre ? "sombre" : "clair"
            for n in [1, 3] {
                let f = fenetres()
                for i in 0..<n {
                    let doc = try d.document(noms[i] + ".md")
                    f.place(doc)
                    doc.fenetre?.window?.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
                }
                let c = try #require(f.controllers.first)
                if n == 3 { c.selectTab(1) }
                dessine(c)
                try capture(c).write(to: sortie.appendingPathComponent("\(n)-onglet\(n > 1 ? "s" : "")-\(suffixe).png"))
                c.fermeSansQuestion()
            }
        }
    }

    /// Ce que coûte un onglet inactif hors Space : un document (NSDocument) avec son texte, et sa pastille. 400 fichiers
    /// ouverts chacun dans un onglet, comparés au même nombre d'ouvertures dans une seule fenêtre où chaque onglet est
    /// aussitôt refermé ; et une fenêtre de documents de plus (ce que coûtait un onglet de macOS).
    @Test func memoireParOnglet() throws {
        guard ProcessInfo.processInfo.environment["SUPERDOWN_MESURE_ONGLETS"] != nil else { return }
        var fichiers: [String: String] = [:]
        let texte = "# Page\n\n" + String(repeating: "Du texte ordinaire pour la page. ", count: 300)
        for i in 0..<401 { fichiers["Page \(i).md"] = texte; fichiers["Petit \(i).md"] = "x" }
        let d = try DossierHorsSpace(textes: fichiers)
        let f = fenetres()
        let premier = try d.document("Page 0.md")
        f.place(premier)
        let c = try #require(premier.fenetre)
        defer { c.fermeSansQuestion() }
        dessine(c)
        func fermeTout() {
            c.selectTab(0)
            while c.onglets.count > 1 {
                let o = c.onglets.items[c.onglets.count - 1].document
                c.closeTab(c.onglets.count - 1)
                _ = o
            }
            dessine(c)
        }
        func mesure(_ faire: () throws -> Void) rethrows -> Int64 {
            try faire(); fermeTout()
            let avant = RendusOngletsTests.empreinte()
            try faire()
            let apres = RendusOngletsTests.empreinte()
            fermeTout()
            return Int64(apres) - Int64(avant)
        }
        for passage in 1...3 {
            let ouverts = try mesure {
                for i in 1...400 { try autoreleasepool { f.place(try d.document("Page \(i).md")) } }
                c.selectTab(0)
                dessine(c)
            }
            let petits = try mesure {
                for i in 1...400 { try autoreleasepool { f.place(try d.document("Petit \(i).md")) } }
                c.selectTab(0)
                dessine(c)
            }
            print("MESURE onglets hors Space \(passage) : 400 fichiers d'un octet chacun dans un onglet \(petits / 1024) Ko, "
                  + "soit \(petits / 400) o par onglet (document, pastille, sans texte)")
            let unSeul = try mesure {
                for i in 1...400 {
                    try autoreleasepool {
                        f.place(try d.document("Page \(i).md"))
                        c.closeTab(c.onglets.active)
                    }
                }
                dessine(c)
            }
            print("MESURE onglets hors Space \(passage) : 400 fichiers chacun dans un onglet \(ouverts / 1024) Ko, soit "
                  + "\(ouverts / 400 / 1024) Ko par onglet ; les mêmes ouvertures refermées aussitôt \(unSeul / 1024) Ko ; "
                  + "texte d'un fichier \(texte.utf8.count / 1024) Ko")
        }
        let avant = RendusOngletsTests.empreinte()
        let g = fenetres()
        let autre = try d.document("Page 400.md")
        g.place(autre)
        if let w = autre.fenetre { dessine(w) }
        let apres = RendusOngletsTests.empreinte()
        print("MESURE onglets hors Space : une fenêtre de documents de plus (l'ancien onglet de macOS, hors écran) : "
              + "\((Int64(apres) - Int64(avant)) / 1024) Ko")
        autre.fenetre?.fermeSansQuestion()
    }
}
