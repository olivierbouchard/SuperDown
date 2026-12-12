import AppKit
import Darwin
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// Rendus hors écran des onglets maison (issue #26, Q190), avec la vraie barre du haut, en clair et en sombre, et
/// mesure de ce que coûte un onglet. Ne tournent que si on le demande (variables d'environnement) : rien ne s'affiche.
@MainActor @Suite(.serialized) struct RendusOngletsTests {
    private func dessine(_ c: SpaceWindowController, largeur: CGFloat = 1100) {
        for _ in 0..<3 {
            c.window?.setFrame(NSRect(x: 0, y: 0, width: largeur, height: 760), display: true)
            c.window?.layoutIfNeeded(); c.window?.displayIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
    }

    /// Le haut de la fenêtre (barre du haut et début des cartes), tel que la fenêtre le dessine, en PNG @2x.
    private func capture(_ c: SpaceWindowController, hauteur: CGFloat = 120) throws -> Data {
        let cadre = try #require(c.window?.contentView?.superview)
        let r = NSRect(x: 0, y: cadre.bounds.height - hauteur, width: cadre.bounds.width, height: hauteur)
        let rep = try #require(cadre.bitmapImageRepForCachingDisplay(in: r))
        cadre.cacheDisplay(in: r, to: rep)
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    @Test func rendusHorsEcran() throws {
        guard let dossier = ProcessInfo.processInfo.environment["SUPERDOWN_RENDUS_ONGLETS"] else { return }
        let sortie = URL(fileURLWithPath: dossier, isDirectory: true)
        try FileManager.default.createDirectory(at: sortie, withIntermediateDirectories: true)
        let noms = ["Journal de bord", "Idées de projets", "Lectures 2026", "Recettes", "Voyage au Japon", "Budget",
                    "Notes de réunion", "Liste de courses", "Brouillon d'article", "Plan du jardin", "Contacts", "Archives"]
        var fichiers: [String: String] = [:]
        for n in noms { fichiers[n + ".md"] = "# \(n)\n\nUn paragraphe pour la page « \(n) ».\n\n- Premier point\n- Second point\n" }
        let t = try SpaceTemp(fichiers)
        for sombre in [false, true] {
            let suffixe = sombre ? "sombre" : "clair"
            func fenetre(_ n: Int, actif: Int? = nil) -> (SpaceWindows, SpaceWindowController) {
                let f = SpaceWindows()
                f.bringToFront = { _ in }
                // Chaque rendu part de rien (pas les onglets retenus par le rendu d'avant).
                t.space.openTabs = []
                let c = f.open(t.space, page: t.url.appendingPathComponent(noms[0] + ".md"))
                // Jamais au premier plan (rien ne s'affiche) : la fenêtre est dessinée comme en arrière-plan, le nom de
                // l'onglet actif est donc grisé dans la pastille de verre (gras, noir ou blanc, au premier plan).
                c.window?.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
                for i in 1..<n { c.openInNewTab(t.url.appendingPathComponent(noms[i] + ".md")) }
                if let actif { c.selectTab(actif) }
                dessine(c)
                return (f, c)
            }
            do {
                let (f, c) = fenetre(1)
                try capture(c).write(to: sortie.appendingPathComponent("1-onglet-\(suffixe).png"))
                f.closed(c)
            }
            do {
                let (f, c) = fenetre(3, actif: 1)
                try capture(c).write(to: sortie.appendingPathComponent("3-onglets-\(suffixe).png"))
                f.closed(c)
            }
            do {
                let (f, c) = fenetre(12)
                try capture(c).write(to: sortie.appendingPathComponent("12-onglets-\(suffixe).png"))
                f.closed(c)
            }
            do {
                let (f, c) = fenetre(3, actif: 1)
                c.titreBarre.inactifs[1].montreSurvol(true)
                c.titreBarre.survolePastille(true)
                c.titreBarre.needsDisplay = true
                dessine(c)
                try capture(c).write(to: sortie.appendingPathComponent("survol-\(suffixe).png"))
                f.closed(c)
            }
            do {
                let (f, c) = fenetre(3, actif: 1)
                c.titreBarre.beginEditing()
                dessine(c)
                try capture(c).write(to: sortie.appendingPathComponent("renommage-\(suffixe).png"))
                c.titreBarre.endEditing(rename: false)
                f.closed(c)
            }
        }
    }

    /// L'empreinte mémoire du processus (celle du Moniteur d'activité), en octets.
    static func empreinte() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return r == KERN_SUCCESS ? info.phys_footprint : 0
    }

    /// Ce que coûte un onglet ouvert : la taille de son état ; l'empreinte du processus pour 100 onglets inactifs
    /// (état et pastille, sans ouvrir de page) ; 100 pages ouvertes chacune dans un nouvel onglet, comparées aux mêmes
    /// 100 pages ouvertes dans un seul onglet ; et ce que coûtait un onglet de macOS (une fenêtre de Space de plus).
    /// Chaque mesure suit un tour d'échauffement identique (polices, caches de mise en page déjà là).
    @Test func memoireParOnglet() throws {
        guard ProcessInfo.processInfo.environment["SUPERDOWN_MESURE_ONGLETS"] != nil else { return }
        var fichiers: [String: String] = [:]
        for i in 0..<101 { fichiers["Page \(i).md"] = "# Page \(i)\n\n" + String(repeating: "Du texte ordinaire pour la page. ", count: 300) }
        let t = try SpaceTemp(fichiers)
        let f = SpaceWindows()
        f.bringToFront = { _ in }
        let c = f.open(t.space, page: t.url.appendingPathComponent("Page 0.md"))
        defer { f.closed(c) }
        dessine(c)
        func page(_ i: Int) -> URL { t.url.appendingPathComponent("Page \(i).md") }
        func fermeTout() {
            c.selectTab(0)
            while c.onglets.count > 1 { c.closeTab(c.onglets.count - 1) }
            c.open(page(0))
            dessine(c)
        }
        func mesure(_ faire: () -> Void) -> Int64 {
            faire(); fermeTout()  // échauffement
            let avant = Self.empreinte()
            faire()
            let apres = Self.empreinte()
            fermeTout()
            return Int64(apres) - Int64(avant)
        }
        for passage in 1...3 {
            let etats = mesure {
                for i in 1...100 { c.onglets.append(EtatOnglet(history: [page(i)], index: 0)) }
                c.ongletsChanges()
                dessine(c)
            }
            c.ongletsRetenus = ProcessInfo.processInfo.environment["SANS_RETENIR"] == nil
            let ouverts = mesure {
                // Chaque ouverture dans son propre bassin de libération, comme chaque geste dans l'app.
                for i in 1...100 { autoreleasepool { c.openInNewTab(page(i)) } }
                c.selectTab(0)
                dessine(c)
            }
            let unSeul = mesure {
                for i in 1...100 { autoreleasepool { c.open(page(i)) } }
                c.open(page(0))
                dessine(c)
            }
            print("MESURE onglets \(passage) : état \(MemoryLayout<EtatOnglet>.stride) o ; 100 onglets inactifs (état + pastille) \(etats / 1024) Ko, "
                  + "soit \(etats / 100) o par onglet ; 100 pages chacune dans un nouvel onglet \(ouverts / 1024) Ko ; "
                  + "les mêmes 100 pages dans un seul onglet \(unSeul / 1024) Ko")
        }
        let avantFenetre = Self.empreinte()
        let d = SpaceWindowController(space: t.space, theme: EditorTheme())
        d.open(page(2))
        dessine(d)
        let apresFenetre = Self.empreinte()
        print("MESURE onglets : une fenêtre de Space de plus (l'ancien onglet de macOS, hors écran, sans sa mémoire d'affichage) : "
              + "\((Int64(apresFenetre) - Int64(avantFenetre)) / 1024) Ko")
        d.close()
    }
}
