import Foundation
import Observation

enum SuperDownSettingsTab: String, CaseIterable, Identifiable {
    case general = "General", editor = "Editor", spaces = "Spaces", viewers = "Viewers", updates = "Updates"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .editor: "square.and.pencil"
        case .spaces: "folder"
        case .viewers: "eye"
        case .updates: "arrow.down.circle"
        }
    }
}

@Observable final class SettingsSelection {
    static let shared = SettingsSelection()
    var tab = SuperDownSettingsTab.general
}
