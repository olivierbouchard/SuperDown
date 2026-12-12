import Foundation
import Testing
@testable import SuperDownCore

@Suite("FinderSyncLogicTests")
struct FinderSyncLogicTests {

    @Test func dossiersEligiblesAvecOuSansExtension() {
        for name in ["MonDossier", "dossier.md", "dossier.swift"] {
            let item = FinderSyncItem(url: URL(fileURLWithPath: "/tmp/\(name)"), isDirectory: true)
            #expect(FinderSyncLogic.isEligible(item))
            #expect(FinderSyncLogic.isEligibleSelection([item]))
        }
    }

    @Test func urlDistanteRefuseeMemeAvecUneExtensionEditable() {
        let item = FinderSyncItem(url: URL(string: "https://example.com/doc.md")!, isDirectory: false)
        #expect(!FinderSyncLogic.isEligible(item))
    }

    @Test func fichiersMarkdownEligibles() {
        let extensions = ["md", "markdown", "mdown", "mkd", "MD", "MARKDOWN"]
        for ext in extensions {
            let item = FinderSyncItem(url: URL(fileURLWithPath: "/tmp/doc.\(ext)"), isDirectory: false)
            #expect(FinderSyncLogic.isEligible(item), "Extension \(ext) devrait être éligible")
        }
    }

    @Test func fichiersTexteEtCodeEligibles() {
        let extensions = ["txt", "swift", "py", "js", "ts", "json", "yml", "yaml", "sh", "zsh", "css", "html", "TXT", "SWIFT"]
        for ext in extensions {
            let item = FinderSyncItem(url: URL(fileURLWithPath: "/tmp/source.\(ext)"), isDirectory: false)
            #expect(FinderSyncLogic.isEligible(item), "Extension \(ext) devrait être éligible")
        }
    }

    @Test func fichiersHorsListeRefuses() {
        let nonEligibles = ["png", "jpg", "pdf", "zip", "exe", "c", "cpp", "h", "docx", "mp3"]
        for ext in nonEligibles {
            let item = FinderSyncItem(url: URL(fileURLWithPath: "/tmp/fichier.\(ext)"), isDirectory: false)
            #expect(!FinderSyncLogic.isEligible(item), "Extension \(ext) ne devrait PAS être éligible")
        }
    }

    @Test func selectionEligibleSeulementSiTousLesElementsSontEligibles() {
        let folder = FinderSyncItem(url: URL(fileURLWithPath: "/tmp/Dossier"), isDirectory: true)
        let md = FinderSyncItem(url: URL(fileURLWithPath: "/tmp/doc.md"), isDirectory: false)
        let swift = FinderSyncItem(url: URL(fileURLWithPath: "/tmp/code.swift"), isDirectory: false)
        let png = FinderSyncItem(url: URL(fileURLWithPath: "/tmp/image.png"), isDirectory: false)

        #expect(FinderSyncLogic.isEligibleSelection([md, swift]))
        #expect(FinderSyncLogic.isEligibleSelection([folder, md, swift]))
        #expect(!FinderSyncLogic.isEligibleSelection([md, png]))
        #expect(!FinderSyncLogic.isEligibleSelection([folder, md, png]))
        #expect(!FinderSyncLogic.isEligibleSelection([]))
    }

    @Test func constructionEtLectureURLSimple() {
        let path = "/Users/test/Documents/Notes.md"
        guard let url = FinderSyncLogic.makeOpenURL(paths: [path]) else {
            Issue.record("makeOpenURL a renvoyé nil")
            return
        }
        #expect(url.scheme == "superdown")
        #expect(url.host == "open")

        let parsed = FinderSyncLogic.parseOpenURL(url)
        #expect(parsed == [path])
    }

    @Test func constructionEtLectureURLAvecEspacesEtAccents() {
        let paths = [
            "/Users/test/Dossier avec espaces/Mon document.md",
            "/Users/test/Dossier d'été/résumé & notes.txt"
        ]
        guard let url = FinderSyncLogic.makeOpenURL(paths: paths) else {
            Issue.record("makeOpenURL a renvoyé nil")
            return
        }

        let parsed = FinderSyncLogic.parseOpenURL(url)
        #expect(parsed == paths)
    }

    @Test func urlMalformeeRefusee() {
        #expect(FinderSyncLogic.makeOpenURL(paths: []) == nil)

        // Mauvais schéma
        let httpURL = URL(string: "http://open?path=/tmp/test.md")!
        #expect(FinderSyncLogic.parseOpenURL(httpURL) == nil)

        // Mauvais hôte
        let wrongHost = URL(string: "superdown://other?path=/tmp/test.md")!
        #expect(FinderSyncLogic.parseOpenURL(wrongHost) == nil)

        // Sans paramètre path
        let noPath = URL(string: "superdown://open")!
        #expect(FinderSyncLogic.parseOpenURL(noPath) == nil)

        // Paramètre path vide
        let emptyPath = URL(string: "superdown://open?path=")!
        #expect(FinderSyncLogic.parseOpenURL(emptyPath) == nil)
    }

    @Test func reglageParDefautEteint() {
        #expect(FinderSyncLogic.defaultEnabled == false)
    }
}
