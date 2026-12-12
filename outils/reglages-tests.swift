import Foundation

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fputs("✗ \(message)\n", stderr); exit(1) }
    print("✓ \(message)")
}

check(SuperDownSettingsTab.allCases.map(\.rawValue) == ["General", "Editor", "Spaces", "Viewers", "Updates"], "Ordre et conservation des rubriques")
check(SuperDownSettingsTab.allCases.map(\.symbol) == ["gearshape", "square.and.pencil", "folder", "eye", "arrow.down.circle"], "Symboles des rubriques")
let state = SettingsSelection()
check(state.tab == .general, "General au lancement")
state.tab = .viewers
check(state.tab == .viewers, "Section conservée pendant la session")
check(SettingsSelection.shared === SettingsSelection.shared, "Sélection partagée entre ouvertures")
SettingsSelection.shared.tab = .spaces
check(SettingsSelection.shared.tab == .spaces, "Réouverture conserve la section")
