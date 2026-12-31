import Foundation

enum LoginSize: Equatable {
    case fits
    case tooLarge(LiveLoginTooLarge)
}

struct MeasuredLogin: Equatable {
    let size: LoginSize
    let fingerprint: String
}

struct LargeLogins: Equatable {
    private struct Held: Equatable {
        let size: LiveLoginTooLarge
        let refusedHolding: String?
    }

    private var held: [String: Held] = [:]
    private var stored: [String: String] = [:]

    func findSize(of id: String) -> LiveLoginTooLarge? { held[id]?.size }

    mutating func note(_ batch: UsagePollBatch, among ids: Set<String>) -> [String: LiveLoginTooLarge] {
        held = held.kept(for: ids).filter { id, _ in
            batch.logins[id]?.isWorn != true && batch.troubles[id] != .nothingStored
        }
        stored = stored.kept(for: ids).merging(batch.loginSizes.mapValues(\.fingerprint)) { _, new in new }
        var found: [String: LiveLoginTooLarge] = [:]
        for (id, measured) in batch.loginSizes where ids.contains(id) {
            switch measured.size {
            case .tooLarge(let size):
                if held[id]?.size != size { found[id] = size }
                held[id] = Held(size: size, refusedHolding: held[id]?.refusedHolding)
            case .fits:
                if let refused = held[id]?.refusedHolding, refused == measured.fingerprint { continue }
                held.removeValue(forKey: id)
            }
        }

        return found
    }

    mutating func setRefused(_ id: String, size: LiveLoginTooLarge) -> RefusalMark {
        let isKnown = held[id] != nil
        held[id] = Held(size: size, refusedHolding: stored[id])

        return isKnown ? .markedAgain : .marked
    }
}
