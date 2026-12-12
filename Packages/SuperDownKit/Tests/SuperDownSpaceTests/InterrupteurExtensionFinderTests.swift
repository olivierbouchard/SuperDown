import AppKit
import SwiftUI
import Testing
@testable import SuperDownSpace
import SuperDownCore

/// Le faux système : `state` et `setEnabled` attendent l'ouverture d'une barrière (au plus `patience` secondes),
/// comme `FIFinderSyncController.isExtensionEnabled` qui attendait 8 s par appel dans la 0.8.0 publiée.
private nonisolated final class FauxSysteme: @unchecked Sendable {
    private let verrou = NSLock()
    private let barriere = DispatchSemaphore(value: 0)
    private var ouverte = false
    let patience: Double
    private var _etat: Bool
    /// L'autre copie de SuperDown dont le Finder utilise l'extension (pluginkit), avant et après une écriture.
    private var _autre: String?
    var autreApresEcriture: String??
    private var _lectures = 0, _ecritures: [Bool] = [], _reglagesOuverts = 0, _appelsSurLeFilPrincipal = 0
    /// Ce que `setEnabled` fait vraiment de l'état (une écriture que macOS refuse le laisse tel quel).
    var accepteLesEcritures = true

    init(etat: Bool, autre: String? = nil, bloque: Bool, patience: Double = 3) {
        _etat = etat
        _autre = autre
        ouverte = !bloque
        self.patience = patience
    }

    func ouvrir() {
        verrou.withLock { ouverte = true }
        for _ in 0..<20 { barriere.signal() }
    }

    func fermer() {
        verrou.withLock { ouverte = false }
        while barriere.wait(timeout: .now()) == .success {}
    }

    private func attendre() {
        verrou.withLock { if Thread.isMainThread { _appelsSurLeFilPrincipal += 1 } }
        if !verrou.withLock({ ouverte }) { _ = barriere.wait(timeout: .now() + patience) }
    }

    var lectures: Int { verrou.withLock { _lectures } }
    var ecritures: [Bool] { verrou.withLock { _ecritures } }
    var reglagesOuverts: Int { verrou.withLock { _reglagesOuverts } }
    var appelsSurLeFilPrincipal: Int { verrou.withLock { _appelsSurLeFilPrincipal } }

    var backend: FinderExtensionSwitch.Backend {
        FinderExtensionSwitch.Backend(
            state: { [self] in
                attendre()
                return verrou.withLock { _lectures += 1; return FinderExtensionState(enabled: _etat, otherCopy: _autre) }
            },
            setEnabled: { [self] on in
                attendre()
                verrou.withLock {
                    _ecritures.append(on)
                    if accepteLesEcritures { _etat = on }
                    if let autreApresEcriture { _autre = autreApresEcriture }
                }
            },
            showManagement: { [self] in
                verrou.withLock {
                    if Thread.isMainThread { _appelsSurLeFilPrincipal += 1 }
                    _reglagesOuverts += 1
                }
            }
        )
    }
}

/// Rend la main au fil principal jusqu'à ce que la condition soit vraie (au plus `secondes`). Un test `@MainActor`
/// tourne dans un bloc de la file principale : `RunLoop.main.run` n'y exécuterait pas les `DispatchQueue.main.async`.
private func attendre(_ secondes: Double = 5, _ condition: () -> Bool) async {
    let fin = Date().addingTimeInterval(secondes)
    while !condition(), Date() < fin { try? await Task.sleep(for: .milliseconds(10)) }
}

private func duree(_ bloc: () -> Void) -> Double {
    let debut = Date()
    bloc()
    return Date().timeIntervalSince(debut)
}

/// Gel de la 0.8.0 : ouvrir Settings lisait `FIFinderSyncController.isExtensionEnabled` dans le getter d'un
/// interrupteur SwiftUI, sur le fil principal, à chaque mise en page (8 s par appel, 2 min de gel).
@MainActor @Suite struct InterrupteurExtensionFinderTests {

