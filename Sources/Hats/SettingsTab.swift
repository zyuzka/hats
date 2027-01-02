import SwiftUI

enum SettingsTab: Hashable {
    case general
    case hats
    case autoSwitch
    case gateway
    case context
}

final class SettingsTabChoice: ObservableObject {
    @Published var tab = SettingsTab.general

    static func getTabOnOpening(
        asked: SettingsTab?,
        shown: SettingsTab,
        isTheWindowOpen: Bool
    ) -> SettingsTab {
        if let asked { return asked }

        return isTheWindowOpen ? shown : .general
    }
}
