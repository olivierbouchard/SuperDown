import AppKit
import SwiftUI
import Testing
@testable import SuperDownSpace

/// Faux macOS des notifications : ce qu'il répond, combien de fois on l'appelle, et si c'est sur le fil principal.
/// `fermer` le fait attendre jusqu'à `ouvrir`, comme un macOS qui tarde ou une personne qui n'a pas encore répondu ;
/// l'attente ne bloque aucun fil, sinon les autres tests, lancés en même temps, la ralentiraient.
private nonisolated final class FauxNotifications: @unchecked Sendable {
    private let verrou = NSLock()
    private var ouverte = true
    private var _etat: NotificationPermission.Status
    private var _lectures = 0, _demandes = 0, _essais = 0, _surLeFilPrincipal = 0
    /// La réponse de la personne à la demande, et l'erreur d'un envoi.
    var reponse: NotificationPermission.Status = .allowed
    var erreur: String?

    init(_ etat: NotificationPermission.Status) { _etat = etat }

    var etat: NotificationPermission.Status {
        get { verrou.withLock { _etat } }
        set { verrou.withLock { _etat = newValue } }
    }
    var lectures: Int { verrou.withLock { _lectures } }
    var demandes: Int { verrou.withLock { _demandes } }
    var essais: Int { verrou.withLock { _essais } }
    var surLeFilPrincipal: Int { verrou.withLock { _surLeFilPrincipal } }
    func fermer() { verrou.withLock { ouverte = false } }
    func ouvrir() { verrou.withLock { ouverte = true } }

    private func noteLeFil() { verrou.withLock { if Thread.isMainThread { _surLeFilPrincipal += 1 } } }
    private func attendre() async {
        noteLeFil()
        while !verrou.withLock({ ouverte }) { try? await Task.sleep(for: .milliseconds(5)) }
    }

    var macOS: NotificationPermission.Backend {
        NotificationPermission.Backend(
            status: { [self] in
                let lu = etat // lu avant l'attente : une réponse peut arriver déjà périmée
                verrou.withLock { _lectures += 1 }
                await attendre()
                return lu
            },
            request: { [self] in
                verrou.withLock { _demandes += 1 }
                await attendre()
                etat = reponse
                return erreur
            },
            sendTest: { [self] in
                verrou.withLock { _essais += 1 }
                await attendre()
                return erreur
            }
        )
    }
}

private func attendre(_ condition: () -> Bool) async {
    let fin = Date().addingTimeInterval(60) // la suite complète occupe longtemps le fil principal
    while !condition(), Date() < fin { try? await Task.sleep(for: .milliseconds(10)) }
}

/// L'état des notifications dans l'onglet Updates (décision du propriétaire, 2026-12-20).
@MainActor @Suite struct EtatDesNotificationsTests {

    // MARK: Lire l'état

    @Test(arguments: [NotificationPermission.Status.notAsked, .denied, .allowed, .silent])
    func litLEtatHorsDuFilPrincipal(_ etat: NotificationPermission.Status) async {
        let faux = FauxNotifications(etat)
        faux.fermer()
        let permission = NotificationPermission(backend: faux.macOS)
        let debut = Date()
        permission.refresh()
        #expect(Date().timeIntervalSince(debut) < 0.2, "la lecture a bloqué")
        #expect(permission.status == nil, "inconnu tant que macOS n'a pas répondu")
        faux.ouvrir()
        await attendre { permission.status != nil }
        #expect(permission.status == etat)
        #expect(faux.surLeFilPrincipal == 0)
    }

    /// L'état change pendant une lecture : relu une fois de plus, jamais laissé périmé.
    @Test func unChangementPendantUneLectureNEstPasPerdu() async {
        let faux = FauxNotifications(.denied)
        faux.fermer()
        let permission = NotificationPermission(backend: faux.macOS)
        permission.refresh()
        await attendre { faux.lectures == 1 }
        faux.etat = .allowed
        for _ in 0..<5 { permission.refresh() }
        faux.ouvrir()
        await attendre { permission.status == .allowed }
        #expect(permission.status == .allowed)
        #expect(faux.lectures == 2)
    }

