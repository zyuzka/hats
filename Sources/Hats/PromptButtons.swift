import Foundation

enum PromptKeys: Equatable {
    case enterPicksTheFirst
    case enterCancels
}

enum PromptButtons {
    static func leftToRight(_ titles: [String]) -> [(index: Int, title: String)] {
        titles.enumerated().map { (index: $0.offset, title: $0.element) }.reversed()
    }

    static func isDefault(_ index: Int, of count: Int, keys: PromptKeys) -> Bool {
        switch keys {
        case .enterPicksTheFirst: return index == 0
        case .enterCancels: return index == count - 1
        }
    }

    static func isCancel(_ index: Int, of count: Int) -> Bool { index == count - 1 }

    static func shouldTakeEscapeBesideEnter(_ index: Int, of count: Int, keys: PromptKeys) -> Bool {
        keys == .enterCancels && isDefault(index, of: count, keys: keys) && isCancel(index, of: count)
    }

    static func dismissed(of count: Int) -> Int { count - 1 }
}
