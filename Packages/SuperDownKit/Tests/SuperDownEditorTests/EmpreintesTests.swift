import Foundation
import Testing
@testable import SuperDownEditor
@testable import SuperDownCore

/// Après une frappe, seules les lignes dont l'empreinte change sont remises en forme : une empreinte ne doit dépendre
/// que de la ligne elle-même (positions relatives à son début), sinon tout le document est refait à chaque touche.
@Suite struct EmpreintesTests {
    @Test func uneTacheApresLaFrappeGardeSonEmpreinte() {
        // La case d'une tâche (`taskBox`) est une position absolue : taper au-dessus la décale.
        let avant = EditorController.signatures(of: Analyzer.analyze("Un paragraphe.\n\n- [ ] Tâche\n- [x] Faite\n"))
        let apres = EditorController.signatures(of: Analyzer.analyze("Un paragraphe un peu plus long.\n\n- [ ] Tâche\n- [x] Faite\n"))
        #expect(avant.count == apres.count)
        #expect(avant[0] != apres[0])
        #expect(avant[2] == apres[2])
        #expect(avant[3] == apres[3])
    }

    @Test func laCaseDeplaceeDansSaLigneChangeLEmpreinte() {
        // Mêmes caractères visibles et même allure, case à un autre endroit de la ligne : l'empreinte change.
        let a = Analyzer.analyze("- [ ] Tâche\n")
        var b = a
        b.styles[0].taskBox = a.styles[0].taskBox.map { NSRange(location: $0.location + 1, length: $0.length) }
        #expect(EditorController.signatures(of: a)[0] != EditorController.signatures(of: b)[0])
    }
}
