import Foundation

enum LoginSize: Equatable {
    case fits
    case tooLarge(LiveLoginTooLarge)
}

struct LargeLogins: Equatable {
    private struct Held: Equatable {
        let size: LiveLoginTooLarge
        let refusedHolding: String?
    }

    private var held: [String: Held] = [:]

    func findSize(of id: String) -> LiveLoginTooLarge? { held[id]?.size }

    mutating func note(_ batch: UsagePollBatch, among ids: Set<String>) -> [String: LiveLoginTooLarge] {
        held = held.kept(for: ids).filter { id, _ in
            batch.logins[id]?.isWorn != true && batch.troubles[id] != .nothingStored
        }
        var found: [String: LiveLoginTooLarge] = [:]
        for (id, measured) in batch.loginSizes where ids.contains(id) {
            switch measured {
            case .tooLarge(let size):
                if held[id]?.size != size { found[id] = size }
                held[id] = Held(size: size, refusedHolding: held[id]?.refusedHolding)
            case .fits:
                if let refused = held[id]?.refusedHolding, refused == batch.logins[id]?.fingerprint { continue }
                held.removeValue(forKey: id)
            }
        }

        return found
    }

    mutating func setRefused(_ id: String, size: LiveLoginTooLarge, holding fingerprint: String?) -> RefusalMark {
        let isKnown = held[id] != nil
        held[id] = Held(size: size, refusedHolding: fingerprint)

        return isKnown ? .markedAgain : .marked
    }
}
