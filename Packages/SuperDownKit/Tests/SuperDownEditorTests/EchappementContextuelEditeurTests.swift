import AppKit
import Testing
@testable import SuperDownCore
@testable import SuperDownEditor

@MainActor @Suite(.serialized) struct EchappementContextuelEditeurTests {
    @Test func documentsExistantsGardesOctetPourOctet() {
        for source in ["snake_case_name et 2*3*4\r\n", #"\*texte\* et $x_1$"#,
                       "https://example.com/a_b*c*d~e~f\n\njean_paul@example.com",
                       "# Titre\r\n\r\nCafe\u{301} *mot*\r\n"] {
            let e = editeur(source)
            #expect(Data(e.text.utf8) == Data(source.utf8))
            e.isRaw = true
            e.isRaw = false
            #expect(Data(e.text.utf8) == Data(source.utf8))
        }
    }

    @Test func collageSelonLePointInsertion() {
        for (source, caret, pasted, expected) in [
            ("avant ", 6, "# titre", "avant # titre"),
            ("$x$", 2, "_1*test*", "$x_1*test*$"),
            ("https://example.com/", 20, "a_b*c*d", "https://example.com/a_b*c*d")
        ] {
            let e = editeur(source, caret: caret)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(pasted, forType: .string)
            e.pasteAsPlainText()
            #expect(e.text == expected)
        }
    }
}