    // MARK: Demander et essayer

    @Test(arguments: [NotificationPermission.Status.allowed, .denied])
    func demanderPuisRelire(_ reponse: NotificationPermission.Status) async {
        let faux = FauxNotifications(.notAsked)
        faux.reponse = reponse
        let permission = NotificationPermission(backend: faux.macOS)
        permission.refresh()
        await attendre { permission.status == .notAsked }
        faux.fermer()
        for _ in 0..<3 { permission.request() }
        #expect(permission.isAsking, "la question de macOS est ouverte")
        faux.ouvrir()
        await attendre { permission.status == reponse }
        #expect(permission.status == reponse)
        #expect(!permission.isAsking)
        #expect(faux.demandes == 1, "une seule demande, même après trois clics")
        #expect(faux.surLeFilPrincipal == 0)
    }

    @Test func notificationDEssai() async {
        let faux = FauxNotifications(.allowed)
        let permission = NotificationPermission(backend: faux.macOS)
        permission.sendTest()
        await attendre { permission.status == .allowed }
        #expect(faux.essais == 1)
        #expect(permission.error == nil)
        #expect(faux.surLeFilPrincipal == 0)
        faux.erreur = "refusé par macOS"
        permission.sendTest()
        await attendre { permission.error != nil }
        #expect(permission.error == "refusé par macOS", "un envoi raté se voit")
        faux.erreur = nil
        permission.sendTest()
        await attendre { permission.error == nil }
        #expect(permission.error == nil, "l'erreur s'efface au succès suivant")
    }

    // MARK: Ce que montre l'onglet

    @Test func unBoutonParEtat() {
        #expect(NotificationPermission.Status.notAsked.actions == [.request])
        #expect(NotificationPermission.Status.denied.actions == [.openSettings])
        #expect(NotificationPermission.Status.allowed.actions == [.sendTest])
        #expect(NotificationPermission.Status.silent.actions == [.sendTest, .openSettings])
    }

    /// Relu à l'ouverture de l'onglet, au retour dans l'app et quand la fenêtre redevient active.
    @Test func reluQuandLaFenetreRedevientActive() async {
        let faux = FauxNotifications(.denied)
        let permission = NotificationPermission(backend: faux.macOS)
        let hote = NSHostingController(rootView: NotificationPermissionRow(permission: permission))
        let fenetre = NSWindow(contentViewController: hote)
        fenetre.isReleasedWhenClosed = false
        defer { fenetre.close() }
        fenetre.layoutIfNeeded()
        await attendre { permission.status == .denied }
        #expect(permission.status == .denied, "lu à l'ouverture")
        for (nom, objet, etat) in [(NSApplication.didBecomeActiveNotification, NSApp as Any?, NotificationPermission.Status.allowed),
                                   (NSWindow.didBecomeKeyNotification, fenetre, .silent)] {
            faux.etat = etat
            NotificationCenter.default.post(name: nom, object: objet)
            await attendre { permission.status == etat }
            #expect(permission.status == etat, "\(nom.rawValue)")
        }
    }

    @Test func lienVersLesReglagesDeCetteApp() {
        #expect(NotificationPermission.settingsURL(bundleID: "a.b.c")?.absoluteString
            == "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=a.b.c")
    }

    /// Chaque texte de la ligne existe en français, et nomme Réglages Système en français.
    @Test func textesEnFrancais() throws {
        let chemin = try #require(Bundle.module.path(forResource: "fr", ofType: "lproj").flatMap(Bundle.init(path:)))
        let etats = [NotificationPermission.Status.notAsked, .denied, .allowed, .silent]
        let cles = etats.flatMap { [$0.message] + $0.actions.map(\.title) }
            + [NotificationPermissionRow.askingHint, NotificationPermission.testBody]
        for cle in cles {
            let texte = chemin.localizedString(forKey: cle, value: "absent", table: nil)
            #expect(texte != "absent" && texte != cle, "\(cle)")
            #expect(cle.contains("System Settings") == texte.contains("Réglages Système"), "\(texte)")
        }
    }
}
