import AppKit
import QuickLookThumbnailing
import SuperDownEditor

/// Les miniatures des fichiers markdown dans le Finder (2026-12-10) : le haut de la première page, mise en forme comme
/// dans SuperDown, sur fond clair comme une feuille. L'image vient de `QuickLookPreview.thumbnail` (testé dans le
/// paquet) ; pas de WebKit, pas de réseau, seulement les premiers Ko du fichier lus.
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest,
                                   _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        let url = request.fileURL
        let maximumSize = request.maximumSize
        let scale = request.scale
        Task { @MainActor in
            do {
                let image = try QuickLookPreview.thumbnail(contentsOf: url, maximumSize: maximumSize, scale: scale)
                let size = QuickLookPreview.thumbnailSize(fitting: maximumSize)
                let reply = QLThumbnailReply(contextSize: size) { context in
                    context.draw(image, in: CGRect(origin: .zero, size: size))
                    return true
                }
                handler(reply, nil)
            } catch {
                handler(nil, error)
            }
        }
    }
}
