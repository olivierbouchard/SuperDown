import Foundation

/// L'en-tête YAML d'une page (`---` … `---` ou `...` en tout début de fichier), où vivent l'icône (`icon:`) et la
/// couverture (`cover:`) de la page (décision Q47). Il n'est jamais affiché en mode Notion ; **tous les autres
/// champs restent tels quels** : une écriture ne change que la ligne concernée (le reste du fichier est identique
/// octet pour octet, fins de ligne comprises).
///
/// Règles d'écriture :
/// - le champ existe : seule sa valeur change (la clé, les espaces avant la valeur et un commentaire `# …` après elle
///   restent) ; une valeur entre guillemets est remplacée avec ses guillemets ;
/// - il n'existe pas : une ligne `clé: valeur` est ajoutée juste avant la clôture de l'en-tête, avec la fin de ligne
///   de la ligne d'avant ;
/// - pas d'en-tête : un en-tête minimal (`---`, le champ, `---`) est créé en tête du fichier, avec la fin de ligne
///   que le fichier utilise déjà (`\n` si on n'en trouve aucune) ;
/// - retirer un champ efface sa ligne entière ; si l'en-tête n'a alors plus aucune ligne entre ses deux `---`, il
///   disparaît lui aussi (défaire exactement la création) ; s'il reste autre chose, il est gardé ;
/// - un champ dont la valeur n'est pas sur sa ligne (`cover:` suivi de lignes en retrait, bloc `|` ou `>`, liste ou
///   dictionnaire en ligne) n'est ni lu ni écrit : le toucher casserait le reste de l'en-tête.
public enum PageHeader {
    /// Les champs que SuperDown lit et écrit.
    public enum Key: String, CaseIterable, Sendable {
        case icon
        case cover
    }

    /// La ligne qui ferme l'en-tête (`---` ou `...`), ou `nil` sans en-tête. Une seule définition, commune à
    /// l'analyse du texte et à l'écriture.
    static func closingLine(_ lines: TextLines) -> Int? {
        guard lines.count >= 2, lines.content(0) == "---" else { return nil }
        for l in 1..<lines.count {
            let c = lines.content(l)
            if c == "---" || c == "..." { return l }
        }
        return nil
    }

    /// Un champ trouvé dans l'en-tête.
    struct Field {
        var line: Int
        /// Étendue de la valeur écrite (guillemets compris) ; vide, juste après les deux-points, sans valeur.
        var token: NSRange
        var value: String?
        /// La valeur n'est pas sur la ligne : on n'y touche pas.
        var complex: Bool
        /// Rien après les deux-points (hors espaces) : la valeur écrite est précédée d'une espace.
        var spaceBefore = false
        /// Un commentaire suit la place de la valeur : la valeur écrite est suivie d'une espace.
        var spaceAfter = false
    }

    static func field(_ key: Key, in lines: TextLines, closing: Int) -> Field? {
        field(named: key.rawValue, in: lines, closing: closing)
    }

    static func field(named key: String, in lines: TextLines, closing: Int) -> Field? {
        let prefix = key + ":"
        for l in 1..<closing {
            let c = lines.content(l)
            guard c.hasPrefix(prefix) else { continue }
            let rest = c.dropFirst(prefix.count)
            guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { continue }
            return parse(rest: String(rest), line: l, lines: lines, closing: closing, restStart: lines.starts[l] + (prefix as NSString).length)
        }
        return nil
    }

    static func parse(rest: String, line l: Int, lines: TextLines, closing: Int, restStart: Int) -> Field {
        let units = Array(rest.utf16)
        var i = 0
        while i < units.count, units[i] == 0x20 || units[i] == 0x09 { i += 1 }
        func slice(_ a: Int, _ b: Int) -> String { String(decoding: units[a..<b], as: UTF16.self) }
        // Sans valeur sur la ligne : vide, ou le début d'un bloc en retrait.
        guard i < units.count, units[i] != 0x23 else {
            let next = l + 1 < closing ? lines.content(l + 1) : ""
            let nested = next.first == " " || next.first == "\t" || next.hasPrefix("- ") || next == "-"
            if i < units.count {
                // `icon: # note` : la valeur s'insère avant le commentaire.
                return Field(line: l, token: NSRange(location: restStart + i, length: 0), value: nil, complex: false, spaceAfter: true)
            }
            return Field(line: l, token: NSRange(location: restStart, length: units.count), value: nil, complex: nested, spaceBefore: true)
        }
        let first = units[i]
        if first == 0x22 || first == 0x27 {
            // Entre guillemets : jusqu'au guillemet fermant (`\"` dans « " », `''` dans « ' »).
            var j = i + 1
            var out: [UInt16] = []
            var closed = false
            while j < units.count {
                let u = units[j]
                if first == 0x22, u == 0x5C, j + 1 < units.count {
                    let n = units[j + 1]
                    switch n {
                    case 0x22, 0x5C, 0x2F: out.append(n)
                    case 0x6E: out.append(0x0A)
                    case 0x74: out.append(0x09)
                    default: out += [u, n]
                    }
                    j += 2
                    continue
                }
                if u == first {
                    if first == 0x27, j + 1 < units.count, units[j + 1] == 0x27 {
                        out.append(0x27)
                        j += 2
                        continue
                    }
                    closed = true
                    break
                }
                out.append(u)
                j += 1
            }
            guard closed else { return Field(line: l, token: NSRange(location: restStart + i, length: units.count - i), value: nil, complex: true) }
            let value = String(decoding: out, as: UTF16.self)
            return Field(line: l, token: NSRange(location: restStart + i, length: j + 1 - i), value: value.isEmpty ? nil : value, complex: false)
        }
        // Texte simple : jusqu'à ` #` (commentaire) ou la fin de la ligne.
        if "|>[{&*!%@`".utf16.contains(first) {
            return Field(line: l, token: NSRange(location: restStart + i, length: units.count - i), value: nil, complex: true)
        }
        var end = units.count
        var k = i + 1
        while k < units.count {
            if units[k] == 0x23, units[k - 1] == 0x20 || units[k - 1] == 0x09 { end = k - 1; break }
            k += 1
        }
        while end > i, units[end - 1] == 0x20 || units[end - 1] == 0x09 { end -= 1 }
        return Field(line: l, token: NSRange(location: restStart + i, length: end - i), value: slice(i, end), complex: false)
    }

