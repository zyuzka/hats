import SwiftUI

enum SettingsTab: Hashable {
    case general
    case hats
    case autoSwitch
    case context
    case gateway
}

final class SettingsTabChoice: ObservableObject {
    @Published var tab = SettingsTab.general
}
