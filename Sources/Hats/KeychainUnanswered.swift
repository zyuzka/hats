import Foundation

struct SlotStillWaiting: Error {}

extension Error {
    var isASilentKeychain: Bool { self is KeychainUnanswered || self is SlotStillWaiting }
}

struct KeychainUnanswered: LocalizedError, Equatable {
    let operation: String
    let seconds: TimeInterval

    var errorDescription: String? { "\(operation) failed: \(Self.getDetail(after: seconds))" }

    static func getDetail(after seconds: TimeInterval) -> String {
        "the keychain command did not answer within \(String(format: "%g", seconds)) seconds"
    }
}
