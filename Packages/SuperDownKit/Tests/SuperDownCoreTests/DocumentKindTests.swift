import Foundation
import Testing
@testable import SuperDownCore

@Suite struct DocumentKindTests {
    @Test func detectionGenreParExtension() {
        // Markdown
        #expect(DocumentKind(pathExtension: "md") == .markdown)
        #expect(DocumentKind(pathExtension: "MD") == .markdown)
        #expect(DocumentKind(pathExtension: "markdown") == .markdown)
        #expect(DocumentKind(pathExtension: "MARKDOWN") == .markdown)

        // Texte brut
        #expect(DocumentKind(pathExtension: "txt") == .plainText)
        #expect(DocumentKind(pathExtension: "TXT") == .plainText)

        // Code supporté
        let codeExtensions = ["swift", "py", "js", "ts", "json", "yml", "yaml", "sh", "zsh", "css", "html"]
        for ext in codeExtensions {
            #expect(DocumentKind(pathExtension: ext)?.isCode == true, "\(ext)")
            #expect(DocumentKind(pathExtension: ext.uppercased())?.isCode == true, "\(ext.uppercased())")
        }

        // Extensions non supportées (rien d'autre : pas de .c, .h, etc.)
        let nonSupportes = ["c", "h", "cpp", "rs", "go", "rb", "pdf", "png", ""]
        for ext in nonSupportes {
            #expect(DocumentKind(pathExtension: ext) == nil, "L'extension '\(ext)' ne doit pas être gérée")
        }
    }

    @Test func detectionIndentation() {
        // Vide
        #expect(Indentation.detect(in: "") == .tabs)
        #expect(Indentation.detect(in: "   \n\n  \t  \n") == .tabs)

        // Sans indentation (rien à détecter -> tabulation)
        #expect(Indentation.detect(in: "print('hello')\nprint('world')\n") == .tabs)

        // Fichier en tabs
        let codeTabs = "func test() {\n\tlet a = 1\n\tif a > 0 {\n\t\treturn\n\t}\n}"
        #expect(Indentation.detect(in: codeTabs) == .tabs)
        #expect(Indentation.detect(in: codeTabs).string == "\t")

        // Fichier en 2 espaces
        let code2Espaces = "def hello():\n  if True:\n    print(1)\n  return 0\n"
        #expect(Indentation.detect(in: code2Espaces) == .spaces(2))
        #expect(Indentation.detect(in: code2Espaces).string == "  ")

        // Fichier en 4 espaces
        let code4Espaces = "def hello():\n    if True:\n        print(1)\n    return 0\n"
        #expect(Indentation.detect(in: code4Espaces) == .spaces(4))
        #expect(Indentation.detect(in: code4Espaces).string == "    ")

        // Fichier mixte (tabs et espaces -> tabulation si tabs majoritaires)
        let codeMixte = "def hello():\n\tprint(1)\n\tprint(2)\n  print(3)\n"
        #expect(Indentation.detect(in: codeMixte) == .tabs)

        // Cas Claude : JSDoc en 4 espaces avec lignes ' * ...' (1 espace) -> 4
        let jsDoc = """
        /**
         * Documentation fonction
         * @param {string} nom
         */
        function bonjour(nom) {
            if (!nom) {
                return null;
            }
            return "Bonjour " + nom;
        }
        """
        #expect(Indentation.detect(in: jsDoc) == .spaces(4))

        // Cas Claude : Python avec alignement sous parenthèse -> 4
        let pythonAlign = """
        def calculer(x, y):
            total = fonction_tres_longue(x,
                                         y)
            if total > 0:
                return total
            return 0
        """
        #expect(Indentation.detect(in: pythonAlign) == .spaces(4))

        // Cas Claude : YAML en 2 -> 2
        let yaml2 = """
        serveur:
          port: 8080
          routes:
            - /accueil
            - /contact
        """
        #expect(Indentation.detect(in: yaml2) == .spaces(2))
    }

