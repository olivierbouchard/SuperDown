import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

@MainActor @Suite struct BlocsDeCodeColorationTests {
    @Test func blocDeCodeAvecLangageEstColore() {
        let md = """
        # Titre

        ```python
        def saluer(nom):
            # un commentaire
            return 42
        ```
        """
        let e = EditorController(text: md, kind: .markdown)
        e.restyleAll()

        let text = e.storage.string as NSString
        let defRange = text.range(of: "def")
        let comRange = text.range(of: "# un commentaire")
        let numRange = text.range(of: "42")

        #expect(defRange.location != NSNotFound)
        #expect(comRange.location != NSNotFound)
        #expect(numRange.location != NSNotFound)

        // Les clôtures ``` sont masquées
        let fenceRange = text.range(of: "```python")
        let fenceFont = e.storage.attribute(.font, at: fenceRange.location, effectiveRange: nil) as? NSFont
        #expect(fenceFont?.pointSize == EditorTheme.hiddenFont.pointSize)

        // 'def' est coloré
        let defColor = e.storage.attribute(.foregroundColor, at: defRange.location, effectiveRange: nil) as? NSColor
        #expect(defColor != nil && defColor != NSColor.labelColor)

        // Le commentaire est coloré
        let comColor = e.storage.attribute(.foregroundColor, at: comRange.location, effectiveRange: nil) as? NSColor
        #expect(comColor != nil && comColor != defColor && comColor != NSColor.labelColor)

        // Le nombre 42 est coloré
        let numColor = e.storage.attribute(.foregroundColor, at: numRange.location, effectiveRange: nil) as? NSColor
        #expect(numColor != nil && numColor != defColor && numColor != comColor)
    }

    @Test func blocDeCodeSansLangageOuInconnuPasDeCouleur() {
        let md = """
        ```
        def test():
            return 1
        ```

        ```inconnu
        def test2():
            return 2
        ```
        """
        let e = EditorController(text: md, kind: .markdown)
        e.restyleAll()

        let text = e.storage.string as NSString
        let def1 = text.range(of: "def test():")
        let def2 = text.range(of: "def test2():")

        let col1 = e.storage.attribute(.foregroundColor, at: def1.location, effectiveRange: nil) as? NSColor
        let col2 = e.storage.attribute(.foregroundColor, at: def2.location, effectiveRange: nil) as? NSColor

        #expect(col1 == NSColor.labelColor)
        #expect(col2 == NSColor.labelColor)
    }

    @Test func modeBrutMarkdownAucuneCouleur() {
        let md = """
        ```python
        def test():
            return 42
        ```
        """
        let e = EditorController(text: md, kind: .markdown)
        e.isRaw = true

        let text = e.storage.string as NSString
        let defRange = text.range(of: "def")
        let col = e.storage.attribute(.foregroundColor, at: defRange.location, effectiveRange: nil) as? NSColor

        #expect(col == NSColor.labelColor)
    }

    @Test func recolorerLeBlocEntierALaFrappe() {
        let md = """
        ```python
        def foo():
            x = 1
            return x
        ```
        """
        let e = EditorController(text: md, kind: .markdown)
        e.restyleAll()

        let text = e.storage.string as NSString
        let loc1 = text.range(of: "1").location
        #expect(loc1 != NSNotFound)

        // Frapper sur la ligne du milieu : remplacer '1' par '42'
        e.textView.setSelectedRange(NSRange(location: loc1, length: 1))
        e.textView.insertText("42", replacementRange: NSRange(location: loc1, length: 1))

        let updatedText = e.storage.string as NSString
        let defRange = updatedText.range(of: "def")
        let retRange = updatedText.range(of: "return")
        let numRange = updatedText.range(of: "42")

        let defCol = e.storage.attribute(.foregroundColor, at: defRange.location, effectiveRange: nil) as? NSColor
        let retCol = e.storage.attribute(.foregroundColor, at: retRange.location, effectiveRange: nil) as? NSColor
        let numCol = e.storage.attribute(.foregroundColor, at: numRange.location, effectiveRange: nil) as? NSColor

        #expect(defCol == SyntaxColors.keyword)
        #expect(retCol == SyntaxColors.keyword)
        #expect(numCol == SyntaxColors.number)
    }

    @Test func fichierTexteBrutSansCouleur() {
        let txt = "let x = 1\ndef foo():\n    return 'hello'"
        let e = EditorController(text: txt, kind: .plainText)
        e.restyleAll()

        let text = e.storage.string as NSString
        let letRange = text.range(of: "let")
        let defRange = text.range(of: "def")

        let col1 = e.storage.attribute(.foregroundColor, at: letRange.location, effectiveRange: nil) as? NSColor
        let col2 = e.storage.attribute(.foregroundColor, at: defRange.location, effectiveRange: nil) as? NSColor

        #expect(col1 == NSColor.labelColor)
        #expect(col2 == NSColor.labelColor)
    }
}
