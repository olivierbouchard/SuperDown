// Capture des fenêtres d'une app, SUR LE SECOND MAC (bancs, captures du README) : la fenêtre principale et ce qui
// s'ouvre par-dessus (menu « / », bulles, panneaux), réunis en une seule image, fond transparent, sans ombre, à la
// résolution de l'écran. `screencapture -l` ne prend qu'une fenêtre : le menu « / » (un NSPanel) en manquerait.
//   composer <identifiant de l'app> <sortie.png> [titre]
//        → sans titre : la plus grande fenêtre de l'app et celles qui la touchent ; avec un titre : cette fenêtre seule
// Il faut l'Enregistrement de l'écran pour le processus qui le lance (sshd-keygen-wrapper par SSH).
import AppKit
import ScreenCaptureKit
import UniformTypeIdentifiers

let a = CommandLine.arguments
func sortie(_ t: String) -> Never { FileHandle.standardError.write(Data((t + "\n").utf8)); exit(1) }
guard a.count == 3 || a.count == 4 else { sortie("usage : composer <identifiant> <sortie.png> [titre]") }
let (identifiant, chemin) = (a[1], a[2])
let titre = a.count == 4 ? a[3] : nil
_ = NSApplication.shared // ScreenCaptureKit exige la connexion au serveur de fenêtres

let sem = DispatchSemaphore(value: 0)
var erreur: String?
Task {
    defer { sem.signal() }
    do {
        let contenu = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let siennes = contenu.windows.filter {
            $0.owningApplication?.bundleIdentifier == identifiant && $0.isOnScreen && $0.frame.width > 8 && $0.frame.height > 8
        }
        let choisies: [SCWindow]
        if let titre {
            choisies = siennes.filter { $0.title == titre }
        } else if let principale = siennes.filter({ $0.windowLayer == 0 }).max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) {
            // Les panneaux qui touchent la fenêtre principale (le menu « / » est posé sous le curseur, dans la fenêtre).
            choisies = siennes.filter { $0 === principale || ($0.windowLayer != 0 && $0.frame.intersects(principale.frame)) }
        } else { choisies = [] }
        guard !choisies.isEmpty else { erreur = "aucune fenêtre de \(identifiant)\(titre.map { " nommée « \($0) »" } ?? "") à l'écran"; return }
        let cadre = choisies.reduce(CGRect.null) { $0.union($1.frame) }
        guard let ecran = contenu.displays.first(where: { $0.frame.contains(CGPoint(x: cadre.midX, y: cadre.midY)) }) else {
            erreur = "fenêtre hors des écrans"; return
        }
        let filtre = SCContentFilter(display: ecran, including: choisies)
        let reglage = SCStreamConfiguration()
        let echelle = CGFloat(filtre.pointPixelScale)
        reglage.sourceRect = cadre.offsetBy(dx: -ecran.frame.minX, dy: -ecran.frame.minY)
        reglage.width = Int((cadre.width * echelle).rounded())
        reglage.height = Int((cadre.height * echelle).rounded())
        reglage.showsCursor = false
        reglage.backgroundColor = .clear
        reglage.ignoreShadowsDisplay = true
        reglage.captureResolution = .best
        let image = try await SCScreenshotManager.captureImage(contentFilter: filtre, configuration: reglage)
        guard let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: chemin) as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            erreur = "impossible d'écrire \(chemin)"; return
        }
        CGImageDestinationAddImage(dest, image, nil)
        if !CGImageDestinationFinalize(dest) { erreur = "écriture de \(chemin) échouée" }
    } catch { erreur = "\(error)" }
}
sem.wait()
if let erreur { sortie(erreur) }
