import Foundation

enum RowClick: Equatable {
    case nothing
    case wear
    case showBlocker
}

extension HatRowState {
    var isWornWithTheLoginOfAnother: Bool { isWearing && usageTrouble?.isAboutTheWornLogin == true }

    var click: RowClick {
        guard !isWearing || isWornWithTheLoginOfAnother else { return .nothing }

        return isSwitchable ? .wear : .showBlocker
    }
}
