import Foundation
import Testing
@testable import SuperDownCore

@Suite struct SyntaxHighlighterTests {
    @Test func chaineAvecGuillemetEchappe() {
        let line = "let s = \"foo\\\"bar\""
        let (tokens, state) = SyntaxHighlighter.highlight(line: line, language: .swift)
        #expect(state == .normal)
        let stringToken = tokens.first { $0.category == .string }
        #expect(stringToken != nil)
        let sRange = stringToken!.range
        #expect((line as NSString).substring(with: sRange) == "\"foo\\\"bar\"")
    }

    @Test func commentaireDansChaine() {
        // Swift: // dans une chaîne ne doit pas être un commentaire
        let lineSwift = "let s = \"// not comment\""
        let (tokensSwift, stateSwift) = SyntaxHighlighter.highlight(line: lineSwift, language: .swift)
        #expect(stateSwift == .normal)
        #expect(tokensSwift.contains { $0.category == .string })
        #expect(!tokensSwift.contains { $0.category == .comment })

        // Python: # dans une chaîne ne doit pas être un commentaire
        let linePy = "s = '# not comment'"
        let (tokensPy, statePy) = SyntaxHighlighter.highlight(line: linePy, language: .python)
        #expect(statePy == .normal)
        #expect(tokensPy.contains { $0.category == .string })
        #expect(!tokensPy.contains { $0.category == .comment })
    }

    @Test func commentaireBlocSur3Lignes() {
        let l1 = "/* line 1"
        let (t1, s1) = SyntaxHighlighter.highlight(line: l1, language: .swift, state: .normal)
        #expect(s1 == .blockComment(depth: 1))
        #expect(t1.count == 1 && t1[0].category == .comment)

        let l2 = "   line 2"
        let (t2, s2) = SyntaxHighlighter.highlight(line: l2, language: .swift, state: s1)
        #expect(s2 == .blockComment(depth: 1))
        #expect(t2.count == 1 && t2[0].category == .comment)

        let l3 = "   line 3 */ let a = 1"
        let (t3, s3) = SyntaxHighlighter.highlight(line: l3, language: .swift, state: s2)
        #expect(s3 == .normal)
        #expect(t3.contains { $0.category == .comment })
        #expect(t3.contains { $0.category == .keyword })
        #expect(t3.contains { $0.category == .number })
    }

    @Test func tripleGuillemetPythonSurPlusieursLignes() {
        let l1 = "s = \"\"\" line 1"
        let (t1, s1) = SyntaxHighlighter.highlight(line: l1, language: .python, state: .normal)
        #expect(s1 == .multilineStringDouble)
        #expect(t1.contains { $0.category == .string })

        let l2 = "middle line"
        let (t2, s2) = SyntaxHighlighter.highlight(line: l2, language: .python, state: s1)
        #expect(s2 == .multilineStringDouble)
        #expect(t2.count == 1 && t2[0].category == .string)

        let l3 = "end \"\"\""
        let (t3, s3) = SyntaxHighlighter.highlight(line: l3, language: .python, state: s2)
        #expect(s3 == .normal)
        #expect(t3.contains { $0.category == .string })

        // Test aussi avec '''
        let single1 = "'''start"
        let (_, singleS1) = SyntaxHighlighter.highlight(line: single1, language: .python, state: .normal)
        #expect(singleS1 == .multilineStringSingle)
    }

    @Test func nombres() {
        let line = "let a = 0x1F; let b = 1_000; let c = 3.14; let d = 0b1010"
        let (tokens, _) = SyntaxHighlighter.highlight(line: line, language: .swift)
        let numbers = tokens.filter { $0.category == .number }.map { (line as NSString).substring(with: $0.range) }
        #expect(numbers.contains("0x1F"))
        #expect(numbers.contains("1_000"))
        #expect(numbers.contains("3.14"))
        #expect(numbers.contains("0b1010"))
    }