    /// Le test qui aurait été rouge : la fenêtre (SwiftUI dans `NSWindow(contentViewController:)`, comme
    /// `SettingsWindow.show`) se construit tout de suite, même si macOS ne répond pas ; rien n'est montré à l'écran.
    @Test func laFenetreSOuvreMemeSiMacOSNeRepondPas() async {
        let systeme = FauxSysteme(etat: true, bloque: true)
        let interrupteur = FinderExtensionSwitch(backend: systeme.backend)
        var fenetre: NSWindow?
        let temps = duree {
            interrupteur.refresh()
            let vue = FinderExtensionToggleProbe(interrupteur: interrupteur)
            let hote = NSHostingController(rootView: vue)
            hote.sizingOptions = []
            let f = NSWindow(contentViewController: hote)
            f.isReleasedWhenClosed = false
            f.setContentSize(NSSize(width: 400, height: 100))
            f.layoutIfNeeded()
            hote.view.layoutSubtreeIfNeeded()
            fenetre = f
        }
        defer { fenetre?.close() }
        #expect(temps < 1, "la fenêtre a mis \(temps) s à se construire")
        #expect(fenetre?.isVisible == false)
        #expect(systeme.appelsSurLeFilPrincipal == 0)
        #expect(interrupteur.isOn == false, "état inconnu : éteint")
        #expect(interrupteur.isUnavailable, "état inconnu : interrupteur désactivé")

        systeme.ouvrir()
        await attendre { !interrupteur.isUnavailable }
        #expect(interrupteur.isOn == true, "mis à jour quand la réponse arrive")
        #expect(!interrupteur.isUnavailable)
        #expect(systeme.appelsSurLeFilPrincipal == 0)
    }

    /// Lire ce que montre l'interrupteur (ce que lit SwiftUI) n'appelle jamais macOS.
    @Test func lireLInterrupteurNAppelleJamaisMacOS() {
        let systeme = FauxSysteme(etat: true, bloque: false)
        let interrupteur = FinderExtensionSwitch(backend: systeme.backend)
        for _ in 0..<50 {
            _ = interrupteur.isOn
            _ = interrupteur.isUnavailable
        }
        #expect(systeme.lectures == 0)
    }

    /// `refresh` rend la main tout de suite ; une seule lecture à la fois, même si on le rappelle.
    @Test func lectureHorsDuFilPrincipalEtUneSeuleALaFois() async {
        let systeme = FauxSysteme(etat: false, bloque: true)
        let interrupteur = FinderExtensionSwitch(backend: systeme.backend)
        let temps = duree {
            for _ in 0..<5 { interrupteur.refresh() }
        }
        #expect(temps < 0.2)
        #expect(interrupteur.isUnavailable)
        systeme.ouvrir()
        await attendre { !interrupteur.isUnavailable }
        #expect(systeme.lectures == 1, "une seule lecture lancée pendant qu'une autre attendait")
        #expect(interrupteur.isOn == false && !interrupteur.isUnavailable)
        #expect(systeme.appelsSurLeFilPrincipal == 0)
    }

    /// Activer : l'interrupteur montre tout de suite le choix, désactivé pendant l'écriture, puis l'état réel.
    @Test func activerHorsDuFilPrincipal() async {
        let systeme = FauxSysteme(etat: false, bloque: false)
        let interrupteur = FinderExtensionSwitch(backend: systeme.backend)
        interrupteur.refresh()
        await attendre { !interrupteur.isUnavailable }
        #expect(interrupteur.isOn == false)

        systeme.fermer()
        let i = interrupteur
        let temps = duree { i.isOn = true }
        #expect(temps < 0.2, "activer a bloqué \(temps) s")
        #expect(i.isOn == true, "le choix se voit tout de suite")
        #expect(i.isUnavailable, "désactivé pendant l'écriture")
        systeme.ouvrir()
        await attendre { !i.isUnavailable }
        #expect(systeme.ecritures == [true])
        #expect(i.isOn == true)
        #expect(systeme.reglagesOuverts == 0)
        #expect(systeme.appelsSurLeFilPrincipal == 0)
    }

