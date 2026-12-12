import Foundation
import Testing
@testable import SuperDownCore

@Suite struct EchappementContextuelTests {
    @Test func frappeSansProtectionInutile() {
        for text in ["snake_case_name", "2*3*4", "2 * 3 * 4", "si a < b alors x[0] = $5", #"C:\Users\demo"#,
                     "https://example.com/a_b*c~d", "http://example.com/a_b*c~d", "www.example.com/a_b*c~d",
                     "jean_paul@example.com", "https://example.com/a_b*c*d~e~f"] {
            #expect(taper("", text).text == text, "\(text)")
        }
    }

    @Test func collageSansProtectionInutile() {
        for text in ["snake_case_name", "2*3*4", "2 * 3 * 4", "si a < b alors x[0] = $5", #"C:\Users\demo"#,
                     "https://example.com/a_b*c*d~e~f", "http://example.com/a_b*c*d~e~f",
                     "www.example.com/a_b*c*d~e~f", "jean_paul@example.com", "$x_1$", "$x_1 + x_2$"] {
            #expect(EditRules.escapeLiteral(text) == text, "\(text)")
        }
    }

    @Test func frappeDansEquation() {
        #expect(taper("$x$", "_1", caret: 2).text == "$x_1$")
        #expect(taper("$x$", #"_1*\alpha"#, caret: 2).text == #"$x_1*\alpha$"#)
    }

    @Test func annulerLeRaccourciInlineGardeLesSymboles() {
        let source = "*mot"
        let edits = EditRules.typed("*", at: 4, in: analyse(source))!
        #expect(edits.count == 2)
        let literal = edits[0].applied(to: source)
        #expect(visible(literal) == "*mot*")
        #expect(analyse(literal).spans.isEmpty)
        #expect(edits[1].applied(to: literal) == "*mot*")
    }

    @Test func frappeDansTableau() {
        for text in ["snake_case_name", "2*3*4", "https://example.com/a_b*c*d~e~f", "jean_paul@example.com"] {
            let initial = "| a | b |\n| - | - |\n|  | c |"
            let p = (initial as NSString).range(of: "  | c").location + 1
            #expect(taper(initial, text, caret: p).text.contains(text))
        }
    }

    @Test func collageProtegeLesVraiesMarques() {
        for text in ["*mot*", "**mot**", "_mot_", "~~mot~~", "`code`", "# titre", "- liste", "1. liste", "[texte](page.md)"] {
            let escaped = EditRules.escapeLiteral(text)
            #expect(escaped != text, "\(text)")
            #expect(visible(escaped) == text, "\(text)")
        }
        #expect(EditRules.escapeLiteral("#hashtag et a-b") == "#hashtag et a-b")
        #expect(EditRules.escapeLiteral("https://example.com/a_b*c*d et *mot*").hasSuffix(#"\*mot\*"#))
    }
}
