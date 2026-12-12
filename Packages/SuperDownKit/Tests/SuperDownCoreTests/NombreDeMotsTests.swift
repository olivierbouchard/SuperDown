import Foundation
import Testing
@testable import SuperDownCore

/// Le nombre de mots et de caractères (Q152) : un mot est une suite de caractères sans espace qui contient au moins une
/// lettre ou un chiffre (comme Word, Pages ou Google Docs) ; les tirets cadratins séparent ; chaque idéogramme ou kana
/// compte pour un mot (comme Word). Les caractères sont ceux qu'on voit (un émoji composé compte pour un), espaces
/// compris, sans les fins de ligne.
@Suite struct NombreDeMotsTexteTests {
    func mots(_ s: String) -> Int { WordCount.count(s).words }
    func car(_ s: String) -> Int { WordCount.count(s).characters }

    @Test func videEtBlancs() {
        #expect(WordCount.count("") == WordCount(words: 0, characters: 0))
        #expect(mots("   \n\t \n") == 0)
        #expect(car(" \n ") == 2, "les espaces comptent, pas les fins de ligne")
    }

    @Test func anglais() {
        #expect(mots("Hello, world!") == 2)
        #expect(mots("Don't stop: it's 9:30 a.m. now.") == 6, "apostrophes et points dans un mot")
        #expect(mots("state-of-the-art design") == 2, "trait d'union : un seul mot")
        #expect(mots("stop—it's over – really") == 4, "tirets cadratin et demi-cadratin : des séparateurs")
        #expect(car("Hello, world!") == 13)
    }

    @Test func francais() {
        #expect(mots("L'été dernier, j'ai vu 3 porte-monnaie.") == 6)
        #expect(mots("Aujourd’hui, c’est « parfait » !") == 3, "apostrophe typographique ; guillemets et ! seuls ne comptent pas")
        #expect(mots("Bonjour\u{202F}: deux\u{00A0}mots") == 3, "espaces insécables : des séparateurs")
        #expect(car("été") == 3)
        #expect(car("e\u{301}te\u{301}") == 3, "une lettre et son accent combiné : un caractère")
    }

    @Test func nombres() {
        #expect(mots("1,234.56 et 2026 et 3,5 %") == 5, "un nombre est un mot ; % seul n'en est pas un")
        #expect(mots("-42 +7") == 2)
        #expect(mots("— … ! ? ( )") == 0, "ponctuation seule")
    }

    @Test func cjkSansPlanter() {
        #expect(mots("東京") == 2, "chaque idéogramme compte pour un mot")
        #expect(mots("ひらがなカタカナ") == 8)
        #expect(mots("東京tower") == 3)
        #expect(mots("한국어 문장") == 2, "le coréen sépare ses mots par des espaces")
        #expect(car("東京") == 2)
    }

    @Test func emojis() {
        #expect(mots("😀 🎉") == 0, "un émoji seul n'est pas un mot")
        #expect(mots("super 👍 idée") == 2)
        #expect(mots("cool👍") == 1)
        #expect(car("👨‍👩‍👧‍👦") == 1, "une famille (émoji composé) : un caractère")
        #expect(car("🇫🇷🇨🇦") == 2, "deux drapeaux")
        #expect(car("👍🏽") == 1, "émoji et teinte : un caractère")
    }

    @Test func finsDeLigne() {
        #expect(car("a\r\nb\nc\u{2028}d") == 4)
        #expect(mots("un\ndeux\r\ntrois") == 3)
    }

    @Test func bordsDesBlocsLus() {
        // Le texte est lu par blocs de 4 096 unités UTF-16 : un émoji (deux unités) à cheval sur deux blocs.
        let s = String(repeating: "a", count: 4095) + "😀 b"
        #expect(WordCount.count(s) == WordCount(words: 2, characters: 4098))
        // Une moitié de paire seule (texte abîmé) : un caractère de remplacement, sans planter.
        let abime = NSString(characters: [0xD83D, 0x20, 0x61], length: 3)
        #expect(WordCount.count(abime, in: NSRange(location: 0, length: 3)) == WordCount(words: 1, characters: 3))
        let finAbimee = NSString(characters: [0x61, 0xD83D], length: 2)
        #expect(WordCount.count(finAbimee, in: NSRange(location: 0, length: 2)) == WordCount(words: 1, characters: 2))
    }

    @Test func passage() {
        let s = "un deux trois" as NSString
        #expect(WordCount.count(s, in: NSRange(location: 3, length: 4)) == WordCount(words: 1, characters: 4))
        #expect(WordCount.count(s, in: NSRange(location: 1, length: 4)).words == 2, "un mot coupé compte")
    }
}

/// Le compte sur le texte visible d'une page markdown : sans les symboles cachés, sans l'en-tête YAML, sans les
/// adresses des liens.
@Suite struct NombreDeMotsMarkdownTests {
    func compte(_ s: String) -> WordCount { WordCount.visible(analyse(s)) }

    @Test func symbolesCaches() {
        #expect(compte("# Titre de page\n\nUn **mot** en *gras*.") == WordCount.count("Titre de page\nUn mot en gras."))
        #expect(compte("- [ ] tâche un\n- deux\n1. trois").words == 4)
        #expect(compte("> une citation").words == 2)
    }

    @Test func liensSansAdresse() {
        let c = compte("Voir [la page](https://exemple.org/un/deux/trois) et <https://a.b/c>.")
        #expect(c.words == 5, "« Voir la page et » + l'adresse affichée en clair")
        #expect(compte("Voir [la page](https://exemple.org/x).").characters == ("Voir la page." as String).count)
        #expect(compte("**gras**suite").words == 1, "un symbole caché ne sépare pas")
    }

    @Test func enTeteYAMLExclu() {
        let s = "---\ntitle: Un titre long\nicon: 😀\ntags: [a, b]\n---\n\nDeux mots"
        #expect(compte(s) == WordCount(words: 2, characters: 9))
    }

    @Test func tableauCellulesSeparees() {
        let s = "| Nom | Âge |\n| --- | --- |\n| Ana | 31 |"
        #expect(compte(s).words == 4)
        #expect(compte("|Nom|Âge|\n|---|---|\n|Ana|31|").words == 4, "les barres cachées séparent les cellules collées")
    }

    @Test func blocDeCodeCompte() {
        #expect(compte("```swift\nlet x = 1\n```").words == 3, "le code visible compte ; les clôtures cachées non")
    }

    @Test func imageSeuleNeCompteRien() {
        #expect(compte("![une photo](Page/photo.png)\n\nTexte").words == 1)
    }

    @Test func passageCacheACheval() {
        // `**` à cheval sur deux blocs de lecture.
        let debut = String(repeating: "x", count: 4094)
        #expect(compte(debut + " **mot** fin") == WordCount.count(debut + " mot fin"))
    }

    @Test func selection() {
        let s = "# Titre\n\nUn **mot** ici"
        let a = analyse(s)
        let ns = s as NSString
        let r = ns.range(of: "Un **mot**")
        #expect(WordCount.visible(a, in: r) == WordCount(words: 2, characters: 6))
        #expect(WordCount.visible(a, in: NSRange(location: 0, length: 0)) == WordCount(words: 0, characters: 0))
    }

    @Test func texteVisibleRemisEnOrdre() {
        #expect(compte("Un [lien](http://x.y) **ici**") == WordCount.count("Un lien ici"))
    }
}
