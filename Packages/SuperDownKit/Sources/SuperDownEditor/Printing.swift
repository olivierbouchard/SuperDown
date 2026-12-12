import AppKit
import ImageIO
import SuperDownCore

/// Où couper les pages à l'impression : jamais au milieu d'une ligne.
nonisolated enum PrintPagination {
    /// Le haut de chaque page. `lines` : le haut et le bas de chaque ligne, dans l'ordre du texte ; `pageHeight` : la
    /// hauteur de texte d'une page. Une ligne qui passerait la fin d'une page commence la suivante ; une ligne plus
    /// haute qu'une page entière (grande image, long tableau) est coupée, faute de mieux.
    static func pageTops(lines: [ClosedRange<CGFloat>], pageHeight: CGFloat) -> [CGFloat] {
        guard pageHeight > 0 else { return [0] }
        var tops: [CGFloat] = [0]
        for line in lines {
            var top = tops[tops.count - 1]
            while line.upperBound > top + pageHeight + 0.5 {
                // La ligne commence plus bas que le haut de la page : elle ouvre la page suivante, entière.
                top = line.lowerBound > top + 0.5 ? line.lowerBound : top + pageHeight
                tops.append(top)
            }
        }
        return tops
    }
}

/// Un tableau plus large que la colonne, réduit à l'impression (Q142) : ses lignes, de `top` à `bottom` dans la mise
/// en page de la copie, sont dessinées à l'échelle `scale` depuis le bord gauche du tableau (`left`, dans le repère
/// du conteneur de texte) ; tout ce qui suit remonte d'autant.
nonisolated struct PrintShrink: Equatable {
    var top: CGFloat
    var bottom: CGFloat
    var scale: CGFloat
    var left: CGFloat
    /// La hauteur gagnée.
    var saved: CGFloat { (bottom - top) * (1 - scale) }
}

