import AppKit
import SuperDownCore

/// Les liens `[texte](autre.md)` vers une page du Space déjà regardés sur le disque (audit MD-7, Q109) : une page
/// introuvable est grisée comme un `[[nom]]` sans page. Seulement les liens de la page ouverte ; oublié quand la page
/// ou le Space change. Le disque n'est jamais lu sur le fil principal.
final class PageLinkStatus {
    /// Adresse du lien telle qu'écrite → page introuvable ?
    var missing: [String: Bool] = [:]
    /// Adresses à regarder au prochain passage.
    var pending = Set<String>()
    var scheduled = false
    /// Change quand la page ou le Space change : un résultat d'avant est jeté.
    var generation = 0
    /// Le nombre de passages sur le disque (pour les tests).
    var checks = 0
}

extension EditorController {
    /// Un lien `[texte](adresse)` vers une page du Space introuvable (grisé) ? Pas encore regardé : regardé hors du
    /// fil principal, affiché comme un lien en attendant. Les autres liens (web, autres fichiers, hors du Space) ne sont
    /// jamais grisés.
    func pageLinkMissing(_ link: String) -> Bool {
        guard PageLinks.spacePage(for: link, page: documentURL, spaceRoots: spaceRoots) != nil else { return false }
        let status = pageLinkStatus
        if let known = status.missing[link] { return known }
        if status.pending.insert(link).inserted, !status.scheduled {
            status.scheduled = true
            onMain { [weak self] in self?.checkPageLinks() }
        }
        return false
    }

    var pageLinkChecking: Bool { pageLinkStatus.scheduled }

    /// Regarde d'un coup, en arrière-plan, les liens en attente ; puis remet en forme leurs lignes.
    private func checkPageLinks() {
        let status = pageLinkStatus
        let links = status.pending
        status.pending = []
        let page = documentURL
        let roots = spaceRoots
        let generation = status.generation
        guard !links.isEmpty else {
            status.scheduled = false
            return
        }
        status.checks += 1
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var found: [String: Bool] = [:]
            for link in links { found[link] = LinkPolicy.action(for: link, page: page, spaceRoots: roots) == .none }
            onMain {
                guard let self else { return }
                let status = self.pageLinkStatus
                status.scheduled = false
                guard status.generation == generation else { return }
                status.missing.merge(found) { $1 }
                self.restylePageLinks(Set(found.filter(\.value).keys))
                if !status.pending.isEmpty {
                    status.scheduled = true
                    self.checkPageLinks()
                }
            }
        }
    }

    /// La page ou le Space a changé : les liens seront regardés de nouveau.
    func forgetPageLinks() {
        let status = pageLinkStatus
        status.generation += 1
        status.missing = [:]
        status.pending = []
        status.scheduled = false
        restylePageLinks(nil)
    }

    /// Remet en forme les lignes des liens `links` (tous si `nil`) : attributs seulement, rien n'est écrit.
    func restylePageLinks(_ links: Set<String>?) {
        guard links?.isEmpty != true, !isRaw, documentKind.isMarkdown, analysis.lines.length == storage.length else { return }
        var lines = Set<Int>()
        for span in analysis.spans {
            guard case .link(let url) = span.style, links?.contains(url) ?? true else { continue }
            lines.insert(analysis.lines.line(containing: span.range.location))
        }
        guard !lines.isEmpty else { return }
        storage.beginEditing()
        for l in lines.sorted() {
            Styler.style(lines: l..<(l + 1), in: analysis, storage: storage, theme: theme,
                         images: { [unowned self] in imageDisplay(line: $0) },
                         wikiLinkMissing: { [unowned self] in wikiLinkMissing($0) },
                         pageLinkMissing: { [unowned self] in pageLinkMissing($0) })
        }
        storage.endEditing()
    }

    /// Montre le titre que vise `fragment` (`#mon-titre`, ou `#Mon titre`) : curseur au début du titre, titre montré.
    /// `false` si la page n'a pas ce titre (rien ne bouge).
    @discardableResult
    public func scrollToHeading(_ fragment: String) -> Bool {
        guard !isRaw, documentKind.isMarkdown, analysis.lines.length == storage.length,
              let p = HeadingAnchors.location(of: fragment, in: analysis) else { return false }
        let line = analysis.lines.line(containing: p)
        let whole = NSRange(location: analysis.lines.starts[line], length: analysis.lines.contentEnds[line] - analysis.lines.starts[line])
        textView.setSelectedRange(NSRange(location: p, length: 0))
        textView.scrollRangeToVisible(whole)
        return true
    }
}
