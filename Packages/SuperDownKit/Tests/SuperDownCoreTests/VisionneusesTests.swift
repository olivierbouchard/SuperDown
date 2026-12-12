import Foundation
import Testing
@testable import SuperDownCore

/// Les visionneuses : la famille d'un fichier d'après son type, Quick Look ou page simple selon les cases cochées
/// (Settings › Viewers), et ces cases retenues.
struct VisionneusesTests {
    static func famille(_ nom: String) -> ViewerFamily? { ViewerFamily.family(of: URL(fileURLWithPath: "/tmp/\(nom)")) }

    @Test func imagesParConformite() {
        for n in ["a.png", "a.jpg", "a.heic", "a.gif", "a.tiff", "a.svg", "A.PNG"] { #expect(Self.famille(n) == .images, "\(n)") }
    }

    @Test func pdf() {
        #expect(Self.famille("a.pdf") == .pdf)
    }

    @Test func documentsOffice() {
        for n in ["a.doc", "a.docx", "a.xls", "a.xlsx", "a.ppt", "a.pptx", "a.pages", "a.numbers", "a.key", "a.rtf",
                  "Rapport.DOCX", "Notes.RTF"] {
            #expect(Self.famille(n) == .office, "\(n)")
        }
    }

    @Test func videoEtAudio() {
        for n in ["a.mp4", "a.mov", "a.m4v", "a.mp3", "a.wav", "a.m4a", "a.aiff"] { #expect(Self.famille(n) == .media, "\(n)") }
    }

    @Test func texteEtCode() {
        for n in ["a.txt", "a.json", "a.swift", "a.py", "a.js", "a.csv", "a.html", "a.xml", "a.sh", "a.yaml", "a.c"] {
            #expect(Self.famille(n) == .text, "\(n)")
        }
    }

    @Test func sansFamille() {
        for n in ["a.zip", "a.dmg", "Application.app", "a.sqlite", "LICENSE", "a.unknownext", "a.pkg"] {
            #expect(Self.famille(n) == nil, "\(n)")
        }
    }

    @Test func choixSelonLesCases() {
        let tout = Set(ViewerFamily.allCases)
        let png = URL(fileURLWithPath: "/tmp/a.png")
        let zip = URL(fileURLWithPath: "/tmp/a.zip")
        #expect(ViewerChoice.choice(for: png, enabled: tout) == .quickLook)
        #expect(ViewerChoice.choice(for: png, enabled: tout.subtracting([.images])) == .simplePage)
        #expect(ViewerChoice.choice(for: png, enabled: [.pdf, .text]) == .simplePage)
        #expect(ViewerChoice.choice(for: png, enabled: [.images]) == .quickLook)
        #expect(ViewerChoice.choice(for: zip, enabled: tout) == .simplePage)
        #expect(ViewerChoice.choice(for: zip, enabled: []) == .simplePage)
    }

    @Test func reglePaleOuNon() {
        let tout = Set(ViewerFamily.allCases)
        let png = URL(fileURLWithPath: "/tmp/photo.png")
        let pdf = URL(fileURLWithPath: "/tmp/doc.pdf")
        let zip = URL(fileURLWithPath: "/tmp/archive.zip")
        let docx = URL(fileURLWithPath: "/tmp/notes.docx")

        // Fichier avec visionneuse cochée : couleur normale (non pâle)
        #expect(ViewerFamily.isPale(url: png, enabled: tout) == false)
        #expect(ViewerFamily.isPale(url: pdf, enabled: tout) == false)
        #expect(ViewerFamily.isPale(url: docx, enabled: tout) == false)

        // Fichier dont la visionneuse est décochée : pâle
        #expect(ViewerFamily.isPale(url: png, enabled: tout.subtracting([.images])) == true)
        #expect(ViewerFamily.isPale(url: pdf, enabled: tout.subtracting([.pdf])) == true)
        #expect(ViewerFamily.isPale(url: docx, enabled: tout.subtracting([.office])) == true)

        // Fichier sans visionneuse : toujours pâle
        #expect(ViewerFamily.isPale(url: zip, enabled: tout) == true)
        #expect(ViewerFamily.isPale(url: zip, enabled: []) == true)
    }

    @Test func toutesLesFamillesCocheesParDefaut() throws {
        let (defaults, nettoyer) = try Self.reglages()
        defer { nettoyer() }
        let r = ViewerSettings(defaults: defaults)
        #expect(r.enabled == Set(ViewerFamily.allCases))
        #expect(ViewerFamily.allCases.count == 6)
    }

    @Test func reglagesRetenus() throws {
        let (defaults, nettoyer) = try Self.reglages()
        defer { nettoyer() }
        var r = ViewerSettings(defaults: defaults)
        r.set(.pdf, enabled: false)
        r.set(.media, enabled: false)
        #expect(!r.isEnabled(.pdf) && !r.isEnabled(.media) && r.isEnabled(.images))
        let relu = ViewerSettings(defaults: defaults)
        #expect(relu.enabled == [.images, .office, .text, .diagrams])
        var autre = relu
        autre.set(.pdf, enabled: true)
        #expect(ViewerSettings(defaults: defaults).enabled == [.images, .office, .text, .pdf, .diagrams])
    }

    static func reglages() throws -> (UserDefaults, () -> Void) {
        let suite = UUID().uuidString
        return (AppDefaults.temporary(name: suite), { AppDefaults.erase(suite) })
    }
}
