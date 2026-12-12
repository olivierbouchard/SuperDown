import CoreGraphics
import Testing
@testable import SuperDownCore

/// Issue #20 (captures floues) : la taille d'une image montrée à 100 % (1 pixel d'image = 1 pixel d'écran, Q178) ; la
/// fenêtre qui la montre ; quand l'image s'affiche pixel pour pixel.
@Suite struct EchelleImagesTests {
    // MARK: 100 %

    @Test func tailleReelleSelonLEcran() {
        let px = CGSize(width: 1182, height: 800)
        #expect(ImageScale.actualSize(pixels: px, backingScale: 2) == CGSize(width: 591, height: 400))
        #expect(ImageScale.actualSize(pixels: px, backingScale: 1) == CGSize(width: 1182, height: 800))
        #expect(ImageScale.actualSize(pixels: CGSize(width: 1183, height: 3), backingScale: 2) == CGSize(width: 591.5, height: 1.5))
    }

    @Test func fenetreAu85PourCentDeLEcranAuPlus() {
        let ecran = CGSize(width: 1440, height: 900)
        #expect(ImageScale.viewerContentSize(image: CGSize(width: 591, height: 400), screen: ecran)
                == CGSize(width: 591, height: 400))
        #expect(ImageScale.viewerContentSize(image: CGSize(width: 3000, height: 2000), screen: ecran)
                == CGSize(width: 1224, height: 765))
        // Large mais basse : seule la largeur est bornée (la vue défile de côté).
        #expect(ImageScale.viewerContentSize(image: CGSize(width: 3000, height: 200), screen: ecran)
                == CGSize(width: 1224, height: 200))
        // Minuscule : la fenêtre garde une taille utilisable.
        let petite = ImageScale.viewerContentSize(image: CGSize(width: 10, height: 10), screen: ecran)
        #expect(petite.width >= 200 && petite.height >= 100)
    }

    // MARK: Pixel pour pixel

    @Test func pixelPourPixel() {
        #expect(ImageScale.isOneToOne(pixels: CGSize(width: 1182, height: 800), points: CGSize(width: 591, height: 400), scale: 2))
        #expect(ImageScale.isOneToOne(pixels: CGSize(width: 591, height: 400), points: CGSize(width: 591, height: 400), scale: 1))
        // Hauteur arrondie au pixel près lors du décodage : encore pixel pour pixel.
        #expect(ImageScale.isOneToOne(pixels: CGSize(width: 1183, height: 801), points: CGSize(width: 591.5, height: 400.25), scale: 2))
        #expect(!ImageScale.isOneToOne(pixels: CGSize(width: 1182, height: 800), points: CGSize(width: 720, height: 487), scale: 2))
        #expect(!ImageScale.isOneToOne(pixels: CGSize(width: 1182, height: 800), points: CGSize(width: 591, height: 400), scale: 1))
    }
}
