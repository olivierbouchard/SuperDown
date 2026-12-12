import Foundation
import Testing
@testable import SuperDownCore

/// SEC-1 (Q99) : ce que fait ⌘-clic sur un lien. Un faux disque : aucun fichier n'est lu ni ouvert.
@Suite("SecuriteLiensTests")
struct SecuriteLiensTests {
    let space = URL(fileURLWithPath: "/Espace")
    var page: URL { space.appendingPathComponent("Notes/page.md") }

    /// Le faux disque : les chemins qui existent, les dossiers, les fichiers exécutables, les liens symboliques.
    struct Disque {
        var fichiers: Set<String> = []
        var dossiers: Set<String> = []
        var executables: Set<String> = []
        var liens: [String: String] = [:]

        var fs: LinkFileSystem {
            LinkFileSystem { url in
                let p = liens[url.path] ?? url.path
                return LinkFileFacts(resolved: URL(fileURLWithPath: p),
                                     exists: fichiers.contains(p) || dossiers.contains(p) || executables.contains(p),
                                     isDirectory: dossiers.contains(p), isExecutable: executables.contains(p))
            }
        }
    }

    func decide(_ link: String, _ d: Disque = Disque(), page: URL? = nil, roots: [URL]? = nil) -> LinkAction {
        LinkPolicy.action(for: link, page: page ?? self.page, spaceRoots: roots ?? [space], fileSystem: d.fs)
    }

    @Test func webEtCourrielOuvertsSansDemander() {
        for link in ["https://example.com/a?b=c#d", "http://example.com", "HTTPS://EXAMPLE.COM", "mailto:a@example.com"] {
            #expect(decide(link) == .open(URL(string: link)!), "\(link)")
        }
    }

    @Test func wwwSansSchemaOuvertEnHttps() {
        #expect(decide("www.example.com/x") == .open(URL(string: "https://www.example.com/x")!))
    }

    @Test func pageDuSpaceOuverteDansLeSpace() {
        var d = Disque()
        d.fichiers = ["/Espace/Notes/autre page.md", "/Espace/Racine.markdown"]
        #expect(decide("autre%20page.md", d) == .openPage(URL(fileURLWithPath: "/Espace/Notes/autre page.md")))
        #expect(decide("autre page.md#titre", d) == .openPage(URL(fileURLWithPath: "/Espace/Notes/autre page.md")))
        #expect(decide("../Racine.markdown", d) == .openPage(URL(fileURLWithPath: "/Espace/Racine.markdown")))
        #expect(decide("file:///Espace/Racine.markdown", d) == .openPage(URL(fileURLWithPath: "/Espace/Racine.markdown")))
        #expect(decide("/Espace/Racine.markdown", d) == .openPage(URL(fileURLWithPath: "/Espace/Racine.markdown")))
    }

    @Test func pageDuSpaceAbsenteNeFaitRien() {
        #expect(decide("introuvable.md") == .none)
    }

    @Test func pageMarkdownHorsDuSpaceDemande() {
        var d = Disque()
        d.fichiers = ["/Ailleurs/page.md"]
        #expect(decide("/Ailleurs/page.md", d) == .confirm(URL(fileURLWithPath: "/Ailleurs/page.md")))
        // Une page ouverte seule (sans Space) : même un .md voisin demande.
        d.fichiers.insert("/Espace/Notes/voisine.md")
        #expect(decide("voisine.md", d, roots: []) == .confirm(URL(fileURLWithPath: "/Espace/Notes/voisine.md")))
    }

    @Test func espaceDontLeNomCommenceParCeluiDuSpaceNEstPasLeSpace() {
        var d = Disque()
        d.fichiers = ["/Espace2/page.md"]
        #expect(decide("/Espace2/page.md", d) == .confirm(URL(fileURLWithPath: "/Espace2/page.md")))
    }

    @Test func autresFichiersEtDossiersDemandent() {
        var d = Disque()
        d.fichiers = ["/Espace/Notes/rapport.pdf"]
        d.dossiers = ["/Espace/Notes/Images"]
        #expect(decide("rapport.pdf", d) == .confirm(URL(fileURLWithPath: "/Espace/Notes/rapport.pdf")))
        #expect(decide("Images", d) == .confirm(URL(fileURLWithPath: "/Espace/Notes/Images")))
    }

    @Test func autresSchemasDemandentAvecLAdresseEntiere() {
        for link in ["smb://serveur.example/partage", "ssh://hote.example", "x-apple.systempreferences:com.apple.preference.security",
                     "javascript:alert(1)", "ftp://example.com/f", "superdown://open?path=/"] {
            #expect(decide(link) == .confirm(URL(string: link)!), "\(link)")
        }
    }