    @Test func choixDuGenreALOuverture() {
        // Nouveau document sans fichier -> markdown
        #expect(DocumentKind.forOpening(url: nil) == .markdown)

        // Fichiers reconnus par extension
        #expect(DocumentKind.forOpening(url: URL(fileURLWithPath: "/tmp/doc.md")) == .markdown)
        #expect(DocumentKind.forOpening(url: URL(fileURLWithPath: "/tmp/notes.txt")) == .plainText)
        #expect(DocumentKind.forOpening(url: URL(fileURLWithPath: "/tmp/app.py")) == .code(.python))

        // Fichiers markdown avec extension mdown ou mkd
        #expect(DocumentKind.forOpening(url: URL(fileURLWithPath: "/tmp/page.mdown")) == .markdown)
        #expect(DocumentKind.forOpening(url: URL(fileURLWithPath: "/tmp/page.mkd")) == .markdown)

        // Fichiers texte hors liste (Open With dans le Finder) -> plainText (pas markdown)
        #expect(DocumentKind.forOpening(url: URL(fileURLWithPath: "/tmp/serveur.log")) == .plainText)
        #expect(DocumentKind.forOpening(url: URL(fileURLWithPath: "/tmp/donnees.csv")) == .plainText)
        #expect(DocumentKind.forOpening(url: URL(fileURLWithPath: "/tmp/programme.c")) == .plainText)
    }

    @Test func indentationDeTeteEtSeparateurDeLigne() {
        let code = "def foo():\n    let a = 1\n\t\tlet b = 2\n  \t  let c = 3"
        // Ligne 0 : sans indentation
        #expect(Indentation.leading(ofLineAt: 0, in: code) == "")
        #expect(Indentation.leading(ofLineAt: 4, in: code) == "")

        // Ligne 1 : 4 espaces (index 11 à 24)
        #expect(Indentation.leading(ofLineAt: 11, in: code) == "    ")
        #expect(Indentation.leading(ofLineAt: 15, in: code) == "    ")
        #expect(Indentation.leading(ofLineAt: 24, in: code) == "    ")

        // Ligne 2 : 2 tabs
        let idxLigne2 = (code as NSString).range(of: "\t\tlet b").location
        #expect(Indentation.leading(ofLineAt: idxLigne2, in: code) == "\t\t")
        #expect(Indentation.leading(ofLineAt: idxLigne2 + 2, in: code) == "\t\t")

        // Ligne 3 : mixte "  \t  "
        let idxLigne3 = (code as NSString).range(of: "  \t  let c").location
        #expect(Indentation.leading(ofLineAt: idxLigne3 + 3, in: code) == "  \t  ")

        // Fin de ligne CRLF vs LF
        #expect(Indentation.lineEnding(in: "a\r\nb\r\nc") == "\r\n")
        #expect(Indentation.lineEnding(in: "a\nb\nc") == "\n")
        #expect(Indentation.lineEnding(in: "sans retour") == "\n")
    }

    @Test func reconnaissanceInfoStringCodeBlock() {
        #expect(DocumentKind.CodeLanguage(info: "swift") == .swift)
        #expect(DocumentKind.CodeLanguage(info: "py") == .python)
        #expect(DocumentKind.CodeLanguage(info: "python") == .python)
        #expect(DocumentKind.CodeLanguage(info: "js") == .javascript)
        #expect(DocumentKind.CodeLanguage(info: "javascript") == .javascript)
        #expect(DocumentKind.CodeLanguage(info: "ts") == .typescript)
        #expect(DocumentKind.CodeLanguage(info: "typescript") == .typescript)
        #expect(DocumentKind.CodeLanguage(info: "json") == .json)
        #expect(DocumentKind.CodeLanguage(info: "yml") == .yaml)
        #expect(DocumentKind.CodeLanguage(info: "yaml") == .yaml)
        #expect(DocumentKind.CodeLanguage(info: "sh") == .shell)
        #expect(DocumentKind.CodeLanguage(info: "bash") == .shell)
        #expect(DocumentKind.CodeLanguage(info: "shell") == .shell)
        #expect(DocumentKind.CodeLanguage(info: "zsh") == .shell)
        #expect(DocumentKind.CodeLanguage(info: "css") == .css)
        #expect(DocumentKind.CodeLanguage(info: "html") == .html)

        // Majuscules et espaces
        #expect(DocumentKind.CodeLanguage(info: "  PYTHON  ") == .python)
        #expect(DocumentKind.CodeLanguage(info: "Swift extra arguments") == .swift)

        // Langages inconnus ou vides
        #expect(DocumentKind.CodeLanguage(info: "") == nil)
        #expect(DocumentKind.CodeLanguage(info: "rust") == nil)
        #expect(DocumentKind.CodeLanguage(info: "cpp") == nil)
    }
}
