import AppKit
import Testing
@testable import SuperDownSpace
@testable import SuperDownCore
@testable import SuperDownEditor

/// La relance (mise à jour, changement de langue) ne fait jamais perdre de travail et ne laisse pas de relance
/// fantôme. Rien ne quitte ni ne s'ouvre ici : l'heure, la fin de l'app et le lancement du script sont simulés.
@MainActor @Suite struct RelanceTests {
    /// Une fausse app : ce qu'elle a d'ouvert, et ce que fait « quitter ».
    @MainActor final class Scene {
        let r = Relauncher()
        var question = false, travail = false
        var quitter: () -> Void = {}
        var journal: [String] = []
        private var heure = 0.0
        private var prevus: [(quand: Double, bloc: @MainActor () -> Void)] = []

        init() {
            r.closeSheets = { [unowned self] in journal.append("feuilles") }
            r.awaitsAnswer = { [unowned self] in question }
            r.hasUnsavedWork = { [unowned self] in travail }
            r.terminate = { [unowned self] in journal.append("quitter"); quitter() }
            r.forceQuit = { [unowned self] in journal.append("forcé"); r.reopenIfRequested() }
            r.launch = { [unowned self] _ in journal.append("rouvrir") }
            r.after = { [unowned self] delai, bloc in prevus.append((heure + delai, bloc)) }
        }

        /// macOS accepte de quitter : `applicationWillTerminate`.
        func finit() { r.reopenIfRequested() }

        func avance(_ secondes: Double) {
            let fin = heure + secondes
            while let i = prevus.indices.filter({ prevus[$0].quand <= fin }).min(by: { prevus[$0].quand < prevus[$1].quand }) {
                let p = prevus.remove(at: i)
                heure = max(heure, p.quand)
                p.bloc()
            }
            heure = fin
        }
        func compte(_ mot: String) -> Int { journal.filter { $0 == mot }.count }
    }

    @Test func casOrdinaireFermeLesFeuillesQuittePuisRouvre() {
        let s = Scene()
        s.quitter = { s.finit() }
        s.r.relaunch()
        #expect(s.journal.isEmpty, "rien avant que l'appelant ait fini")
        s.avance(0)
        #expect(s.journal == ["feuilles", "quitter", "rouvrir"])
        #expect(!s.r.isRequested)
        s.avance(60)
        #expect(s.compte("forcé") == 0 && s.compte("rouvrir") == 1)
    }

    /// Une question est déjà ouverte : ni fin ni sortie forcée, aussi longtemps qu'elle attend ; puis la relance reprend.
    @Test func questionOuverteAttendueAussiLongtempsQuIlFaut() {
        let s = Scene()
        s.question = true
        s.quitter = { s.finit() }
        s.r.relaunch()
        s.avance(600)
        #expect(s.compte("quitter") == 0 && s.compte("forcé") == 0 && s.compte("rouvrir") == 0)
        s.question = false
        s.avance(1)
        #expect(s.compte("quitter") == 1 && s.compte("rouvrir") == 1)
    }

    /// La personne annule la question posée en quittant (macOS revient, le document reste modifié) : rien ne force, rien
    /// ne rouvre, même si elle enregistre puis quitte plus tard elle-même.
    @Test func annulationSansRelanceFantome() {
        let s = Scene()
        s.travail = true
        s.r.relaunch()
        s.avance(0)
        #expect(s.compte("quitter") == 1)
        #expect(!s.r.isRequested)
        s.travail = false
        s.avance(60)
        #expect(s.compte("forcé") == 0)
        s.finit()   // un ⌘Q ordinaire, plus tard
        #expect(s.compte("rouvrir") == 0)
    }

    /// Annulé par `applicationShouldTerminate` (page d'un Space impossible à enregistrer) : même oubli.
    @Test func annulationParLApp() {
        let s = Scene()
        s.quitter = { s.r.cancel() }
        s.r.relaunch()
        s.avance(60)
        #expect(s.compte("quitter") == 1 && s.compte("forcé") == 0)
        s.finit()
        #expect(s.compte("rouvrir") == 0)
    }

    /// Refus de macOS sans aucune question ni travail en attente : la sortie forcée rouvre l'app, pas avant 5 s.
    @Test func refusSansRaisonForceApresCinqSecondes() {
        let s = Scene()
        s.r.relaunch()
        s.avance(4.9)
        #expect(s.compte("forcé") == 0)
        s.avance(0.2)
        #expect(s.compte("forcé") == 1 && s.compte("rouvrir") == 1)
    }

    /// Pendant ces 5 s, la personne s'est remise à écrire, ou une question s'est ouverte : pas de sortie forcée.
    @Test(arguments: [true, false]) func travailPendantLeDelaiPasDeSortieForcee(_ question: Bool) {
        let s = Scene()
        s.r.relaunch()
        s.avance(2)
        if question { s.question = true } else { s.travail = true }
        s.avance(60)
        #expect(s.compte("forcé") == 0)
        #expect(!s.r.isRequested)
    }

    /// Après une annulation, la personne peut redemander la relance ; l'ancienne demande ne compte plus.
    @Test func nouvelleDemandeApresAnnulation() {
        let s = Scene()
        s.r.relaunch()
        s.avance(3)      // refus sans raison : sortie forcée prévue à 5 s
        s.r.cancel()
        s.r.relaunch()
        s.avance(3)      // 6 s après la première : elle ne doit rien forcer
        #expect(s.compte("forcé") == 0)
        s.avance(3)
        #expect(s.compte("forcé") == 1 && s.compte("rouvrir") == 1)
    }

    // MARK: Le travail pas enregistré, avec de vrais documents et de vraies pages

    @Test func documentModifieCompteCommeTravail() {
        _ = NSApplication.shared
        let d = NSDocument()
        #expect(!Relauncher.unsavedWork(documents: [d], spaces: []))
        d.updateChangeCount(.changeDone)
        #expect(Relauncher.unsavedWork(documents: [d], spaces: []))
        d.updateChangeCount(.changeCleared)
        #expect(!Relauncher.unsavedWork(documents: [d], spaces: []))
    }

    @Test func pageModifieeCompteCommeTravail() throws {
        let t = try SpaceTemp(["A.md": "a"])
        t.fenetre.open(t.url.appendingPathComponent("A.md"))
        #expect(!Relauncher.unsavedWork(documents: [], spaces: [t.fenetre]))
        t.fenetre.editor.textView.insertText("b", replacementRange: NSRange(location: 1, length: 0))
        #expect(Relauncher.unsavedWork(documents: [], spaces: [t.fenetre]))
        t.fenetre.session?.save()
        #expect(!Relauncher.unsavedWork(documents: [], spaces: [t.fenetre]))
    }

    // MARK: Les feuilles, avec de vraies fenêtres (jamais montrées)

    /// L'historique se ferme par son propre chemin (la page pourra le rouvrir) ; une alerte reste.
    @Test func seulesLesFeuillesSansConsequenceSeFerment() throws {
        let t = try SpaceTemp(["A.md": "a"])
        let fenetre = try #require(t.fenetre.window)
        let historique = NSWindow()
        historique.isReleasedWhenClosed = false
        t.fenetre.pageHistorySheet = historique
        Relauncher.closeHarmlessSheets(of: fenetre)
        #expect(t.fenetre.pageHistorySheet == nil)
    }
}