    @Test func cleJsonVsValeurChaine() {
        let line = "  \"name\": \"SuperDown\", \"count\": 42"
        let (tokens, _) = SyntaxHighlighter.highlight(line: line, language: .json)
        let keys = tokens.filter { $0.category == .key }.map { (line as NSString).substring(with: $0.range) }
        let strings = tokens.filter { $0.category == .string }.map { (line as NSString).substring(with: $0.range) }
        let numbers = tokens.filter { $0.category == .number }.map { (line as NSString).substring(with: $0.range) }

        #expect(keys == ["\"name\"", "\"count\""])
        #expect(strings == ["\"SuperDown\""])
        #expect(numbers == ["42"])
    }

    @Test func cleYamlEtCommentaire() {
        let line = "version: 1.0 # note importante"
        let (tokens, _) = SyntaxHighlighter.highlight(line: line, language: .yaml)
        let keyToken = tokens.first { $0.category == .key }
        let commentToken = tokens.first { $0.category == .comment }
        let numberToken = tokens.first { $0.category == .number }

        #expect(keyToken != nil && (line as NSString).substring(with: keyToken!.range) == "version")
        #expect(commentToken != nil && (line as NSString).substring(with: commentToken!.range) == "# note importante")
        #expect(numberToken != nil && (line as NSString).substring(with: numberToken!.range) == "1.0")
    }

    @Test func variableShell() {
        let line = "echo $x ${nom} $1"
        let (tokens, _) = SyntaxHighlighter.highlight(line: line, language: .shell)
        let keywords = tokens.filter { $0.category == .keyword }.map { (line as NSString).substring(with: $0.range) }
        let vars = tokens.filter { $0.category == .key }.map { (line as NSString).substring(with: $0.range) }

        #expect(keywords == ["echo"])
        #expect(vars.contains("$x"))
        #expect(vars.contains("${nom}"))
        #expect(vars.contains("$1"))
    }

    @Test func proprieteCSS() {
        let line = "  color: red; margin-top: 10px;"
        let (tokens, _) = SyntaxHighlighter.highlight(line: line, language: .css)
        let keys = tokens.filter { $0.category == .key }.map { (line as NSString).substring(with: $0.range) }
        let numbers = tokens.filter { $0.category == .number }.map { (line as NSString).substring(with: $0.range) }

        #expect(keys.contains("color"))
        #expect(keys.contains("margin-top"))
        #expect(numbers.contains("10"))
    }

    @Test func baliseAttributCommentaireHTML() {
        let line = "<div class=\"test\"><!-- comment --></div>"
        let (tokens, _) = SyntaxHighlighter.highlight(line: line, language: .html)
        let keys = tokens.filter { $0.category == .key }.map { (line as NSString).substring(with: $0.range) }
        let strings = tokens.filter { $0.category == .string }.map { (line as NSString).substring(with: $0.range) }
        let comments = tokens.filter { $0.category == .comment }.map { (line as NSString).substring(with: $0.range) }

        #expect(keys.contains("div"))
        #expect(keys.contains("class"))
        #expect(strings.contains("\"test\""))
        #expect(comments.contains("<!-- comment -->"))
    }

    @Test func motCleColleAUnIdentifiant() {
        let line = "let classe = 1; class MyClass {}"
        let (tokens, _) = SyntaxHighlighter.highlight(line: line, language: .swift)
        let keywords = tokens.filter { $0.category == .keyword }.map { (line as NSString).substring(with: $0.range) }

        #expect(keywords.contains("let"))
        #expect(keywords.contains("class"))
        #expect(!keywords.contains("classe"))
        #expect(!keywords.contains("MyClass"))
    }

    @Test func swiftCommentairesImbriques() {
        let line = "/* un /* deux */ trois */"
        let (tokens, state) = SyntaxHighlighter.highlight(line: line, language: .swift)
        #expect(state == .normal)
        #expect(tokens.count == 1)
        #expect(tokens[0].category == .comment)
        #expect(tokens[0].range.length == (line as NSString).length)
    }
}
