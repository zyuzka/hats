import Foundation

extension CodexDesk {
    func whenQuiet(_ writer: CodexQuietWriter, isOnTheQueue: Bool, _ body: @escaping (CodexHush?) -> Void) {
        guard let quiet = world.quietDoor?.quiet else {
            if isOnTheQueue { return body(nil) }
            return world.run { body(nil) }
        }
        quiet.hush(writer) { [world] hush in
            world.run {
                body(hush)
                hush.settle()
            }
        }
    }

    func renewWorn(_ hat: CodexTicket, refused: String?, then: @escaping (CodexWornRenewal) -> Void) {
        guard case .settled(let outcome) = findTheWornRenewalStep(hat, refused: refused) else {
            return whenQuiet(.renew, isOnTheQueue: true) { [self] hush in
                then(renewWornNow(hat, refused: refused, hush: hush))
            }
        }
        then(outcome)
    }

    func swapLive(in incoming: Data, hush: CodexHush?, deciding decide: (Data?) throws -> CodexSwap) throws -> Bool {
        do {
            return try world.home.swap(in: incoming, deciding: decide)
        } catch let error as CodexError where error.hasReachedTheDisk {
            hush?.noteTheWrite()
            onLiveMoved?()
            throw error
        }
    }
}

extension CodexError {
    var hasReachedTheDisk: Bool {
        switch self {
        case .rolledBack, .rollbackFailed, .leftAlone: return true
        default: return false
        }
    }
}