    /// macOS refuse l'écriture : l'interrupteur revient à l'état réel et les réglages de macOS s'ouvrent (hors du
    /// fil principal).
    @Test func ecritureRefuseeOuvreLesReglagesDeMacOS() async {
        let systeme = FauxSysteme(etat: false, bloque: false)
        systeme.accepteLesEcritures = false
        let interrupteur = FinderExtensionSwitch(backend: systeme.backend)
        interrupteur.refresh()
        await attendre { !interrupteur.isUnavailable }
        interrupteur.isOn = true
        await attendre { !interrupteur.isUnavailable }
        #expect(systeme.ecritures == [true])
        #expect(interrupteur.isOn == false)
        #expect(systeme.reglagesOuverts == 1)
        #expect(systeme.appelsSurLeFilPrincipal == 0)
    }

    /// Pas d'écriture tant que l'état n'est pas connu, ni pendant une autre écriture, ni si rien ne change.
    @Test func pasDEcritureAvantLaReponseNiEnDouble() async {
        let systeme = FauxSysteme(etat: false, bloque: true)
        let interrupteur = FinderExtensionSwitch(backend: systeme.backend)
        interrupteur.refresh()
        interrupteur.isOn = true
        #expect(interrupteur.isOn == false)
        systeme.ouvrir()
        await attendre { !interrupteur.isUnavailable }
        interrupteur.isOn = false
        #expect(!interrupteur.isUnavailable, "rien ne change : pas d'écriture")
        #expect(systeme.ecritures.isEmpty)
    }

    /// Q34 : une autre copie de SuperDown (dans Downloads…) a l'extension élue. L'interrupteur montre ce que montre
    /// le Finder (l'état de cette copie), et la ligne sous l'interrupteur nomme son app.
    @Test func autreCopieMontreeSousLInterrupteur() async {
        let systeme = FauxSysteme(etat: true, autre: "~/Downloads/SuperDown.app", bloque: false)
        let interrupteur = FinderExtensionSwitch(backend: systeme.backend)
        #expect(interrupteur.otherCopy == nil, "rien de connu avant la lecture")
        interrupteur.refresh()
        await attendre { !interrupteur.isUnavailable }
        #expect(interrupteur.isOn == true, "le Finder montre le menu de l'autre copie")
        #expect(interrupteur.otherCopy == "~/Downloads/SuperDown.app")
        #expect(systeme.appelsSurLeFilPrincipal == 0)
    }

    /// Après une écriture, la ligne suit la nouvelle élection (l'autre copie disparaît ou apparaît).
    @Test func autreCopieRelueApresUneEcriture() async {
        let systeme = FauxSysteme(etat: false, autre: "~/Downloads/SuperDown.app", bloque: false)
        systeme.autreApresEcriture = .some(nil)
        let interrupteur = FinderExtensionSwitch(backend: systeme.backend)
        interrupteur.refresh()
        await attendre { !interrupteur.isUnavailable }
        #expect(interrupteur.otherCopy == "~/Downloads/SuperDown.app")
        interrupteur.isOn = true
        await attendre { !interrupteur.isUnavailable }
        #expect(interrupteur.isOn == true)
        #expect(interrupteur.otherCopy == nil)
        #expect(systeme.reglagesOuverts == 0, "le Finder suit : pas besoin des réglages de macOS")

        systeme.autreApresEcriture = .some("/Volumes/Disque/SuperDown.app")
        interrupteur.isOn = false
        await attendre { !interrupteur.isUnavailable }
        #expect(interrupteur.otherCopy == "/Volumes/Disque/SuperDown.app")
    }
}

/// La même liaison que l'onglet General des réglages.
private struct FinderExtensionToggleProbe: View {
    @Bindable var interrupteur: FinderExtensionSwitch
    var body: some View {
        Form {
            Toggle("Show “Open in SuperDown” in Finder", isOn: $interrupteur.isOn)
                .disabled(interrupteur.isUnavailable)
            if let autre = interrupteur.otherCopy {
                Text("Another copy of SuperDown at \(autre) provides the Finder menu.")
            }
        }
    }
}
