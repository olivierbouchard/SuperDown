import AppKit
import SuperDownCore

/// L'aperçu Quick Look d'un fichier markdown (Q152) : la barre d'espace du Finder montre la page mise en forme comme
/// dans l'éditeur, en lecture seule, en clair ou en sombre. L'extension `SuperDownQuickLook` n'appelle que
/// `pdf(contentsOf:dark:)` : un fichier donne un PDF, que Quick Look affiche lui-même (aperçu « par données » : pas de
/// vue à nous, pas de WebKit ; le processus de l'extension s'arrête une fois le PDF rendu).
///
/// Le rendu est celui de l'impression (`PrintPageView`) : une copie hors écran de l'éditeur, toute mise en forme,
/// les symboles markdown remplacés par des caractères sans dessin (ni copiés ni cherchés), les images locales lues
/// à côté du fichier. Les images du web ne sont jamais téléchargées (Q99, Q100) : un cadre gris le dit.
public enum QuickLookPreview {
    /// Au-delà, seul le début du fichier est montré, avec une mention en bas : comme l'ouverture rapide (ENR-10),
    /// l'aperçu reste rapide et léger quelle que soit la taille du fichier. 64 Ko : une quarantaine de pages de texte
    /// ordinaire, une centaine du markdown le plus chargé (motif S9 de l'audit : 0,5 à 0,6 s et ~55 Mo, mesuré en Release ;
    /// 256 Ko y prenaient 3 s et ~170 Mo).
    public nonisolated static let byteLimit = 64 * 1024
    /// Une page : la colonne de l'éditeur (720 pt) et ses marges de 48 pt, aux proportions d'une page US Letter.
    public nonisolated static let pageSize = CGSize(width: 816, height: 1056)
    nonisolated static let margin: CGFloat = 48
    nonisolated static let column: CGFloat = 720
    /// La place de la mention « seulement le début », sous le texte.
    nonisolated static let noticeHeight: CGFloat = 48

    /// Le texte à montrer : UTF-8 (marque d'ordre des octets retirée), comme l'app le lit ; `nil` si ce n'en est pas.
    /// Au-delà de `limit` octets, coupé à la dernière fin de ligne avant la limite (à défaut, entre deux caractères).
    public nonisolated static func excerpt(_ data: Data, limit: Int = byteLimit) -> (text: String, truncated: Bool)? {
        var bytes = data[...]
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        guard bytes.count > limit else { return String(data: bytes, encoding: .utf8).map { ($0, false) } }
        var end = bytes.startIndex + max(0, limit)
        if let newline = bytes[bytes.startIndex..<end].lastIndex(of: 10) {
            end = newline + 1
        } else {
            // Pas de fin de ligne : reculer tant que l'octet suivant continue un caractère (10xxxxxx).
            while end > bytes.startIndex, bytes[end] & 0xC0 == 0x80 { end -= 1 }
        }
        // Le reste du fichier doit aussi être de l'UTF-8 : un fichier binaire n'est pas aperçu, même long.
        guard let text = String(data: bytes[bytes.startIndex..<end], encoding: .utf8),
              validUTF8Prefix(Data(bytes[end...].prefix(4096))) else { return nil }
        return (text, true)
    }

    /// Le début de ces octets est-il de l'UTF-8 (un caractère coupé à la fin est permis) ?
    private nonisolated static func validUTF8Prefix(_ bytes: Data) -> Bool {
        for cut in 0...min(3, bytes.count) where String(data: bytes.dropLast(cut), encoding: .utf8) != nil { return true }
        return false
    }

