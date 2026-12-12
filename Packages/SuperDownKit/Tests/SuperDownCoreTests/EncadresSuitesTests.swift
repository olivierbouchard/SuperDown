import Foundation
import Testing
@testable import SuperDownCore

/// Suites des encadrés (Q144) : types d'Obsidian rapprochés des cinq couleurs, changement de type qui ne réécrit que
/// le mot du marqueur, encadrés repliables d'Obsidian (`[!note]-` replié, `[!note]+` déplié).
@Suite struct EncadresSuitesTests {
    // MARK: Types d'Obsidian

    @Test func tableDesTypesDObsidian() {
        let table: [(CalloutKind, [String])] = [
            (.note, ["note", "abstract", "summary", "tldr", "info", "todo", "quote", "cite"]),
            (.tip, ["tip", "hint", "success", "check", "done"]),
            (.important, ["important", "question", "help", "faq", "example"]),
            (.warning, ["warning", "attention"]),
            (.caution, ["caution", "failure", "fail", "missing", "danger", "error", "bug"]),
        ]
        for (type, noms) in table {
            for nom in noms {
                #expect(CalloutKind(name: nom) == type, "\(nom)")
                #expect(CalloutKind(name: nom.uppercased()) == type, "\(nom) en capitales")
                #expect(analyse("> [!\(nom)]\n> x").styles[0].callout == type, "\(nom) dans l'analyse")
            }
        }
        #expect(CalloutKind(name: "bidule") == nil)
        #expect(analyse("> [!bidule]\n> x").styles[0].callout == .note, "un type inconnu reste une note")
    }

