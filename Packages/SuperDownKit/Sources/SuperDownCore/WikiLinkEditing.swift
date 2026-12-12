import Foundation

/// Un lien `[[cible]]` ou `[[cible|texte]]` du texte, tel qu'il est écrit (issue #15).
public struct WikiLinkParts: Equatable, Sendable {
    /// Tout le lien, crochets compris.
    public var whole: NSRange
    /// Le texte affiché dans le texte (le libellé, ou le nom).
    public var content: NSRange
    /// La cible telle qu'elle est écrite (`nom` ou `nom#titre`).
    public var target: String
    /// Le texte affiché : le libellé, ou le nom sans `#titre`.
    public var text: String
    public var hasLabel: Bool

    /// Entre `[[` et `]]`.
    var inner: NSRange { NSRange(location: whole.location + 2, length: whole.length - 4) }

    /// Le texte affiché par `[[cible]]` sans libellé : la cible sans son `#titre`.
    static func shownName(_ target: String) -> String {
        target.firstIndex(of: "#").map { String(target[..<$0]) } ?? target
    }
}

extension EditRules {
    /// Le lien `[[…]]` dont le texte affiché contient la position `p` (sa fin comprise).
    public static func wikiLink(at p: Int, in a: Analysis) -> WikiLinkParts? {
        for s in a.spans {
            guard case .wikiLink = s.style, NSLocationInRange(p, s.range) || p == s.range.upperBound,
                  let e = a.elements.first(where: { $0.content == s.range }) else { continue }
            let string = a.string
            let inner = string.substring(with: NSRange(location: e.whole.location + 2, length: e.whole.length - 4))
            let hasLabel = e.content.location > e.whole.location && string.character(at: e.content.location - 1) == 0x7C // |
            let target = hasLabel ? String(inner[..<inner.firstIndex(of: "|")!]) : inner
            return WikiLinkParts(whole: e.whole, content: e.content, target: target,
                                 text: string.substring(with: e.content), hasLabel: hasLabel)
        }
        return nil
    }

    /// La bulle du lien : `[[cible]]` si le texte est celui que la cible affiche d'elle-même (ou vide), sinon
    /// `[[cible|texte]]`. Cible vide : le lien est retiré, le texte reste. Seul l'intérieur du lien change ; `nil` si
    /// rien ne change ou si la cible ou le texte casseraient le lien (crochets, `|` dans la cible, fin de ligne).
    public static func setWikiLink(_ link: WikiLinkParts, target: String, text: String) -> Edit? {
        guard !wikiLinkInputRefused(target: target, text: text) else { return nil }
        if target.trimmingCharacters(in: .whitespaces).isEmpty {
            let shown = text.isEmpty ? link.text : text
            return Edit([Edit.Change(link.whole, shown)], caret: link.whole.location + (shown as NSString).length)
        }
        let name = WikiLinkParts.shownName(target)
        let labeled = !text.isEmpty && text != name
        let inner = labeled ? target + "|" + text : target
        guard inner != link.target + (link.hasLabel ? "|" + link.text : "") else { return nil }
        // Le curseur à la fin du texte affiché.
        let caret = link.inner.location + ((labeled ? inner : name) as NSString).length
        return Edit([Edit.Change(link.inner, inner)], caret: caret)
    }

    /// La bulle refuse cette cible ou ce texte : ils casseraient le lien (crochets, `|` dans la cible, fin de ligne).
    public static func wikiLinkInputRefused(target: String, text: String) -> Bool {
        let breaksLink: (String, String) -> Bool = { s, forbidden in s.contains { $0.isNewline || forbidden.contains($0) } }
        return breaksLink(target, "[]|") || breaksLink(text, "[]")
    }

    /// Frappe (ou effacement) dans le texte d'un lien `[[nom]]` sans libellé : la cible ne change pas, le texte
    /// modifié devient un libellé (`[[nom|nouveau texte]]`). `nil` : rien de tel (libellé déjà là, modification qui
    /// déborde du lien, efface tout son texte ou y met de quoi le casser) ; la frappe suit alors les règles habituelles.
    /// Juste après la dernière lettre d'un `[[nom]]` sans libellé, la frappe s'écrit après le lien (choix Q12).
    public static func typingInWikiLink(_ r: NSRange, with text: String, in a: Analysis) -> Edit? {
        guard let link = wikiLink(at: r.location, in: a), !link.hasLabel,
              r.location >= link.content.location, r.upperBound <= link.content.upperBound else { return nil }
        if r.length == 0, r.location == link.content.upperBound, !text.isEmpty {
            return Edit([Edit.Change(NSRange(location: link.whole.upperBound, length: 0), text)],
                        caret: link.whole.upperBound + (text as NSString).length)
        }
        guard !text.contains(where: { $0.isNewline || "[]|".contains($0) }),
              let label = labelAfterTyping(link, r, text, in: a) else { return nil }
        let local = r.location - link.content.location
        let at = link.whole.upperBound - 2
        return Edit([Edit.Change(NSRange(location: at, length: 0), "|" + label)],
                    caret: at + 1 + local + (text as NSString).length)
    }

    /// Le texte affiché d'un lien sans libellé une fois `r` (dans ce texte) remplacé par `text` ; `nil` s'il devient
    /// vide ou ne change pas.
    static func labelAfterTyping(_ link: WikiLinkParts, _ r: NSRange, _ text: String, in a: Analysis) -> String? {
        let shown = a.string.substring(with: link.content) as NSString
        let label = shown.replacingCharacters(in: NSRange(location: r.location - link.content.location, length: r.length), with: text)
        return label.isEmpty || label == shown as String ? nil : label
    }

    /// Fin d'une frappe composée (touche morte : ⌥E puis e) commencée en `r` dans le texte d'un `[[nom]]` sans
    /// libellé : le texte marqué a été écrit dans le nom ; le lien entier (`current`, texte marqué compris) est
    /// remplacé par `[[nom|texte]]`, la cible d'origine gardée. Rend le texte du lien et la place du curseur.
    public static func committingComposition(in link: WikiLinkParts, at r: NSRange, text: String) -> (link: String, caret: Int)? {
        guard !link.hasLabel, !text.contains(where: { $0.isNewline || "[]|".contains($0) }) else { return nil }
        let shown = link.text as NSString
        let local = NSRange(location: r.location - link.content.location, length: r.length)
        guard local.location >= 0, local.upperBound <= shown.length else { return nil }
        let label = shown.replacingCharacters(in: local, with: text)
        guard !label.isEmpty else { return nil }
        if label == link.text { return ("[[" + link.target + "]]", link.content.location + local.location + (text as NSString).length) }
        let written = "[[" + link.target + "|" + label + "]]"
        return (written, link.whole.location + 2 + (link.target as NSString).length + 1 + local.location + (text as NSString).length)
    }

    /// Une modification d'une seule retouche (retour arrière, Suppr) dans le texte d'un lien `[[nom]]` : la même,
    /// mais qui garde la cible (`typingInWikiLink`) ; les autres passent telles quelles.
    static func keepingWikiLinkTarget(_ edit: Edit, in a: Analysis) -> Edit {
        guard edit.changes.count == 1,
              let kept = typingInWikiLink(edit.changes[0].range, with: edit.changes[0].replacement, in: a) else { return edit }
        return kept
    }
}
