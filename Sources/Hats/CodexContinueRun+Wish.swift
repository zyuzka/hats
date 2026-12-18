import Foundation

extension CodexContinueRun {
    static let switchedOff = "switchedOff"
    static let belowThreshold = "belowThreshold"

    struct Wish: Equatable {
        var isOn: Bool
        var warnPercent: Int?
        var savePercent: Int?
    }
}
