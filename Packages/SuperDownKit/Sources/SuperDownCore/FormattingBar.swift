import Foundation

/// La barre de mise en forme sur la sélection (Q152, 4/11), comme celle de Notion : ce qui ne dépend pas de
/// l'interface. Quand elle a un sens, quels boutons sont enfoncés, et le type de bloc que montre « Turn into ».
/// Les boutons appellent les commandes de toujours (⌘B, ⌘K, ⌘⌥0…) : aucun autre chemin d'écriture.
public enum FormattingBar {
    /// Les types proposés par « Turn into » (texte, titres 1 à 3, listes, tâche, citation).
    public static let turnIntoTypes: [BlockType] = [.text, .heading1, .heading2, .heading3, .bulleted, .numbered, .todo, .quote]

    /// La barre a un sens pour la sélection `r` : non vide, avec au moins un caractère visible qui ne soit pas un
    /// blanc, et sans rien qu'une mise en forme en ligne abîmerait. **Jamais** dans un bloc de code, une équation (en
    /// bloc ou en ligne), une image seule sur sa ligne, l'en-tête YAML ou un bloc affiché tel quel (HTML) : ⌘B y
    /// entourerait le code de `**`. Une sélection qui en prend un aussi : pas de barre.
    public static func allows(_ r: NSRange, in a: Analysis) -> Bool {
        let lines = a.lines
        guard r.length > 0, r.location >= 0, r.upperBound <= lines.length else { return false }
        if let header = a.pageHeaderRange, NSIntersectionRange(header, r).length > 0 { return false }
        let l0 = lines.line(containing: r.location)
        let l1 = lines.line(containing: max(r.location, r.upperBound - 1))
        for l in l0...l1 {
            switch a.styles[l].kind {
            case .code, .equation, .image, .raw: return false
            case .text, .heading, .table, .rule, .empty, .hidden: continue
            }
        }
        for s in a.spans {
            guard case .math = s.style, NSIntersectionRange(s.range, r).length > 0 else { continue }
            return false
        }
        let blanks: Set<unichar> = [0x20, 0x09, 0x0A, 0x0D]
        return a.visibleCharacters(r).contains { !blanks.contains($0.char) }
    }

    /// Le bouton du style est enfoncé : toute la sélection est dans un élément de ce style, donc un clic (comme ⌘B)
    /// le retire. Même règle que la commande (`EditRules.enclosingElement`).
    public static func isActive(_ style: InlineStyle, selection r: NSRange, in a: Analysis) -> Bool {
        EditRules.enclosingElement(style, selection: r, in: a) != nil
    }

    /// Le bouton du lien est enfoncé : toute la sélection est dans le texte d'un lien (`[texte](adresse)`, adresse
    /// écrite telle quelle, `[[page]]`).
    public static func hasLink(selection r: NSRange, in a: Analysis) -> Bool {
        a.spans.contains { s in
            switch s.style {
            case .link, .wikiLink: s.range.location <= r.location && r.upperBound <= s.range.upperBound
            default: false
            }
        }
    }

    /// Le type du bloc qui contient la position `p` (le titre du menu « Turn into »).
    public static func blockType(at p: Int, in a: Analysis) -> BlockType {
        let s = a.styles[a.lines.line(containing: p)]
        if case .heading(let n) = s.kind {
            return [.heading1, .heading2, .heading3, .heading4, .heading5, .heading6][min(max(n, 1), 6) - 1]
        }
        switch s.marker {
        case .task: return .todo
        case .bullet: return .bulleted
        case .number: return .numbered
        case .toggle: return .toggle
        case nil: return s.quote > 0 ? .quote : .text
        }
    }
}