/// Passe des hauteurs de la mise en page (tableaux en pleine taille) à celles de la page imprimée (tableaux réduits),
/// et retour. `shrinks` : dans l'ordre du texte, sans chevauchement.
nonisolated struct PrintShrinkMap {
    let shrinks: [PrintShrink]
    /// La hauteur gagnée avant chaque tableau réduit.
    private let before: [CGFloat]

    init(_ shrinks: [PrintShrink]) {
        self.shrinks = shrinks
        var total: CGFloat = 0
        before = shrinks.map { s in
            defer { total += s.saved }
            return total
        }
    }

    /// Le dernier tableau qui commence avant `y` (recherche par dichotomie).
    private func last(before y: CGFloat, top: (Int) -> CGFloat) -> Int? {
        var lo = 0, hi = shrinks.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if top(mid) < y { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 ? lo - 1 : nil
    }

    /// Le tableau réduit qui contient la hauteur `y` de la mise en page.
    func shrink(at y: CGFloat) -> PrintShrink? {
        guard let i = last(before: y + 0.001, top: { shrinks[$0].top }), y < shrinks[i].bottom else { return nil }
        return shrinks[i]
    }

    /// Mise en page → page imprimée.
    func printed(_ y: CGFloat) -> CGFloat {
        guard let i = last(before: y, top: { shrinks[$0].top }) else { return y }
        let s = shrinks[i]
        if y < s.bottom { return s.top - before[i] + (y - s.top) * s.scale }
        return y - before[i] - s.saved
    }

    /// Page imprimée → mise en page.
    func laidOut(_ y: CGFloat) -> CGFloat {
        guard let i = last(before: y, top: { shrinks[$0].top - before[$0] }) else { return y }
        let s = shrinks[i]
        let top = s.top - before[i]
        if y < top + (s.bottom - s.top) * s.scale { return s.top + (y - top) / s.scale }
        return y + before[i] + s.saved
    }
}

/// La page telle qu'elle s'imprime : une copie hors écran de l'éditeur (`EditorController.makePrintView`), toute en
/// forme et toute mise en page, dessinée en apparence claire, sans curseur, sélection, poignées ni boutons. Elle
/// dessine les blocs de TextKit un par un (`NSTextLayoutFragment.draw`) : TextKit 2 ne dessine d'ordinaire que la
/// partie visible de la zone de texte.
public final class PrintPageView: NSView {
    /// L'éditeur copié : il tient le texte en forme et sa mise en page le temps de l'impression.
    let copy: EditorController
    /// Le décalage de la colonne de texte dans la page (colonne centrée si la page est plus large que 720 pt).
    let columnX: CGFloat
    /// La hauteur de texte d'une page, dans le repère de la vue.
    let pageHeight: CGFloat
    /// Le haut et le bas de chaque ligne, et le haut de chaque page.
    let lineBoxes: [ClosedRange<CGFloat>]
    let pageTops: [CGFloat]
    let contentHeight: CGFloat
    /// Les tableaux plus larges que la colonne, réduits pour tenir dans la page (Q142), et le passage des hauteurs de
    /// la mise en page à celles de la page imprimée. Les hauteurs de `lineBoxes`, `pageTops` et `contentHeight` sont
    /// celles de la page imprimée.
    let shrinkMap: PrintShrinkMap
    var shrinks: [PrintShrink] { shrinkMap.shrinks }

    public override var isFlipped: Bool { true }

    /// L'apparence du dessin : claire pour le papier ; claire ou sombre pour l'aperçu Quick Look (`QuickLookPreview`).
    let drawingAppearance: NSAppearance

    init(copy: EditorController, width: CGFloat, pageHeight: CGFloat, appearance: NSAppearance.Name = .aqua) {
        self.copy = copy
        self.pageHeight = pageHeight
        drawingAppearance = NSAppearance(named: appearance) ?? NSAppearance(named: .aqua)!
        let container = copy.textView.textContainer?.size.width ?? width
        columnX = max(0, ((width - container) / 2).rounded())
        var boxes: [ClosedRange<CGFloat>] = []
        var bottom: CGFloat = 0
        var shrinks: [PrintShrink] = []
        // Le tableau en cours (sa grille, commune à ses lignes) et son échelle (1 : il tient dans la colonne).
        var table: (grid: TableGrid, scale: CGFloat)?
        if let lm = copy.textView.textLayoutManager {
            lm.ensureLayout(for: lm.documentRange)
            lm.enumerateTextLayoutFragments(from: lm.documentRange.location, options: [.ensuresLayout]) { f in
                let block = f as? BlockLayoutFragment
                let frame = block?.unshiftedFrame ?? f.layoutFragmentFrame
                let d = block?.decoration
                // Un tableau plus large que la colonne : réduit pour tenir dans sa largeur visible, puis montré en
                // entier (sans défilement ni barre).
                if let g = d?.table?.grid, let block {
                    if table?.grid !== g {
                        var scale: CGFloat = 1
                        if let v = block.tableViewport, v.content > v.visible, v.visible > 0 { scale = v.visible / v.content }
                        table = (g, scale)
                        g.printsWhole = true
                        if scale < 1 {
                            shrinks.append(PrintShrink(top: frame.minY, bottom: frame.maxY, scale: scale,
                                                       left: block.tableViewport?.left ?? 0))
                        }
                    } else if let t = table, t.scale < 1 {
                        shrinks[shrinks.count - 1].bottom = frame.maxY
                    }
                }
                // Un bloc sans tableau ne finit pas le tableau en cours : la ligne `|---|` cachée en est un, entre l'en-tête
                // et le corps. Une grille n'appartient qu'à un tableau : le suivant en a une autre.
                // Une image, une équation en bloc ou une ligne de tableau ne se coupent pas : tout le bloc d'un coup.
                if d?.image != nil || d?.equation != nil || d?.table != nil || f.textLineFragments.count <= 1 {
                    boxes.append(frame.minY...max(frame.minY, frame.maxY))
                } else {
                    for line in f.textLineFragments {
                        let b = line.typographicBounds
                        boxes.append((frame.minY + b.minY)...(frame.minY + max(b.minY, b.maxY)))
                    }
                }
                bottom = max(bottom, frame.maxY)
                return true
            }
        }
        let map = PrintShrinkMap(shrinks)
        shrinkMap = map
        if !shrinks.isEmpty {
            boxes = boxes.map { b in
                let top = map.printed(b.lowerBound)
                return top...max(top, map.printed(b.upperBound))
            }
            bottom = map.printed(bottom)
        }
        lineBoxes = boxes
        pageTops = PrintPagination.pageTops(lines: boxes, pageHeight: pageHeight)
        contentHeight = max(bottom, (pageTops.last ?? 0) + 1)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: contentHeight))
        self.appearance = drawingAppearance
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    public override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee = NSRange(location: 1, length: pageTops.count)
        return true
    }

    public override func rectForPage(_ page: Int) -> NSRect {
        let i = min(max(page - 1, 0), pageTops.count - 1)
        let top = pageTops[i]
        let end = i + 1 < pageTops.count ? pageTops[i + 1] : contentHeight
        return NSRect(x: 0, y: top, width: bounds.width, height: max(1, end - top))
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let lm = copy.textView.textLayoutManager else { return }
        // Le papier est blanc : en mode sombre aussi, les couleurs sont celles du mode clair (sauf l'aperçu en sombre).
        drawingAppearance.performAsCurrentDrawingAppearance {
            var images: [(CGRect, ImageDisplay)] = []
            // `dirtyRect` est dans la page imprimée ; la mise en page de la copie a les tableaux en pleine taille.
            let map = shrinkMap
            let minY = map.laidOut(dirtyRect.minY), maxY = map.laidOut(dirtyRect.maxY)
            // Depuis le bloc du haut de la page (un peu avant : une équation dépasse au-dessus de sa ligne), pas depuis
            // le début du document à chaque page.
            let start = lm.textLayoutFragment(for: CGPoint(x: 0, y: max(0, minY - 40)))?.rangeInElement.location
            lm.enumerateTextLayoutFragments(from: start ?? lm.documentRange.location, options: []) { f in
                let frame = f.layoutFragmentFrame
                if frame.minY > maxY { return false }
                // Où le bloc se dessine sur la page imprimée : remonté sous les tableaux réduits, réduit dans l'un d'eux.
                var transform = CGAffineTransform(translationX: 0, y: map.printed(frame.minY) - frame.minY)
                if let s = map.shrink(at: frame.minY) {
                    let x = columnX + s.left
                    transform = CGAffineTransform(translationX: x, y: map.printed(s.top))
                        .scaledBy(x: s.scale, y: s.scale).translatedBy(x: -x, y: -s.top)
                }
                let surface = f.renderingSurfaceBounds.offsetBy(dx: columnX + frame.minX, dy: frame.minY).applying(transform)
                let box = frame.offsetBy(dx: columnX, dy: 0).applying(transform)
                guard surface.intersects(dirtyRect) || box.intersects(dirtyRect) else { return true }
                context.saveGState()
                context.concatenate(transform)
                f.draw(at: CGPoint(x: columnX + frame.minX, y: frame.minY), in: context)
                context.restoreGState()
                if let b = f as? BlockLayoutFragment, let image = b.decoration?.image, let rect = b.imageFrame {
                    images.append((rect.offsetBy(dx: columnX, dy: 0).applying(transform), image))
                }
                return true
            }
            for (rect, image) in images { Self.draw(image, in: rect) }
        }
    }

    /// Une image en bloc : celle déjà prête à l'écran, sinon lue du disque à la taille de l'impression (le bloc ne
    /// dessine qu'un cadre gris tant qu'une image n'est pas prête ; une image du web pas encore chargée reste vide).
    private static func draw(_ image: ImageDisplay, in rect: CGRect) {
        guard image.state == .ready || image.state == .loading, let cg = cgImage(image, size: rect.size),
              let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        // Repère retourné (y vers le bas) : l'image se dessine à l'endroit.
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(cg, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    private static func cgImage(_ image: ImageDisplay, size: CGSize) -> CGImage? {
        // Trois pixels par point : assez pour une imprimante, sans décoder une photo en entier.
        let maxPixel = max(image.maxPixel, Int((max(size.width, size.height) * 3).rounded(.up)))
        if case .file(let url) = image.location {
            return ImageStore.decode(CGImageSourceCreateWithURL(url as CFURL, nil), maxPixel: maxPixel)
                ?? ImageStore.svgThumbnail(url, maxPixel: maxPixel)
                ?? image.readyBitmap?.cgImage()
        }
        return image.readyBitmap?.cgImage()
    }
}

extension EditorController {
    /// La page à imprimer, sur la page et avec les marges de `printInfo` (Page Setup). Une copie de l'éditeur, hors
    /// écran : la page ouverte ne change pas (ni texte, ni curseur, ni défilement), et tout le texte est mis en forme
    /// d'un coup, même s'il est encore en cours de mise en forme par morceaux (`LazyStyling`).
    public func makePrintView(printInfo: NSPrintInfo) -> PrintPageView {
        let scale = max(0.01, (printInfo.dictionary()[NSPrintInfo.AttributeKey.scalingFactor] as? CGFloat) ?? 1)
        let paper = printInfo.paperSize
        let width = max(72, (paper.width - printInfo.leftMargin - printInfo.rightMargin) / scale)
        let pageHeight = max(72, (paper.height - printInfo.topMargin - printInfo.bottomMargin) / scale)

        let copy = EditorController(text: "", kind: documentKind)
        copy.textView.appearance = NSAppearance(named: .aqua)
        var t = theme
        t.fullWidth = false
        t.spellCheck = false
        copy.theme = t
        copy.documentURL = documentURL
        copy.spaceRoots = spaceRoots
        copy.wikiFound = wikiFound
        copy.wikiLinkFound = wikiLinkFound
        copy.isRaw = isRaw
        // La colonne de texte prend toute la largeur imprimable (720 pt au plus) : 48 pt de marge de chaque côté dans
        // la zone de texte (`MarkdownTextView.setFrameSize`).
        copy.textView.setFrameSize(NSSize(width: min(width, t.maxTextWidth) + 96, height: pageHeight))
        copy.replaceAll(with: text)
        // Les encadrés repliés (`CalloutEditing.swift`) aussi : imprimés comme à l'écran.
        let sameCallouts = copy.calloutStates.count == calloutStates.count && copy.calloutStates != calloutStates
        if (copy.toggleStates.count == toggleStates.count && copy.toggleStates != toggleStates) || sameCallouts {
            if copy.toggleStates.count == toggleStates.count { copy.toggleStates = toggleStates }
            if copy.calloutStates.count == calloutStates.count { copy.calloutStates = calloutStates }
            copy.restyleAll()
        }
        copy.finishStyling()
        copy.removeHiddenGlyphs()
        copy.textView.textLayoutManager?.textSelections = []
        return PrintPageView(copy: copy, width: width, pageHeight: pageHeight)
    }

    /// Les symboles markdown cachés sont dessinés à l'écran en police minuscule et transparente : dans un PDF, ils
    /// resteraient du texte (copié, cherché, lu à voix haute). Dans la copie à imprimer seulement, chaque caractère
    /// invisible (police cachée ou couleur transparente) est remplacé, un pour un : le texte garde sa longueur, donc
    /// l'analyse et la mise en forme restent justes. Le lien avec l'analyse est coupé avant (rien n'est réanalysé).
    /// - Sans crénage : U+2060 (WORD JOINER), qui n'a pas de dessin et n'ouvre pas de coupure de ligne.
    /// - Avec un crénage (il place une cellule de tableau ou réserve la place d'une équation) : une espace, dont le
    ///   crénage est corrigé de la différence de largeur ; un caractère sans dessin perdrait son crénage.
    func removeHiddenGlyphs() {
        storage.delegate = nil
        let text = (storage.string as NSString).copy() as! NSString
        let whole = NSRange(location: 0, length: storage.length)
        var invisible = IndexSet()
        storage.enumerateAttributes(in: whole) { attributes, range, _ in
            let tiny = (attributes[.font] as? NSFont).map { $0.pointSize < 0.1 } ?? false
            let clear = (attributes[.foregroundColor] as? NSColor).map { $0.alphaComponent == 0 } ?? false
            if tiny || clear { invisible.insert(integersIn: range.location..<range.upperBound) }
        }
        // Remplacé sur place, passage par passage : remettre tout le texte d'un coup (`setAttributedString`) coûte
        // 60 s sur 2 Mo (les attributs sont découpés en très nombreuses plages), contre 1 s ici.
        storage.beginEditing()
        for range in invisible.rangeView {
            // Les caractères sans crénage, par passages d'un seul tenant entre deux fins de ligne.
            var run = range.lowerBound
            func flush(_ end: Int) {
                if end > run {
                    storage.replaceCharacters(in: NSRange(location: run, length: end - run),
                                             with: String(repeating: Self.invisible, count: end - run))
                }
                run = end + 1
            }
            for i in range {
                let c = text.character(at: i)
                if c == 10 || c == 13 {
                    flush(i)
                } else if let kern = storage.attribute(.kern, at: i, effectiveRange: nil) as? CGFloat {
                    flush(i)
                    let one = NSRange(location: i, length: 1)
                    let attributes = storage.attributes(at: i, effectiveRange: nil).filter { $0.key != .kern }
                    let before = NSAttributedString(string: text.substring(with: one), attributes: attributes).size().width
                    let after = NSAttributedString(string: " ", attributes: attributes).size().width
                    storage.replaceCharacters(in: one, with: " ")
                    storage.addAttribute(.kern, value: kern + before - after, range: one)
                }
            }
            flush(range.upperBound)
        }
        storage.endEditing()
    }

    static let invisible = "\u{2060}"

    /// L'impression (ou l'export en PDF) de la page. `printInfo` : la mise en page (Page Setup) et, pour un PDF, où
    /// l'écrire (`jobDisposition`, `jobSavingURL`).
    public func printOperation(printInfo: NSPrintInfo, title: String?) -> NSPrintOperation {
        let info = printInfo.copy() as! NSPrintInfo
        info.isVerticallyCentered = false
        info.isHorizontallyCentered = true
        info.horizontalPagination = .clip
        info.verticalPagination = .automatic
        let view = makePrintView(printInfo: info)
        let operation = NSPrintOperation(view: view, printInfo: info)
        if let title { operation.jobTitle = title }
        operation.printPanel.options.formUnion([.showsPaperSize, .showsOrientation, .showsScaling])
        return operation
    }
}
