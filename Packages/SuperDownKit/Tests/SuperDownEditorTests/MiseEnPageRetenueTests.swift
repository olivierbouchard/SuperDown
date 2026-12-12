import AppKit
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// La mise en page (File › Page Setup…) retenue d'un lancement à l'autre (Q142) : papier, orientation, marges et
/// échelle, dans les préférences de l'app, une seule pour toute l'app. Jamais dans le `.md`.
@MainActor @Suite(.serialized) struct MiseEnPageRetenueTests {
    /// Une mise en page qui n'est pas celle par défaut : A4 en paysage, marges différentes, échelle 80 %.
    func miseEnPageChoisie() -> NSPrintInfo {
        let info = NSPrintInfo()
        info.orientation = .landscape
        info.paperName = NSPrinter.PaperName("iso-a4")
        info.topMargin = 30
        info.bottomMargin = 40
        info.leftMargin = 50
        info.rightMargin = 60
        info.scalingFactor = 0.8
        return info
    }

    func memeMiseEnPage(_ a: NSPrintInfo, _ b: NSPrintInfo) -> Bool {
        abs(a.paperSize.width - b.paperSize.width) < 0.5 && abs(a.paperSize.height - b.paperSize.height) < 0.5
            && a.orientation == b.orientation && a.topMargin == b.topMargin && a.bottomMargin == b.bottomMargin
            && a.leftMargin == b.leftMargin && a.rightMargin == b.rightMargin && a.scalingFactor == b.scalingFactor
    }

    @Test func ecrireEtRelire() throws {
        let prefs = AppDefaults.temporary()
        let choisie = miseEnPageChoisie()
        PageSetupMemory.save(choisie, to: prefs)
        // Un « nouveau lancement » : une mise en page neuve, relue des préférences.
        let relue = NSPrintInfo()
        #expect(!memeMiseEnPage(relue, choisie))
        #expect(PageSetupMemory.restore(into: relue, from: prefs))
        #expect(memeMiseEnPage(relue, choisie))
        #expect(relue.orientation == .landscape)
        #expect(relue.paperSize.width > relue.paperSize.height)
        #expect(relue.paperName?.rawValue == "iso-a4")
    }

    @Test func papierSurMesureRelu() throws {
        let prefs = AppDefaults.temporary()
        let choisie = NSPrintInfo()
        choisie.paperSize = NSSize(width: 300, height: 500)
        choisie.leftMargin = 12
        PageSetupMemory.save(choisie, to: prefs)
        let relue = NSPrintInfo()
        #expect(PageSetupMemory.restore(into: relue, from: prefs))
        #expect(memeMiseEnPage(relue, choisie))
    }

    @Test func rienDeRetenuLaisseLesValeursParDefaut() throws {
        let prefs = AppDefaults.temporary()
        let relue = NSPrintInfo()
        #expect(!PageSetupMemory.restore(into: relue, from: prefs))
        #expect(memeMiseEnPage(relue, NSPrintInfo()))
    }

    @Test func valeursAbimeesIgnorees() throws {
        let bonne = PageSetupMemory.plist(miseEnPageChoisie())
        var abimees: [Any] = ["texte", 42, ["paperWidth": "large"]]
        for (cle, valeur) in [("paperWidth", -5.0), ("paperHeight", Double.nan), ("orientation", 7.0), ("topMargin", -1.0),
                              ("leftMargin", 10_000.0), ("scale", 0.0), ("scale", 1_000.0), ("bottomMargin", Double.infinity)]
            as [(String, Double)] {
            var d = bonne
            d[cle] = valeur
            abimees.append(d)
        }
        for cle in ["paperWidth", "paperHeight", "orientation", "topMargin", "bottomMargin", "leftMargin", "rightMargin", "scale"] {
            var d = bonne
            d[cle] = nil
            abimees.append(d)
        }
        // Les marges ne laissent plus de place pour le texte.
        var d = bonne
        d["leftMargin"] = 450.0
        d["rightMargin"] = 450.0
        abimees.append(d)
        for valeur in abimees {
            let prefs = AppDefaults.temporary()
            prefs.set(valeur, forKey: PageSetupMemory.key)
            let relue = NSPrintInfo()
            #expect(!PageSetupMemory.restore(into: relue, from: prefs), "\(valeur)")
            #expect(memeMiseEnPage(relue, NSPrintInfo()), "\(valeur)")
        }
        // La bonne, elle, est relue.
        let prefs = AppDefaults.temporary()
        prefs.set(bonne, forKey: PageSetupMemory.key)
        #expect(PageSetupMemory.restore(into: NSPrintInfo(), from: prefs))
    }

    @Test func seulsLesReglagesDePageSontRetenus() throws {
        // Ni imprimante, ni nombre de copies, ni fichier de destination : seulement la page.
        let prefs = AppDefaults.temporary()
        let info = miseEnPageChoisie()
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = URL(fileURLWithPath: "/tmp/x.pdf")
        info.dictionary()[NSPrintInfo.AttributeKey.copies] = 3
        PageSetupMemory.save(info, to: prefs)
        let d = try #require(prefs.dictionary(forKey: PageSetupMemory.key))
        #expect(Set(d.keys) == ["paperName", "paperWidth", "paperHeight", "orientation", "topMargin", "bottomMargin",
                                "leftMargin", "rightMargin", "scale"])
        let relue = NSPrintInfo()
        PageSetupMemory.restore(into: relue, from: prefs)
        #expect(relue.jobDisposition == NSPrintInfo().jobDisposition)
        #expect(relue.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] == nil)
    }
}
