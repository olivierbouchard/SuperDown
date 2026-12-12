import Testing
@testable import SuperDownCore

/// `pluginkit -m -v -i com.example.superdown.FinderSync` : la seule copie élue de l'extension (celle que le Finder
/// utilise), son choix (« + » activée, « - » ignorée, espace : jamais choisie) et son chemin après la dernière
/// tabulation. Sorties recopiées de macOS 27.
@Suite struct EtatExtensionFinderTests {
    let notre = "/Applications/SuperDown.app/Contents/PlugIns/SuperDownFinderSync.appex"
    let maison = "/Users/marie"

    func ligne(_ choix: String, _ chemin: String) -> String {
        "\(choix)    com.example.superdown.FinderSync(0.8.0)\t71C9B2F2-B290-4423-BBFC-E762827F0B86\t2026-10-31 19:39:39 +0000\t\(chemin)\n (1 plug-in)\n"
    }

    @Test func notreCopieActivee() {
        #expect(FinderExtensionState.parse(electedListing: ligne("+", notre), ownAppex: notre, home: maison)
                == FinderExtensionState(enabled: true))
    }

    @Test func notreCopieIgnoreeOuJamaisChoisie() {
        #expect(FinderExtensionState.parse(electedListing: ligne("-", notre), ownAppex: notre, home: maison)
                == FinderExtensionState(enabled: false))
        let jamais = "    com.example.superdown.FinderSync(0.8.0)\t71C9\t2026-10-31 19:39:39 +0000\t\(notre)\n (1 plug-in)\n"
        #expect(FinderExtensionState.parse(electedListing: jamais, ownAppex: notre, home: maison)
                == FinderExtensionState(enabled: false))
    }

    /// Une autre copie est élue : l'interrupteur montre son état (c'est son menu que montre le Finder) et son app.
    @Test func autreCopieEluee() {
        let autre = "/Users/marie/Downloads/SuperDown.app/Contents/PlugIns/SuperDownFinderSync.appex"
        #expect(FinderExtensionState.parse(electedListing: ligne("+", autre), ownAppex: notre, home: maison)
                == FinderExtensionState(enabled: true, otherCopy: "~/Downloads/SuperDown.app"))
        let ailleurs = "/Volumes/Disque/SuperDown 2.app/Contents/PlugIns/SuperDownFinderSync.appex"
        #expect(FinderExtensionState.parse(electedListing: ligne("-", ailleurs), ownAppex: notre, home: maison)
                == FinderExtensionState(enabled: false, otherCopy: "/Volumes/Disque/SuperDown 2.app"))
    }

    /// Même copie écrite autrement (`/./`, barre finale) : c'est la nôtre.
    @Test func memeCheminEcritAutrement() {
        #expect(FinderExtensionState.parse(electedListing: ligne("+", notre), ownAppex: "/Applications/./SuperDown.app/Contents/PlugIns/SuperDownFinderSync.appex/",
                                           home: maison) == FinderExtensionState(enabled: true))
    }

    /// Aucune copie inscrite (sortie vide ou « (0 plug-ins) ») : éteint, pas d'autre copie.
    @Test func aucuneCopie() {
        for sortie in ["", "  (0 plug-ins)\n", "match: no matches\n"] {
            #expect(FinderExtensionState.parse(electedListing: sortie, ownAppex: notre, home: maison)
                    == FinderExtensionState(enabled: false))
        }
    }

    /// Un dossier nommé comme la maison mais plus long n'est pas abrégé en « ~ ».
    @Test func maisonAbregeeSeulementSiCEstElle() {
        let voisin = "/Users/marie2/SuperDown.app/Contents/PlugIns/SuperDownFinderSync.appex"
        #expect(FinderExtensionState.parse(electedListing: ligne("+", voisin), ownAppex: notre, home: maison).otherCopy
                == "/Users/marie2/SuperDown.app")
    }
}
