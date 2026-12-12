import Foundation
import Testing
@testable import SuperDownCore

/// Le défilement horizontal d'un tableau trop large (issue #9) : décalage borné, curseur montré, barre de défilement.
@Suite struct DefilementTableauTests {
    @Test func leDecalageEstBorne() {
        #expect(TableScroll.clamp(-20, content: 1000, visible: 600) == 0)
        #expect(TableScroll.clamp(150, content: 1000, visible: 600) == 150)
        #expect(TableScroll.clamp(900, content: 1000, visible: 600) == 400, "au plus la largeur cachée")
    }

    @Test func unTableauQuiTientNeDefilePas() {
        #expect(TableScroll.clamp(50, content: 400, visible: 600) == 0)
        #expect(TableScroll.clamp(50, content: 600, visible: 600) == 0)
        #expect(TableScroll.reveal(390, offset: 0, content: 400, visible: 600, margin: 10) == 0)
        #expect(TableScroll.thumb(offset: 0, content: 400, visible: 600) == nil, "pas de barre")
    }

    @Test func leCurseurEstMontre() {
        // Caché à droite : le tableau défile juste assez.
        #expect(TableScroll.reveal(800, offset: 0, content: 1000, visible: 600, margin: 10) == 210)
        // Déjà visible : rien ne bouge.
        #expect(TableScroll.reveal(300, offset: 100, content: 1000, visible: 600, margin: 10) == 100)
        // Caché à gauche.
        #expect(TableScroll.reveal(50, offset: 300, content: 1000, visible: 600, margin: 10) == 40)
        // Au bout du tableau : pas au-delà de la largeur cachée.
        #expect(TableScroll.reveal(1000, offset: 0, content: 1000, visible: 600, margin: 10) == 400)
        #expect(TableScroll.reveal(0, offset: 300, content: 1000, visible: 600, margin: 10) == 0)
    }

    @Test func laBarreSuitLeDecalage() throws {
        let debut = try #require(TableScroll.thumb(offset: 0, content: 1000, visible: 600))
        #expect(debut.x == 0 && debut.width == 360, "la part visible du tableau")
        let fin = try #require(TableScroll.thumb(offset: 400, content: 1000, visible: 600))
        #expect(fin.x + fin.width == 600, "collée au bord droit au bout")
        let etroite = try #require(TableScroll.thumb(offset: 0, content: 100_000, visible: 600))
        #expect(etroite.width == 24, "largeur minimale")
    }

    @Test func glisserLaBarre() {
        // Curseur de 360 sur une piste de 600 : 240 de course pour 400 de tableau caché.
        #expect(TableScroll.offset(draggingThumbBy: 120, from: 0, content: 1000, visible: 600) == 200)
        #expect(TableScroll.offset(draggingThumbBy: 1000, from: 0, content: 1000, visible: 600) == 400)
        #expect(TableScroll.offset(draggingThumbBy: -50, from: 0, content: 1000, visible: 600) == 0)
        #expect(TableScroll.offset(draggingThumbBy: 30, from: 0, content: 400, visible: 600) == 0, "tableau qui tient")
    }
}
