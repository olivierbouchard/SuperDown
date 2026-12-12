import Foundation
import Testing
@testable import SuperDownCore

/// Q152 (7/11) : le langage d'un bloc de code se choisit dans un menu. Seul le mot après les ``` ou ~~~ est réécrit
/// (identifiant de GitHub/linguist en minuscules) ; les alias courants sont reconnus à la lecture ; le reste du
/// fichier ne bouge pas d'un octet.
@Suite struct LangageBlocDeCodeTests {
    func analyse(_ s: String) -> Analysis { Analyzer.analyze(s as NSString) }

    /// Applique une modification au texte.
    func applique(_ e: Edit, _ s: String) -> String {
        let m = NSMutableString(string: s)
        for c in e.changes.reversed() { m.replaceCharacters(in: c.range, with: c.replacement) }
        return m as String
    }

    func choix(_ id: String) throws -> CodeLanguageChoice {
        try #require(CodeLanguages.all.first { $0.id == id })
    }

    // MARK: Catalogue

    @Test func lesLangagesColoresViennentDAbordPuisLaListeCourante() {
        let colores = CodeLanguages.highlighted
        #expect(colores.count == DocumentKind.CodeLanguage.allCases.count)
        #expect(Set(colores.compactMap(\.highlighting)) == Set(DocumentKind.CodeLanguage.allCases))
        // Chaque identifiant coloré est reconnu par la coloration.
        for c in colores { #expect(DocumentKind.CodeLanguage(info: c.id) == c.highlighting, "\(c.id)") }
        #expect(CodeLanguages.others.first == CodeLanguages.plainText)
        for id in ["shell", "json", "yaml", "html", "css", "javascript", "typescript", "python", "ruby", "go", "rust",
                   "c", "cpp", "java", "kotlin", "sql", "markdown", "diff"] {
            #expect(CodeLanguages.all.contains { $0.id == id }, "\(id)")
        }
        // Identifiants uniques, en minuscules ; aucun alias partagé entre deux langages.
        let ids = CodeLanguages.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(ids.allSatisfy { $0 == $0.lowercased() })
        let alias = CodeLanguages.all.flatMap(\.aliases)
        #expect(Set(alias).count == alias.count)
    }

    @Test func aliasReconnusALaLecture() throws {
        let table: [(String, String)] = [
            ("js", "javascript"), ("JS", "javascript"), ("node", "javascript"), ("ts", "typescript"),
            ("py", "python"), ("python3", "python"), ("sh", "shell"), ("bash", "shell"), ("zsh", "shell"),
            ("yml", "yaml"), ("rb", "ruby"), ("rs", "rust"), ("golang", "go"), ("c++", "cpp"), ("C#", "csharp"),
            ("cs", "csharp"), ("kt", "kotlin"), ("md", "markdown"), ("patch", "diff"), ("objc", "objective-c"),
            ("text", ""), ("txt", ""), ("plaintext", ""), ("", ""), ("Swift", "swift"),
        ]
        for (mot, id) in table { #expect(CodeLanguages.choice(forWord: mot)?.id == id, "\(mot)") }
        #expect(CodeLanguages.choice(forWord: "elixir") == nil)
        // La coloration lit les mêmes alias.
        #expect(DocumentKind.CodeLanguage(info: "node") == .javascript)
        #expect(DocumentKind.CodeLanguage(info: "shell") == .shell)
        #expect(DocumentKind.CodeLanguage(info: "ruby") == nil)
    }

    // MARK: Lecture du bloc

    @Test func blocTrouveDepuisSesLignes() throws {
        let s = "Avant\n\n```swift title=\"a\"\nlet a = 1\nlet b = 2\n```\nAprès"
        let a = analyse(s)
        let f = try #require(CodeFence.at(line: 3, in: a))
        #expect(f.fenceLine == 2)
        #expect(f.word == "swift")
        #expect(f.choice?.id == "swift")
        #expect(f.contentLines == 3...4)
        #expect(f.visibleLines == 3...4)
        #expect(CodeFence.at(line: 4, in: a)?.fenceLine == 2)
        #expect(CodeFence.at(line: 0, in: a) == nil)
        #expect(CodeFence.at(line: 6, in: a) == nil)
        #expect(f.content(in: a) == "let a = 1\nlet b = 2")
    }

    @Test func blocIndenteSansEtiquette() {
        let a = analyse("Texte\n\n    code indenté\n    suite\n")
        #expect(a.styles[2].kind == .code)
        #expect(CodeFence.at(line: 2, in: a) == nil)
        // Un bloc indenté juste après un bloc clôturé : pas pris pour le bloc d'avant.
        let b = analyse("```js\nx\n```\n    indenté\n")
        #expect(b.styles[3].kind == .code)
        #expect(CodeFence.at(line: 3, in: b) == nil)
        #expect(CodeFence.at(line: 1, in: b)?.word == "js")
    }

    @Test func blocsVoisinsEtTildes() throws {
        let s = "~~~py\nx\n~~~\n```\ny\n```\n"
        let a = analyse(s)
        #expect(CodeFence.at(line: 1, in: a)?.choice?.id == "python")
        let f = try #require(CodeFence.at(line: 4, in: a))
        #expect(f.fenceLine == 3)
        #expect(f.word == "")
        #expect(f.choice == CodeLanguages.plainText)
    }

    @Test func blocVideOuNonFerme() throws {
        // « ``` ``` » : rien de caché, l'étiquette se pose sur la clôture.
        let a = analyse("```go\n```")
        let f = try #require(CodeFence.at(line: 0, in: a))
        #expect(f.visibleLines == 0...1)
        #expect(f.contentLines == nil)
        #expect(f.content(in: a) == "")
        #expect(CodeFence.at(line: 1, in: a)?.fenceLine == 0)
        // Non fermé, jusqu'à la fin du texte.
        let b = analyse("```rust\nfn main() {}\n")
        let g = try #require(CodeFence.at(line: 1, in: b))
        #expect(g.word == "rust")
        #expect(g.content(in: b).hasPrefix("fn main() {}"))
    }

    @Test func dansUneCitation() throws {
        let s = "> ```js\n> let a\n> ```\n"
        let a = analyse(s)
        let f = try #require(CodeFence.at(line: 1, in: a))
        #expect(f.word == "js")
        #expect(f.content(in: a) == "let a")
        let e = try #require(f.setLanguage(try choix("python"), caret: 0))
        #expect(applique(e, s) == "> ```python\n> let a\n> ```\n")
    }

    // MARK: Réécriture du mot

    @Test func seulLeMotChange() throws {
        let s = "# T\n\n```js title=\"x\"\nconst a = 1\n```\n\nFin\n"
        let a = analyse(s)
        let f = try #require(CodeFence.at(line: 3, in: a))
        let e = try #require(f.setLanguage(try choix("typescript"), caret: 30))
        #expect(e.changes.count == 1)
        #expect(e.changes[0].range == NSRange(location: 8, length: 2))
        let apres = applique(e, s)
        #expect(apres == "# T\n\n```typescript title=\"x\"\nconst a = 1\n```\n\nFin\n")
        #expect(e.caret == 30 + 8, "le curseur après le mot suit")
        // Avant le mot : tout est identique octet pour octet ; après : aussi, décalé.
        #expect(Data(apres.utf8.prefix(8)) == Data(s.utf8.prefix(8)))
        #expect(Data(apres.utf8.suffix(s.utf8.count - 10)) == Data(s.utf8.suffix(s.utf8.count - 10)))
    }

    @Test func ajouterUnLangage() throws {
        let s = "```\nx\n```"
        let f = try #require(CodeFence.at(line: 1, in: analyse(s)))
        let e = try #require(f.setLanguage(try choix("swift"), caret: 4))
        #expect(applique(e, s) == "```swift\nx\n```")
        #expect(e.caret == 9)
        // Tildes, clôture plus longue, indentation : le mot se met juste après la clôture.
        let t = "  ~~~~\n  y\n  ~~~~\n"
        let g = try #require(CodeFence.at(line: 1, in: analyse(t)))
        #expect(applique(try #require(g.setLanguage(try choix("shell"), caret: 0)), t) == "  ~~~~shell\n  y\n  ~~~~\n")
    }

    @Test func texteBrutEnleveLeMot() throws {
        let s = "``` python\nx\n```"
        let f = try #require(CodeFence.at(line: 1, in: analyse(s)))
        let e = try #require(f.setLanguage(CodeLanguages.plainText, caret: 12))
        #expect(applique(e, s) == "```\nx\n```")
        #expect(e.caret == 12 - 7)
        // Suivi d'autres informations : `text`, pour que le mot d'après ne devienne pas le langage.
        let t = "```py {1,3}\nx\n```"
        let g = try #require(CodeFence.at(line: 1, in: analyse(t)))
        #expect(applique(try #require(g.setLanguage(CodeLanguages.plainText, caret: 0)), t) == "```text {1,3}\nx\n```")
    }

    @Test func rienQuandLeChoixEstLeMeme() throws {
        // Un alias du langage choisi : déjà coché, rien n'est réécrit.
        let f = try #require(CodeFence.at(line: 1, in: analyse("```js\nx\n```")))
        #expect(f.setLanguage(try choix("javascript"), caret: 0) == nil)
        let g = try #require(CodeFence.at(line: 1, in: analyse("```\nx\n```")))
        #expect(g.setLanguage(CodeLanguages.plainText, caret: 0) == nil)
        let h = try #require(CodeFence.at(line: 1, in: analyse("```txt\nx\n```")))
        #expect(h.setLanguage(CodeLanguages.plainText, caret: 0) == nil)
    }

    @Test func motInconnuRemplace() throws {
        let s = "```elixir\nx\n```"
        let f = try #require(CodeFence.at(line: 1, in: analyse(s)))
        #expect(f.choice == nil)
        #expect(f.word == "elixir")
        #expect(applique(try #require(f.setLanguage(try choix("ruby"), caret: 0)), s) == "```ruby\nx\n```")
    }

    @Test func finsDeLigneCRLFGardees() throws {
        let s = "Avant\r\n\r\n```sh\r\necho 1\r\necho 2\r\n```\r\nAprès\r\n"
        let a = analyse(s)
        let f = try #require(CodeFence.at(line: 3, in: a))
        #expect(f.word == "sh")
        #expect(f.content(in: a) == "echo 1\necho 2")
        let e = try #require(f.setLanguage(try choix("python"), caret: 0))
        let apres = applique(e, s)
        #expect(apres == "Avant\r\n\r\n```python\r\necho 1\r\necho 2\r\n```\r\nAprès\r\n")
        #expect(apres.utf8.filter { $0 == 13 }.count == s.utf8.filter { $0 == 13 }.count)
    }

    @Test func choixRetrouveApresReanalyse() throws {
        // Après réécriture, la nouvelle analyse lit le langage choisi (et la coloration le suit).
        let s = "```\nlet a = 1\n```"
        let f = try #require(CodeFence.at(line: 1, in: analyse(s)))
        let apres = applique(try #require(f.setLanguage(try choix("swift"), caret: 0)), s)
        let a = analyse(apres)
        #expect(CodeFence.at(line: 1, in: a)?.choice?.id == "swift")
        #expect(a.styles[1].codeLanguage == .swift)
    }
}