    // MARK: Lire

    /// La valeur de `icon` ou `cover` (guillemets enlevés), ou `nil` : champ absent, vide ou pas simple.
    public static func value(_ key: Key, in text: String) -> String? {
        let lines = TextLines(text as NSString)
        guard let closing = closingLine(lines), let f = field(key, in: lines, closing: closing), !f.complex else { return nil }
        return f.value
    }

    /// Le `name:` de l'en-tête (lu, jamais écrit) : le nom par lequel un lien `[[nom]]` trouve la page (issue #15).
    /// `nil` : pas d'en-tête, champ absent, vide ou pas simple.
    public static func name(inHeader header: String) -> String? {
        let lines = TextLines(header as NSString)
        guard let closing = closingLine(lines), let f = field(named: "name", in: lines, closing: closing), !f.complex else { return nil }
        return f.value
    }

    /// Les deux valeurs d'un coup, à partir du seul texte de l'en-tête (de `---` à la clôture comprise).
    public static func values(inHeader header: String) -> (icon: String?, cover: String?) {
        (value(.icon, in: header), value(.cover, in: header))
    }

    // MARK: Écrire

    /// La modification qui met `value` dans `key` (la remplace, l'ajoute, ou crée l'en-tête). `nil` : rien à changer
    /// (même valeur) ou champ qui n'est pas simple. `selection` : la sélection d'avant, pour que le curseur reste
    /// sur le même texte.
    public static func setting(_ key: Key, to value: String, in text: String, selection: NSRange = NSRange(location: 0, length: 0)) -> Edit? {
        let lines = TextLines(text as NSString)
        let written = written(value)
        let change: Edit.Change
        if let closing = closingLine(lines) {
            if let f = field(key, in: lines, closing: closing) {
                guard !f.complex, f.value != value else { return nil }
                let replacement = (f.spaceBefore ? " " : "") + written + (f.spaceAfter ? " " : "")
                change = Edit.Change(f.token, replacement)
            } else {
                let terminator = lines.string.substring(with: NSRange(location: lines.contentEnds[closing - 1], length: lines.nextStarts[closing - 1] - lines.contentEnds[closing - 1]))
                change = Edit.Change(NSRange(location: lines.starts[closing], length: 0), "\(key.rawValue): \(written)" + terminator)
            }
        } else {
            let t = terminator(of: lines)
            change = Edit.Change(NSRange(location: 0, length: 0), "---\(t)\(key.rawValue): \(written)\(t)---\(t)")
        }
        return Edit([change], caret: shifted(selection, by: change).location, selectionLength: shifted(selection, by: change).length)
    }

    /// La modification qui retire `key` (sa ligne entière, et l'en-tête s'il ne lui reste aucune ligne). `nil` :
    /// champ absent ou pas simple.
    public static func removing(_ key: Key, in text: String, selection: NSRange = NSRange(location: 0, length: 0)) -> Edit? {
        let lines = TextLines(text as NSString)
        guard let closing = closingLine(lines), let f = field(key, in: lines, closing: closing), !f.complex else { return nil }
        let alone = closing == 2
        let range: NSRange
        if alone {
            range = NSRange(location: 0, length: lines.nextStarts[closing])
        } else {
            range = NSRange(location: lines.starts[f.line], length: lines.nextStarts[f.line] - lines.starts[f.line])
        }
        let change = Edit.Change(range, "")
        let s = shifted(selection, by: change)
        return Edit([change], caret: s.location, selectionLength: s.length)
    }

    // MARK: Détails

    /// La fin de ligne du fichier : celle de sa première ligne terminée (`\n` sans aucune).
    static func terminator(of lines: TextLines) -> String {
        guard lines.hasTerminator(0) else { return "\n" }
        return lines.string.substring(with: NSRange(location: lines.contentEnds[0], length: lines.nextStarts[0] - lines.contentEnds[0]))
    }

    /// Une valeur telle qu'on l'écrit : simple si possible, entre guillemets doubles sinon.
    static func written(_ value: String) -> String {
        let special = "-?:,[]{}#&*!|>'\"%@`"
        let needsQuotes = value.isEmpty
            || special.contains(value.first!) || value.first!.isWhitespace || value.last!.isWhitespace
            || value.contains(": ") || value.hasSuffix(":") || value.contains(" #") || value.contains("\t#")
            || value.contains("\n") || value.contains("\r") || value.contains("\t")
        guard needsQuotes else { return value }
        var out = "\""
        for ch in value {
            switch ch {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default: out.append(ch)
            }
        }
        return out + "\""
    }

    /// La sélection d'avant, déplacée par une modification (elle reste sur le même texte).
    static func shifted(_ sel: NSRange, by change: Edit.Change) -> NSRange {
        let delta = (change.replacement as NSString).length - change.range.length
        if sel.location >= change.range.upperBound { return NSRange(location: sel.location + delta, length: sel.length) }
        if sel.location >= change.range.location { return NSRange(location: change.range.location + (change.replacement as NSString).length, length: 0) }
        return sel.upperBound <= change.range.location ? sel : NSRange(location: sel.location, length: 0)
    }
}