    /// Le PDF de l'aperçu de ce fichier. Ne lit que les `limit` premiers octets (plus un peu, pour vérifier que c'est
    /// du texte) ; n'écrit rien.
    public static func pdf(contentsOf url: URL, dark: Bool, limit: Int = byteLimit) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        // La limite, la marque d'ordre des octets (3) et de quoi vérifier que la suite est du texte.
        let data = try handle.read(upToCount: limit + 3 + 4096) ?? Data()
        guard let found = excerpt(data, limit: limit) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        return pdf(text: found.text, documentURL: url, dark: dark, truncated: found.truncated)
    }

    /// Le texte lu pour une miniature du Finder : une feuille ne montre que le haut de sa première page.
    public nonisolated static let thumbnailByteLimit = 8 * 1024

    /// La miniature du Finder de ce fichier : le haut de la première page, toujours sur fond clair (une feuille, quel
    /// que soit le Mac), à la forme de la page, aussi grande que possible dans `maximumSize` (points), en pixels
    /// `scale` fois plus. Ne lit que les `limit` premiers octets ; n'écrit rien.
    public static func thumbnail(contentsOf url: URL, maximumSize: CGSize, scale: CGFloat,
                                 limit: Int = thumbnailByteLimit) throws -> CGImage {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 3 + 4096) ?? Data()
        guard let found = excerpt(data, limit: limit) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        let pages = pagesView(text: found.text, documentURL: url, dark: false, notice: nil)
        let size = thumbnailSize(fitting: maximumSize)
        guard let image = pages.image(page: 1, pixelsWide: max(1, Int((size.width * scale).rounded())),
                                      pixelsHigh: max(1, Int((size.height * scale).rounded()))) else {
            throw CocoaError(.fileReadUnknown)
        }
        return image
    }

    /// La taille (points) de la feuille dans `maximumSize`, à la forme de la page.
    public nonisolated static func thumbnailSize(fitting maximumSize: CGSize) -> CGSize {
        let k = min(maximumSize.width / pageSize.width, maximumSize.height / pageSize.height)
        return CGSize(width: pageSize.width * k, height: pageSize.height * k)
    }

    /// Le PDF d'un texte markdown, ses images cherchées à côté de `documentURL`.
    static func pdf(text: String, documentURL: URL?, dark: Bool, truncated: Bool) -> Data {
        pagesView(text: text, documentURL: documentURL, dark: dark,
                  notice: truncated ? localized("Preview shows only the beginning of this file.") : nil).pdf()
    }

    /// Les pages d'un texte markdown mis en forme hors écran.
    static func pagesView(text: String, documentURL: URL?, dark: Bool, notice: String?) -> QuickLookPagesView {
        let appearance: NSAppearance.Name = dark ? .darkAqua : .aqua
        let copy = EditorController(text: "", kind: documentURL.flatMap(DocumentKind.init(url:)) ?? .markdown)
        copy.textView.appearance = NSAppearance(named: appearance)
        copy.textView.isEditable = false
        copy.theme = EditorTheme(spellCheck: false, remoteImages: .never)
        copy.documentURL = documentURL
        // La colonne de 720 pt, avec les marges de 48 pt de la zone de texte (`MarkdownTextView.setFrameSize`).
        copy.textView.setFrameSize(NSSize(width: column + 2 * margin, height: pageSize.height))
        copy.replaceAll(with: text)
        copy.finishStyling()
        copy.removeHiddenGlyphs()
        copy.textView.textLayoutManager?.textSelections = []
        let content = PrintPageView(copy: copy, width: column, pageHeight: pageSize.height - 2 * margin, appearance: appearance)
        return QuickLookPagesView(content: content, notice: notice)
    }

    private static func localized(_ key: String) -> String { NSLocalizedString(key, bundle: .module, comment: "") }
}

/// Les pages de l'aperçu, les unes sous les autres : chacune peint le fond de l'éditeur sur toute la page (marges
/// comprises : en sombre, pas de bord blanc), puis sa part du texte (`PrintPageView`, coupée entre deux lignes).
final class QuickLookPagesView: NSView {
    let content: PrintPageView
    let notice: String?
    /// La part du texte de chaque page (dans le repère de `content`).
    let slices: [ClosedRange<CGFloat>]
    /// La page de la mention « seulement le début » et sa hauteur dans la page.
    let noticeTop: (page: Int, y: CGFloat)?

    override var isFlipped: Bool { true }

