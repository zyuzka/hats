import Foundation

struct CodexAutoSwitchFailures: Equatable {
    private(set) var held: String?
    private var lastReason: String?

    private static func key(_ from: String, _ to: String) -> String { "\(from)>\(to)" }

    func allows(from: String, to: String) -> Bool { held != Self.key(from, to) }

    mutating func shouldWriteAFailure(from: String, to: String, reason: String) -> Bool {
        held = Self.key(from, to)
        defer { lastReason = reason }

        return lastReason != reason
    }

    mutating func aTimerPollCame() { held = nil }

    mutating func succeeded() {
        held = nil
        lastReason = nil
    }
}
