import AppKit
import SwiftUI
import Testing
@testable import SuperDownSpace

/// Faux macOS pour « Open SuperDown when you log in » (`SMAppService.mainApp`) et l'app par défaut des `.md`
/// (`NSWorkspace.urlForApplication`) : chaque appel attend l'ouverture d'une barrière (au plus `patience` secondes)
/// et note s'il a été fait sur le fil principal.
private nonisolated final class FauxMacOS: @unchecked Sendable {
    private let verrou = NSLock()
    private let barriere = DispatchSemaphore(value: 0)
    private var ouverte: Bool
    let patience: Double
    private var _statut: LoginItemSwitch.Status
    private var _parDefaut: Bool
    private var _lectures = 0, _ecritures: [Bool] = [], _surLeFilPrincipal = 0
    /// Ce que fait l'inscription : nouveau statut, ou message d'erreur (le statut ne change pas).
    var apresInscription: LoginItemSwitch.Status = .enabled
    var erreur: String?

    init(statut: LoginItemSwitch.Status = .notRegistered, parDefaut: Bool = false, bloque: Bool, patience: Double = 3) {
        _statut = statut
        _parDefaut = parDefaut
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

    func changerParDefaut(_ valeur: Bool) { verrou.withLock { _parDefaut = valeur } }

    private func attendre() {
        verrou.withLock { if Thread.isMainThread { _surLeFilPrincipal += 1 } }
        if !verrou.withLock({ ouverte }) { _ = barriere.wait(timeout: .now() + patience) }
    }

    var lectures: Int { verrou.withLock { _lectures } }
    var ecritures: [Bool] { verrou.withLock { _ecritures } }
    var surLeFilPrincipal: Int { verrou.withLock { _surLeFilPrincipal } }

    var connexion: LoginItemSwitch.Backend {
        LoginItemSwitch.Backend(
            status: { [self] in
                attendre()
                return verrou.withLock { _lectures += 1; return _statut }
            },
            setEnabled: { [self] on in
                attendre()
                return verrou.withLock {
                    _ecritures.append(on)
                    if let erreur { return erreur }
                    _statut = on ? apresInscription : .notRegistered
                    return nil
                }
            }
        )
    }

    var appParDefaut: DefaultAppStatus.Backend {
        DefaultAppStatus.Backend(isDefault: { [self] in
            attendre()
            return verrou.withLock { _lectures += 1; return _parDefaut }
        })
    }
}

/// Rend la main au fil principal jusqu'à ce que la condition soit vraie (au plus `secondes`).
private func attendre(_ secondes: Double = 5, _ condition: () -> Bool) async {
    let fin = Date().addingTimeInterval(secondes)
    while !condition(), Date() < fin { try? await Task.sleep(for: .milliseconds(10)) }
}

private func duree(_ bloc: () -> Void) -> Double {
    let debut = Date()
    bloc()
    return Date().timeIntervalSince(debut)
}

/// Suite du gel de la 0.8.0 (Q27) : `SMAppService.mainApp.status` était lu à la création du modèle des réglages,
/// `register` / `unregister` dans le setter de l'interrupteur, `NSWorkspace.urlForApplication` à l'ouverture de
/// l'onglet General ; tous sur le fil principal, tous des questions à un autre processus.
@MainActor @Suite struct ReglagesHorsFilPrincipalTests {

    // MARK: Open SuperDown when you log in

    /// Le test qui aurait été rouge : les réglages se construisent tout de suite, même si macOS ne répond pas.
    @Test func laFenetreSOuvreMemeSiMacOSNeRepondPas() async {
        let faux = FauxMacOS(statut: .enabled, parDefaut: true, bloque: true)
        var connexion: LoginItemSwitch?
        var parDefaut: DefaultAppStatus?
        var fenetre: NSWindow?
        let temps = duree {
            let c = LoginItemSwitch(backend: faux.connexion)
            let d = DefaultAppStatus(backend: faux.appParDefaut)
            c.refresh()
            d.refresh()
            let hote = NSHostingController(rootView: ReglagesProbe(connexion: c, parDefaut: d))
            hote.sizingOptions = []
            let f = NSWindow(contentViewController: hote)
            f.isReleasedWhenClosed = false
            f.setContentSize(NSSize(width: 400, height: 160))
            f.layoutIfNeeded()
            hote.view.layoutSubtreeIfNeeded()
            fenetre = f
            connexion = c
            parDefaut = d
        }
        defer { fenetre?.close() }
        guard let connexion, let parDefaut else { Issue.record("modèles absents"); return }
        #expect(temps < 1, "les réglages ont mis \(temps) s à se construire")
        #expect(fenetre?.isVisible == false)
        #expect(faux.surLeFilPrincipal == 0)
        #expect(connexion.isOn == false && connexion.isUnavailable, "inconnu : éteint et grisé")
        #expect(parDefaut.isDefault == nil, "inconnu")

        faux.ouvrir()
        await attendre { !connexion.isUnavailable && parDefaut.isDefault != nil }
        #expect(connexion.isOn == true && !connexion.isUnavailable)
        #expect(parDefaut.isDefault == true)
        #expect(faux.surLeFilPrincipal == 0)
    }

    /// Créer le modèle et lire ce que montre l'interrupteur n'appelle jamais macOS.
    @Test func lireNAppelleJamaisMacOS() {
        let faux = FauxMacOS(bloque: false)
        let connexion = LoginItemSwitch(backend: faux.connexion)
        let parDefaut = DefaultAppStatus(backend: faux.appParDefaut)
        for _ in 0..<50 {
            _ = connexion.isOn
            _ = connexion.isUnavailable
            _ = connexion.requiresApproval
            _ = connexion.error
            _ = parDefaut.isDefault
        }
        #expect(faux.lectures == 0)
    }

    @Test func connexionUneSeuleLectureALaFois() async {
        let faux = FauxMacOS(statut: .notRegistered, bloque: true)
        let connexion = LoginItemSwitch(backend: faux.connexion)
        let temps = duree { for _ in 0..<5 { connexion.refresh() } }
        #expect(temps < 0.2)
        #expect(connexion.isUnavailable)
        faux.ouvrir()
        await attendre { !connexion.isUnavailable }
        #expect(faux.lectures == 1)
        #expect(connexion.isOn == false)
        #expect(faux.surLeFilPrincipal == 0)
    }

    /// Activer : le choix se voit tout de suite, grisé pendant l'écriture, puis l'état réel.
    @Test func connexionActiverHorsDuFilPrincipal() async {
        let faux = FauxMacOS(statut: .notRegistered, bloque: false)
        let connexion = LoginItemSwitch(backend: faux.connexion)
        connexion.refresh()
        await attendre { !connexion.isUnavailable }
        faux.fermer()
        let temps = duree { connexion.isOn = true }
        #expect(temps < 0.2, "activer a bloqué \(temps) s")
        #expect(connexion.isOn == true)
        #expect(connexion.isUnavailable)
        faux.ouvrir()
        await attendre { !connexion.isUnavailable }
        #expect(faux.ecritures == [true])
        #expect(connexion.isOn == true)
        #expect(connexion.error == nil)
        #expect(faux.surLeFilPrincipal == 0)

        connexion.isOn = false
        await attendre { !connexion.isUnavailable }
        #expect(faux.ecritures == [true, false])
        #expect(connexion.isOn == false)
    }

    /// macOS refuse : l'interrupteur revient à l'état réel et le message s'affiche.
    @Test func connexionErreur() async {
        let faux = FauxMacOS(statut: .notRegistered, bloque: false)
        faux.erreur = "Opération refusée"
        let connexion = LoginItemSwitch(backend: faux.connexion)
        connexion.refresh()
        await attendre { !connexion.isUnavailable }
        connexion.isOn = true
        await attendre { !connexion.isUnavailable }
        #expect(connexion.isOn == false)
        #expect(connexion.error == "Opération refusée")
        faux.erreur = nil
        connexion.isOn = true
        await attendre { !connexion.isUnavailable }
        #expect(connexion.isOn == true)
        #expect(connexion.error == nil, "le message s'efface quand ça marche")
    }

    /// macOS attend l'accord du propriétaire (System Settings › General › Login Items).
    @Test func connexionAttendLAccord() async {
        let faux = FauxMacOS(statut: .notRegistered, bloque: false)
        faux.apresInscription = .requiresApproval
        let connexion = LoginItemSwitch(backend: faux.connexion)
        connexion.refresh()
        await attendre { !connexion.isUnavailable }
        #expect(!connexion.requiresApproval)
        connexion.isOn = true
        await attendre { !connexion.isUnavailable }
        #expect(connexion.requiresApproval)
        #expect(connexion.isOn == false)
    }

    @Test func connexionPasDEcritureAvantLaReponseNiSansChangement() async {
        let faux = FauxMacOS(statut: .notRegistered, bloque: true)
        let connexion = LoginItemSwitch(backend: faux.connexion)
        connexion.isOn = true
        #expect(connexion.isOn == false, "jamais lu : pas d'écriture")
        #expect(connexion.isUnavailable, "jamais lu : grisé")
        connexion.refresh()
        connexion.isOn = true
        #expect(connexion.isOn == false)
        faux.ouvrir()
        await attendre { !connexion.isUnavailable }
        connexion.isOn = false
        #expect(!connexion.isUnavailable)
        #expect(faux.ecritures.isEmpty)
    }

    // MARK: App par défaut des .md

    @Test func appParDefautHorsDuFilPrincipal() async {
        let faux = FauxMacOS(parDefaut: false, bloque: true)
        let parDefaut = DefaultAppStatus(backend: faux.appParDefaut)
        let temps = duree { for _ in 0..<5 { parDefaut.refresh() } }
        #expect(temps < 0.2)
        #expect(parDefaut.isDefault == nil)
        faux.ouvrir()
        await attendre { parDefaut.isDefault != nil }
        #expect(parDefaut.isDefault == false)
        #expect(faux.surLeFilPrincipal == 0)
    }

    /// Une relecture demandée pendant une lecture (Make SuperDown the Default… vient de répondre) n'est pas
    /// perdue : une seule lecture à la fois, puis une seconde avec le nouvel état.
    @Test func appParDefautRelectureDemandeePendantUneLecture() async {
        let faux = FauxMacOS(parDefaut: false, bloque: true)
        let parDefaut = DefaultAppStatus(backend: faux.appParDefaut)
        parDefaut.refresh()
        faux.changerParDefaut(true)
        parDefaut.refresh()
        parDefaut.refresh()
        faux.ouvrir()
        await attendre { parDefaut.isDefault == true }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(parDefaut.isDefault == true)
        #expect(faux.lectures == 2, "une lecture, puis une seule relecture")
    }
}

/// Les mêmes liaisons que l'onglet General des réglages.
private struct ReglagesProbe: View {
    @Bindable var connexion: LoginItemSwitch
    var parDefaut: DefaultAppStatus
    var body: some View {
        Form {
            Toggle("Open SuperDown when you log in", isOn: $connexion.isOn)
                .disabled(connexion.isUnavailable)
            if parDefaut.isDefault == true {
                Text("SuperDown is the default app for .md files")
            } else {
                Button("Make SuperDown the Default for .md Files") {}
                    .disabled(parDefaut.isDefault == nil)
            }
        }
    }
}
