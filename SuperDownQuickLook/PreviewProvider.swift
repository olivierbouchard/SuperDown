import AppKit
import QuickLookUI
import SuperDownEditor
import UniformTypeIdentifiers

/// L'aperçu Quick Look des fichiers markdown (Q152) : la barre d'espace du Finder montre la page mise en forme comme
/// dans SuperDown, en lecture seule. Aperçu « par données » : l'extension rend un PDF (`QuickLookPreview`, testé dans
/// le paquet) et Quick Look l'affiche ; aucune vue à nous, pas de WebKit, pas d'accès au réseau (bac à sable sans
/// `network.client` : une image du web ne peut pas être téléchargée, en plus du réglage `.never` du rendu).
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        let data = try await MainActor.run {
            // Clair ou sombre comme le Mac au moment de l'aperçu.
            let dark = NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return try QuickLookPreview.pdf(contentsOf: url, dark: dark)
        }
        return QLPreviewReply(dataOfContentType: .pdf, contentSize: QuickLookPreview.pageSize) { _ in data }
    }
}