    @Test func titreDuTypeEcrit() {
        func titre(_ s: String) -> String? { Callout.marker(inLine: s)?.typeTitle }
        #expect(titre("> [!danger]") == "Danger")
        #expect(titre("> [!SUCCESS]-") == "Success")
        #expect(titre("> [!tldr] ") == "Tldr")
        #expect(titre("> [!bidule]") == "Bidule", "comme Obsidian : le nom du type, même inconnu")
        // Les cinq types de GitHub gardent leur titre traduit (nil : celui de `CalloutKind.title`).
        for nom in ["NOTE", "tip", "Important", "warning", "CAUTION"] { #expect(titre("> [!\(nom)]") == nil, "\(nom)") }
        // Un titre écrit l'emporte (dessiné par le texte lui-même).
        #expect(Callout.marker(inLine: "> [!danger] Attention")?.title == "Attention")
    }

    @Test func marqueurDansLaLigne() throws {
        let m = try #require(Callout.marker(inLine: ">  [!Warning]- Titre"))
        #expect(m.name == "Warning")
        #expect(m.nameOffset == (">  [!" as NSString).length)
        #expect(m.fold == .collapsed)
        #expect(Callout.marker(inLine: "> [!note]+")?.fold == .expanded)
        #expect(Callout.marker(inLine: "> [!note]")?.fold == nil)
        #expect(Callout.marker(inLine: "texte") == nil)
    }

    // MARK: Changer de type

    @Test func changerDeTypeNeReecritQueLeMot() throws {
        let cas: [(String, CalloutKind, String)] = [
            ("> [!NOTE]\n> Corps", .warning, "> [!WARNING]\n> Corps"),
            ("> [!note]- Mon titre\n> Corps", .tip, "> [!tip]- Mon titre\n> Corps"),
            ("> [!Note] T\n> x", .caution, "> [!Caution] T\n> x"),
            ("> [!danger]\n> x", .note, "> [!note]\n> x"),
            ("> [!nOtE]\n> x", .important, "> [!IMPORTANT]\n> x"),
            ("> [!NOTE]\r\n> x", .tip, "> [!TIP]\r\n> x"),
        ]
        for (avant, type, apres) in cas {
            let a = analyse(avant)
            let edit = try #require(Callout.retype(line: 0, to: type, caret: 0, in: a), "\(avant.debugDescription)")
            #expect(edit.changes.count == 1)
            let c = edit.changes[0]
            #expect(c.range.location == 4, "seul le mot change : \(avant.debugDescription)")
            let resultat = (avant as NSString).replacingCharacters(in: c.range, with: c.replacement)
            #expect(resultat == apres)
        }
        // Même type : rien à écrire (un `[!danger]` est déjà rouge).
        #expect(Callout.retype(line: 0, to: .caution, caret: 0, in: analyse("> [!danger]\n> x")) == nil)
        #expect(Callout.retype(line: 0, to: .note, caret: 0, in: analyse("> [!NOTE]\n> x")) == nil)
        // Pas un titre d'encadré.
        #expect(Callout.retype(line: 1, to: .tip, caret: 0, in: analyse("> [!NOTE]\n> x")) == nil)
        #expect(Callout.retype(line: 0, to: .tip, caret: 0, in: analyse("> citation")) == nil)
    }

    @Test func changerDeTypeGardeLeCurseur() throws {
        let s = "> [!NOTE] Titre\n> Corps"
        let a = analyse(s)
        let apresTitre = (s as NSString).range(of: "Titre").location + 2
        let corps = (s as NSString).range(of: "Corps").location
        #expect(try #require(Callout.retype(line: 0, to: .warning, caret: apresTitre, in: a)).caret == apresTitre + 3)
        #expect(try #require(Callout.retype(line: 0, to: .tip, caret: corps, in: a)).caret == corps - 1)
        #expect(try #require(Callout.retype(line: 0, to: .tip, caret: 0, in: a)).caret == 0)
    }

    // MARK: Repli

    @Test func encadresRepliablesTrouves() {
        let s = "> [!note]- A\n> a\n> b\n\n> [!TIP]\n> c\n\n> [!warning]+ B\n> d"
        let folds = Callout.folds(in: analyse(s))
        #expect(folds.map(\.line) == [0, 7])
        #expect(folds.map(\.endLine) == [2, 8])
        #expect(folds.map(\.startsCollapsed) == [true, false])
    }

    @Test func repliCacheLeCorps() throws {
        let s = "Avant\n\n> [!note]- Titre\n> a\n> b\n\nAprès"
        let a = analyse(s)
        let folds = Callout.folds(in: a)
        let r = try #require(Callout.applyFolds(a, folds: folds, collapsed: [true]))
        #expect(visibleDe(r) == "Avant\nTitre\nAprès")
        #expect(r.styles[2].calloutFolded == true && r.styles[2].calloutLast, "le titre ferme la boîte")
        #expect(r.styles[3].isHidden && r.styles[4].isHidden)
        #expect(r.string as String == s, "le texte n'est jamais changé")
        // Déplié : tout reste visible, le chevron est là.
        let o = try #require(Callout.applyFolds(a, folds: folds, collapsed: [false]))
        #expect(visibleDe(o) == "Avant\nTitre\na\nb\nAprès")
        #expect(o.styles[2].calloutFolded == false && !o.styles[2].calloutLast)
        // Un encadré non repliable n'a pas de chevron.
        #expect(analyse("> [!note]\n> a").styles[0].calloutFolded == nil)
    }

    @Test func repliEnFinDeTexte() throws {
        for s in ["> [!note]-\n> a\n> b", "> [!note]- T\n> a\n", "x\n\n> [!note]-\n> a"] {
            let a = analyse(s)
            let r = try #require(Callout.applyFolds(a, folds: Callout.folds(in: a), collapsed: [true]))
            #expect(!visibleDe(r).contains("a\n") && !visibleDe(r).hasSuffix("a"), "\(s.debugDescription) : \(visibleDe(r).debugDescription)")
        }
    }

    /// Une analyse déjà repliée (reprise par l'analyse partielle) n'est pas repliée une deuxième fois ; la déplier
    /// demande une analyse complète (`nil`).
    @Test func repliDejaApplique() throws {
        let s = "> [!note]- T\n> a\n\nFin"
        let a = analyse(s)
        let folds = Callout.folds(in: a)
        let r = try #require(Callout.applyFolds(a, folds: folds, collapsed: [true]))
        #expect(Callout.folds(in: r) == folds, "le corps caché reste dans l'encadré")
        let rr = try #require(Callout.applyFolds(r, folds: folds, collapsed: [true]))
        #expect(rr.styles == r.styles && rr.rawHidden.count == r.rawHidden.count)
        #expect(Callout.applyFolds(r, folds: folds, collapsed: [false]) == nil)
    }

    @Test func etatsRepris() {
        let f = { (l: Int, t: String, c: Bool) in CalloutFold(line: l, endLine: l + 1, startsCollapsed: c, title: t) }
        let avant = [f(0, "A", true), f(4, "B", true), f(8, "C", false)]
        // Même nombre : les états restent.
        #expect(Callout.carry(avant, [false, true, true], to: avant.map { var x = $0; x.line += 1; return x }) == [false, true, true])
        // Un encadré repliable ajouté pendant l'édition arrive déplié, même avec `-`.
        let ajout = [f(0, "A", true), f(4, "B", true), f(6, "N", true), f(10, "C", false)]
        #expect(Callout.carry(avant, [false, true, true], to: ajout) == [false, true, false, true])
        // Un retiré : les autres gardent le leur.
        #expect(Callout.carry(avant, [false, true, true], to: [avant[0], avant[2]]) == [false, true])
    }

    func visibleDe(_ a: Analysis) -> String {
        let ns = a.string
        var out = [unichar]()
        for i in 0..<ns.length where !a.hidden.isHidden(i) { out.append(ns.character(at: i)) }
        return String(utf16CodeUnits: out, count: out.count)
    }
}
