import Foundation
import Synchronization

/// Un drapeau d'arrêt partagé entre le fil principal et un travail en arrière-plan.
public final class StopFlag: Sendable {
    private let value = Atomic<Bool>(false)
    public init() {}
    public func set() { value.store(true, ordering: .relaxed) }
    public var isSet: Bool { value.load(ordering: .relaxed) }
}

/// Un travail long en arrière-plan (le parcours d'un Space) lancé à la demande, **jamais plus d'un à la fois**
/// (0.8.0 : chaque événement FSEvents en lançait un de plus, une dizaine tournaient ensemble).
///
/// - Les demandes sont regroupées : la première attend `delay`, celles qui suivent pendant ce temps n'ajoutent rien.
/// - Une demande pendant un travail n'en lance pas un autre : un seul travail de plus est fait à la fin, avec l'état
///   du moment (`make` est appelé au départ, pas à la demande).
/// - Après un travail, le suivant attend au moins `cooldown` fois sa durée : un Space très grand où des fichiers
///   changent sans arrêt n'occupe jamais un cœur entier (au plus 1 / (1 + cooldown) du temps d'un cœur).
/// - `cancel()` arrête le travail en cours (il lit `shouldStop`) et oublie la demande en attente ; un travail arrêté
///   n'est pas appliqué. La file libérée (fenêtre fermée) arrête aussi son travail.
@MainActor public final class ScanQueue<Result: Sendable> {
    /// Le travail, fait hors du fil principal ; il regarde souvent `shouldStop` et rend `nil` s'il s'arrête (ou s'il n'a
    /// rien à appliquer).
    public typealias Work = @Sendable (_ shouldStop: @escaping @Sendable () -> Bool) -> Result?

    public let delay: Duration
    public let cooldown: Double
    private let make: () -> Work?
    private let apply: (Result) -> Void

    private var requested = false
    /// Une demande `immediately` attend la fin du travail en cours : elle part dès sa fin, sans repos.
    private var urgent = false
    /// L'attente avant le prochain travail, et le travail en cours. Par la boucle d'événements principale (minuteur en
    /// mode commun, `CFRunLoopPerformBlock`) et non par des `Task` ni la file principale de Dispatch : ils passent aussi
    /// pendant une boucle imbriquée (feuille modale, attente des tests).
    private var timer: Timer?
    private var running = false
    private var stop: StopFlag?

    /// `make` : le travail à faire, fait au départ avec l'état du moment (`nil` : rien à faire). `apply` : son résultat,
    /// sur le fil principal.
    public init(delay: Duration = .milliseconds(500), cooldown: Double = 2, make: @escaping () -> Work?, apply: @escaping (Result) -> Void) {
        self.delay = delay
        self.cooldown = cooldown
        self.make = make
        self.apply = apply
    }

    isolated deinit {
        stop?.set()
        timer?.invalidate()
    }

    /// Un travail est en cours ou attendu.
    public var isBusy: Bool { timer != nil || running }
    /// Le nombre de travaux lancés (pour les tests).
    public private(set) var started = 0

    /// Demande un travail. `immediately` : sans attendre `delay` si rien n'est en cours (ouverture, geste de
    /// l'utilisateur) ; un travail en cours n'est jamais doublé.
    public func request(immediately: Bool = false) {
        requested = true
        if immediately { urgent = true }
        guard !running else { return }
        if immediately, timer != nil { timer?.invalidate(); timer = nil }
        guard timer == nil else { return }
        schedule(after: immediately ? .zero : delay)
    }

    /// Arrête le travail en cours et oublie la demande en attente.
    public func cancel() {
        requested = false
        urgent = false
        timer?.invalidate()
        timer = nil
        stop?.set()
    }

    /// Attend que rien ne soit plus en cours ni attendu (pour les tests).
    public func idle() async {
        while isBusy { try? await Task.sleep(for: .milliseconds(2)) }
    }

    private func schedule(after d: Duration) {
        let c = d.components
        let t = Timer(timeInterval: Double(c.seconds) + Double(c.attoseconds) / 1e18, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.timer = nil
                self.start()
            }
        }
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }

    private func start() {
        guard requested, !running else { return }
        requested = false
        urgent = false
        guard let work = make() else { return }
        let flag = StopFlag()
        stop = flag
        started += 1
        let began = ContinuousClock.now
        running = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = work { flag.isSet }
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
                MainActor.assumeIsolated { self?.finished(result, flag: flag, began: began) }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
    }

    private func finished(_ result: Result?, flag: StopFlag, began: ContinuousClock.Instant) {
        running = false
        if stop === flag { stop = nil }
        if !flag.isSet, let result { apply(result) }
        guard requested else { return }
        schedule(after: urgent ? .zero : max(delay, began.duration(to: .now) * cooldown))
    }
}
