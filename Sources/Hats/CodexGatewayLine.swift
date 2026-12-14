import Foundation
import NIOHTTP1

enum CodexGatewayWaiting {
    case request(HTTPRequestHead, Data)
    case tooLarge
}

struct CodexGatewayLine {
    static let mostWaiting = 8

    private var items: [CodexGatewayWaiting] = []
    var isClosing = false
    var owesABadRequest = false

    mutating func isQueued(_ item: CodexGatewayWaiting) -> Bool {
        guard items.count < Self.mostWaiting else { return false }
        items.append(item)

        return true
    }

    mutating func findTheFirst() -> CodexGatewayWaiting? {
        guard !isClosing, !items.isEmpty else { return nil }

        return items.removeFirst()
    }

    mutating func drop() {
        items = []
    }
}
