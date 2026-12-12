// Sonde de fluidité des bancs (SUR LE SECOND MAC) : regarde une fenêtre par ScreenCaptureKit, qui ne livre une image
// que quand la fenêtre a vraiment changé à l'écran.
//   images defile <fenêtre> <secondes> <x> <y>
//        → fait défiler sous (x, y) par petits pas (4 px toutes les 16 ms, comme un geste continu) et compte les images
//          composées : par seconde, intervalles moyen / p95 / max, et « à-coups » (intervalle > 1,5 image de l'écran)
//   images frappe <fenêtre> <touches>
//        → tape « a » une touche à la fois (toutes les 150 ms) et mesure le délai entre la touche et la première image
//          changée qui suit : médiane, p95, max (ms)
// Sortie : une ligne « clé=valeur ».
import AppKit
import ScreenCaptureKit
import CoreMedia

let a = CommandLine.arguments
func now() -> Double { CFAbsoluteTimeGetCurrent() }
func sortie(_ t: String) -> Never { FileHandle.standardError.write(Data((t + "\n").utf8)); exit(1) }
func quantile(_ v: [Double], _ q: Double) -> Double {
    guard !v.isEmpty else { return 0 }
    let s = v.sorted()
    return s[min(s.count - 1, Int((Double(s.count - 1) * q).rounded()))]
}

final class Recepteur: NSObject, SCStreamOutput, SCStreamDelegate {
    private let verrou = NSLock()
    private var temps: [Double] = []
    private var premier = true
    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let info = arr.first, let st = info[.status] as? Int, SCFrameStatus(rawValue: st) == .complete else { return }
        verrou.lock(); defer { verrou.unlock() }
        if premier { premier = false; return } // la première image est la fenêtre entière, pas un changement
        temps.append(now())
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { sortie("capture arrêtée : \(error)") }
    var images: [Double] { verrou.lock(); defer { verrou.unlock() }; return temps }
}

func touche(_ code: CGKeyCode) {
    for bas in [true, false] {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: bas)
        e?.flags = []
        e?.post(tap: .cghidEventTap)
    }
}
func molette(_ dy: Int32, _ p: CGPoint) {
    let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0)
    e?.location = p
    e?.post(tap: .cghidEventTap)
}

guard a.count >= 4, let wid = CGWindowID(a[2]) else { sortie("usage : images defile|frappe <fenêtre> …") }
_ = NSApplication.shared // ScreenCaptureKit exige la connexion au serveur de fenêtres
let hz = Double(NSScreen.main?.maximumFramesPerSecond ?? 60)
let r = Recepteur()
let sem = DispatchSemaphore(value: 0)
var erreur: String?
var resultat = ""
Task {
    do {
        let contenu = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let w = contenu.windows.first(where: { $0.windowID == wid }) else { erreur = "fenêtre \(wid) introuvable"; sem.signal(); return }
        let cfg = SCStreamConfiguration()
        cfg.width = Int(w.frame.width * 2); cfg.height = Int(w.frame.height * 2)
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 240)
        cfg.queueDepth = 8
        cfg.showsCursor = false
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        let s = SCStream(filter: SCContentFilter(desktopIndependentWindow: w), configuration: cfg, delegate: r)
        try s.addStreamOutput(r, type: .screen, sampleHandlerQueue: DispatchQueue(label: "images"))
        try await s.startCapture()
        try await Task.sleep(nanoseconds: 500_000_000)
        let depart = r.images.count
        switch a[1] {
        case "defile":
            let secondes = Double(a[3]) ?? 8
            let p = CGPoint(x: Double(a[4]) ?? 0, y: Double(a[5]) ?? 0)
            let t0 = now()
            while now() - t0 < secondes {
                molette(-4, p)
                try await Task.sleep(nanoseconds: 16_000_000)
            }
            try await Task.sleep(nanoseconds: 200_000_000)
            let t = Array(r.images.dropFirst(depart)).filter { $0 <= t0 + secondes }
            let iv = zip(t.dropFirst(), t).map { $0 - $1 }
            let seuil = 1.5 / hz
            resultat = String(format: "ecran_hz=%.0f images=%d par_s=%.1f intervalle_moyen_ms=%.1f p95_ms=%.1f max_ms=%.1f a_coups=%d",
                              hz, t.count, Double(t.count) / secondes,
                              iv.isEmpty ? 0 : iv.reduce(0, +) / Double(iv.count) * 1000,
                              quantile(iv, 0.95) * 1000, (iv.max() ?? 0) * 1000, iv.filter { $0 > seuil }.count)
        case "frappe":
            let n = Int(a[3]) ?? 30
            var delais: [Double] = []
            var perdues = 0
            for _ in 0..<n {
                let avant = r.images.count
                let t0 = now()
                touche(0) // « a »
                var vu: Double?
                while now() - t0 < 0.5 {
                    let im = r.images
                    if im.count > avant, let premiere = im.dropFirst(avant).first(where: { $0 >= t0 }) { vu = premiere; break }
                    try await Task.sleep(nanoseconds: 1_000_000)
                }
                if let vu { delais.append(vu - t0) } else { perdues += 1 }
                try await Task.sleep(nanoseconds: 150_000_000)
            }
            resultat = String(format: "ecran_hz=%.0f touches=%d mediane_ms=%.1f p95_ms=%.1f max_ms=%.1f sans_image=%d",
                              hz, n, quantile(delais, 0.5) * 1000, quantile(delais, 0.95) * 1000, (delais.max() ?? 0) * 1000, perdues)
        default:
            erreur = "mode inconnu : \(a[1])"
        }
        try await s.stopCapture()
    } catch { erreur = "\(error)" }
    sem.signal()
}
sem.wait()
if let erreur { sortie(erreur) }
print(resultat)