    init(content: PrintPageView, notice: String?) {
        self.content = content
        self.notice = notice
        let tops = content.pageTops
        var slices: [ClosedRange<CGFloat>] = []
        for (i, top) in tops.enumerated() {
            let end = i + 1 < tops.count ? tops[i + 1] : content.contentHeight
            slices.append(top...max(top, end))
        }
        self.slices = slices
        let page = QuickLookPreview.pageSize.height
        let room = page - 2 * QuickLookPreview.margin
        if notice != nil, let last = slices.last {
            let used = last.upperBound - last.lowerBound
            noticeTop = used + QuickLookPreview.noticeHeight <= room
                ? (slices.count - 1, QuickLookPreview.margin + used)
                : (slices.count, QuickLookPreview.margin)
        } else {
            noticeTop = nil
        }
        let count = max(slices.count, (noticeTop?.page ?? 0) + 1)
        super.init(frame: NSRect(x: 0, y: 0, width: QuickLookPreview.pageSize.width, height: CGFloat(count) * page))
        appearance = content.drawingAppearance
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    var pageCount: Int { Int((bounds.height / QuickLookPreview.pageSize.height).rounded()) }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee = NSRange(location: 1, length: pageCount)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        let h = QuickLookPreview.pageSize.height
        return NSRect(x: 0, y: CGFloat(min(max(page - 1, 0), pageCount - 1)) * h, width: bounds.width, height: h)
    }

    /// Le PDF, une page après l'autre. `NSPrintOperation.pdfOperation` ne coupe pas en pages (une seule page haute
    /// comme tout le document) ; une impression vers un fichier en écrirait un sur le disque. Ici, chaque page est
    /// dessinée comme AppKit dessine une vue retournée : repère y vers le bas, contexte marqué `flipped`.
    func pdf() -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: QuickLookPreview.pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        for page in 1...pageCount {
            let rect = rectForPage(page)
            context.beginPDFPage(nil)
            context.saveGState()
            context.translateBy(x: 0, y: rect.height)
            context.scaleBy(x: 1, y: -1)
            context.translateBy(x: 0, y: -rect.minY)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            draw(rect)
            NSGraphicsContext.restoreGraphicsState()
            context.restoreGState()
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// Une page en image de `pixelsWide` × `pixelsHigh` pixels (la miniature du Finder), dessinée comme une page du PDF.
    func image(page: Int, pixelsWide: Int, pixelsHigh: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixelsWide, height: pixelsHigh, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = rectForPage(page)
        context.scaleBy(x: CGFloat(pixelsWide) / rect.width, y: CGFloat(pixelsHigh) / rect.height)
        context.translateBy(x: 0, y: rect.height)
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: 0, y: -rect.minY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(rect)
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let size = QuickLookPreview.pageSize
        let margin = QuickLookPreview.margin
        content.drawingAppearance.performAsCurrentDrawingAppearance {
            for i in 0..<pageCount {
                let page = NSRect(x: 0, y: CGFloat(i) * size.height, width: size.width, height: size.height)
                guard page.intersects(dirtyRect) else { continue }
                EditorTheme.pageBackground.setFill()
                page.fill()
                if i < slices.count {
                    let slice = slices[i]
                    context.saveGState()
                    // Rien d'une autre page ne déborde dans celle-ci (une ligne coupée par la page suivante).
                    context.clip(to: CGRect(x: 0, y: page.minY + margin, width: size.width, height: slice.upperBound - slice.lowerBound))
                    context.translateBy(x: margin, y: page.minY + margin - slice.lowerBound)
                    content.draw(NSRect(x: -margin, y: slice.lowerBound, width: size.width, height: slice.upperBound - slice.lowerBound))
                    context.restoreGState()
                }
                if let notice, let n = noticeTop, n.page == i {
                    let font = NSFont.systemFont(ofSize: 13)
                    let italic = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
                    let text = NSAttributedString(string: notice, attributes: [.font: italic, .foregroundColor: NSColor.secondaryLabelColor])
                    text.draw(at: CGPoint(x: margin, y: page.minY + n.y + 16))
                }
            }
        }
    }
}
