import Foundation
import Testing
@testable import SuperDownCore

/// ENR-3 (audit du 2026-11-14) : renommer en changeant seulement la casse ne cache plus jamais le fichier.
@Suite(.serialized) struct RenommageCasseTests {
    /// Un disque APFS sensible à la casse (comme un serveur Linux), monté sans paraître dans le Finder.
    final class DisqueSensibleALaCasse {
        let image: URL
        let url: URL
        init() throws {
            let base = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-casse-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            image = base.appendingPathComponent("casse.dmg")
            url = base.appendingPathComponent("mnt", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Self.hdiutil(["create", "-size", "8m", "-fs", "Case-sensitive APFS", "-volname", "casse", "-quiet", image.path])
            try Self.hdiutil(["attach", "-nobrowse", "-noautoopen", "-quiet", "-mountpoint", url.path, image.path])
        }
        deinit {
            try? Self.hdiutil(["detach", "-quiet", "-force", url.path])
            try? FileManager.default.removeItem(at: image.deletingLastPathComponent())
        }
        static func hdiutil(_ args: [String]) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            p.arguments = args
            try p.run()
            p.waitUntilExit()
            if p.terminationStatus != 0 { throw CocoaError(.fileWriteUnknown) }
        }
        func ecrire(_ nom: String, _ texte: String) throws { try Data(texte.utf8).write(to: url.appendingPathComponent(nom)) }
        func lire(_ nom: String) -> String? { try? String(contentsOf: url.appendingPathComponent(nom), encoding: .utf8) }
        var noms: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).filter { !$0.hasPrefix(".fseventsd") }.sorted() }
    }

    func page(_ dossier: URL, _ titre: String) throws -> LibraryNode {
        try #require(Library.children(of: dossier).first { $0.title == titre })
    }

    @Test func casseSeuleSurUnDisqueSensibleQuandLeNomExisteDeja() throws {
        let d = try DisqueSensibleALaCasse()
        try d.ecrire("notes.md", "petit")
        try d.ecrire("Notes.md", "grand")
        #expect(throws: LibraryError.nameTaken) { try LibraryOperations.rename(try page(d.url, "notes"), to: "Notes") }
        #expect(d.lire("notes.md") == "petit")
        #expect(d.lire("Notes.md") == "grand")
        #expect(!d.noms.contains { $0.hasPrefix(".superdown-") })
    }

    @Test func casseSeuleSurUnDisqueSensibleSansAutreFichier() throws {
        let d = try DisqueSensibleALaCasse()
        try d.ecrire("notes.md", "texte")
        let r = try LibraryOperations.rename(try page(d.url, "notes"), to: "Notes")
        #expect(r.title == "Notes")
        #expect(d.noms.filter { !$0.hasPrefix(".") } == ["Notes.md"])
        #expect(d.lire("Notes.md") == "texte")
    }

    @Test func secondRenommageEnEchecRemetLAncienNom() throws {
        let d = try DossierTemp(["notes.md"])
        let avant = LibraryOperations.moveItemAction
        defer { LibraryOperations.moveItemAction = avant }
        // La connexion tombe entre les deux renommages : le second échoue.
        LibraryOperations.moveItemAction = { a, b in
            if a.lastPathComponent.hasPrefix(".superdown-"), !b.lastPathComponent.hasPrefix(".superdown-") {
                LibraryOperations.moveItemAction = avant
                throw CocoaError(.fileWriteUnknown)
            }
            try FileManager.default.moveItem(at: a, to: b)
        }
        #expect(throws: (any Error).self) { try LibraryOperations.rename(try page(d.url, "notes"), to: "Notes") }
        let noms = try FileManager.default.contentsOfDirectory(atPath: d.url.path)
        #expect(noms == ["notes.md"])
    }

    @Test func renommageInterrompuRetrouveAuProchainAffichage() throws {
        let d = try DossierTemp(["Autre.md"])
        // Un renommage coupé (app arrêtée, volume perdu) a laissé le fichier sous son nom temporaire caché.
        let reste = d.url.appendingPathComponent(".superdown-\(UUID().uuidString)-Notes.md")
        try Data("texte".utf8).write(to: reste)
        #expect(d.titres() == ["Autre", "Notes"])
        #expect(try String(contentsOf: d.url.appendingPathComponent("Notes.md"), encoding: .utf8) == "texte")
        #expect(!FileManager.default.fileExists(atPath: reste.path))
        // Son ancien nom est pris entre-temps : un nom libre, sans rien écraser.
        let second = d.url.appendingPathComponent(".superdown-\(UUID().uuidString)-Notes.md")
        try Data("second".utf8).write(to: second)
        #expect(d.titres() == ["Autre", "Notes", "Notes 2"])
        #expect(try String(contentsOf: d.url.appendingPathComponent("Notes.md"), encoding: .utf8) == "texte")
    }
}