    @Test func applicationsEtScriptsRefuses() {
        var d = Disque()
        d.dossiers = ["/System/Applications/Calculator.app", "/Espace/Notes/Outil.APP"]
        d.fichiers = ["/tmp/x.command", "/Espace/Notes/install.sh", "/Espace/Notes/a.tool", "/Espace/Notes/b.terminal",
                      "/Espace/Notes/c.workflow", "/Espace/Notes/d.scpt", "/Espace/Notes/e.py", "/Espace/Notes/f.fileloc",
                      "/Espace/Notes/g.pkg"]
        let refusees = ["file:///System/Applications/Calculator.app", "file:///System/Applications/Calculator.app/",
                        "Outil.APP", "file:///tmp/x.command", "/tmp/x.command", "install.sh", "a.tool", "b.terminal",
                        "c.workflow", "d.scpt", "e.py", "f.fileloc", "g.pkg"]
        for link in refusees {
            guard case .refuse = decide(link, d) else { Issue.record("\(link) : \(decide(link, d))"); continue }
        }
        // Refusé même s'il n'existe pas (encore) : l'extension suffit.
        guard case .refuse = decide("absent.command") else { Issue.record("absent.command"); return }
    }

    @Test func fichierExecutableSansExtensionRefuse() {
        var d = Disque()
        d.executables = ["/Espace/Notes/lancer", "/System/Applications/Calculator.app/Contents/MacOS/Calculator"]
        #expect(decide("lancer", d) == .refuse(URL(fileURLWithPath: "/Espace/Notes/lancer")))
        guard case .refuse = decide("file:///System/Applications/Calculator.app/Contents/MacOS/Calculator", d) else {
            Issue.record("exécutable dans un .app"); return
        }
    }

    @Test func lienSymboliqueVersUnScriptRefuse() {
        var d = Disque()
        d.fichiers = ["/tmp/x.command"]
        d.liens = ["/Espace/Notes/doc.md": "/tmp/x.command"]
        guard case .refuse = decide("doc.md", d) else { Issue.record("\(decide("doc.md", d))"); return }
    }

    @Test func pageDuSpaceExecutableResteUnePage() {
        // Un .md marqué exécutable (archive, dépôt) s'ouvre dans SuperDown, jamais lancé : pas de raison de refuser.
        var d = Disque()
        d.executables = ["/Espace/Notes/autre.md"]
        #expect(decide("autre.md", d) == .openPage(URL(fileURLWithPath: "/Espace/Notes/autre.md")))
    }

    @Test func documentJamaisEnregistreEtCheminsVides() {
        #expect(LinkPolicy.action(for: "autre.md", page: nil, spaceRoots: [], fileSystem: Disque().fs) == .none)
        #expect(decide("") == .none)
        #expect(decide("   ") == .none)
        #expect(decide("#titre") == .none)
    }

    @Test func dossierDuSpaceViaUnLienSymbolique() {
        // Le Space est ouvert par un chemin qui passe par un lien symbolique (/tmp → /private/tmp) : la page garde le
        // chemin du Space (celui de la barre latérale).
        var d = Disque()
        d.fichiers = ["/private/tmp/E/b.md"]
        d.liens = ["/tmp/E/b.md": "/private/tmp/E/b.md", "/tmp/E": "/private/tmp/E"]
        let page = URL(fileURLWithPath: "/tmp/E/a.md")
        #expect(decide("b.md", d, page: page, roots: [URL(fileURLWithPath: "/tmp/E")])
                == .openPage(URL(fileURLWithPath: "/tmp/E/b.md")))
    }

    @Test func vraiDisque() throws {
        // Le disque réel : un script marqué exécutable est refusé, un .md du Space s'ouvre comme page.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("superdown-liens-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appendingPathComponent("lancer")
        try Data("#!/bin/sh\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try Data("# b\n".utf8).write(to: dir.appendingPathComponent("b.md"))
        let page = dir.appendingPathComponent("a.md")
        guard case .refuse = LinkPolicy.action(for: "lancer", page: page, spaceRoots: [dir]) else {
            Issue.record("script exécutable"); return
        }
        guard case .openPage(let url) = LinkPolicy.action(for: "b.md", page: page, spaceRoots: [dir]) else {
            Issue.record("page du Space"); return
        }
        #expect(url.lastPathComponent == "b.md")
    }
}

/// SEC-2 (Q100) : les images du web se chargent d'office dans un Space, pas dans une page ouverte seule.
@Suite("ImagesDistantesTests")
struct ImagesDistantesTests {
    @Test func reglageParDefautDansUnSpaceSeulement() {
        #expect(RemoteImages.default == .inSpaces)
        #expect(RemoteImages.inSpaces.allows(inSpace: true))
        #expect(!RemoteImages.inSpaces.allows(inSpace: false))
    }

    @Test func toujoursEtJamais() {
        #expect(RemoteImages.always.allows(inSpace: false))
        #expect(RemoteImages.always.allows(inSpace: true))
        #expect(!RemoteImages.never.allows(inSpace: true))
        #expect(!RemoteImages.never.allows(inSpace: false))
    }

    @Test func valeurEnregistree() {
        #expect(RemoteImages(stored: nil) == .inSpaces)
        #expect(RemoteImages(stored: "n'importe quoi") == .inSpaces)
        #expect(RemoteImages(stored: "always") == .always)
        #expect(RemoteImages(stored: "never") == .never)
        #expect(RemoteImages.key == "remoteImages")
    }
}
