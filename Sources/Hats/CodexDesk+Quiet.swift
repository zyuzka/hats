import Foundation

extension CodexDesk {
    func inLine(
        _ writer: CodexQuietWriter,
        isOnTheQueue: Bool,
        skipping skip: CodexLineSkip?,
        _ body: @escaping (CodexWriteJob?) -> () -> Void
    ) {
        guard let door = world.quietDoor else {
            let goNow = { [self] in
                let answer = body(nil)
                rereadTheGatewayLogin?()
                answer()
            }
            return isOnTheQueue ? goNow() : world.run(goNow)
        }
        door.line(writer, skipping: skip) { [self] job in
            world.run { [self] in
                let answer = body(job)
                rereadTheGatewayLogin?()
                job.close()
                answer()
            }
        }
    }

    func renewWorn(_ hat: CodexTicket, refused: String?, then: @escaping (CodexWornRenewal) -> Void) {
        guard case .settled(let outcome) = findTheWornRenewalStep(hat, refused: refused) else {
            return inLine(.renew, isOnTheQueue: true, skipping: nil) { [self] job in
                let next = getWornRenewalUpToTheWait(hat, refused: refused, hush: job)
                return { [self] in then(getWornRenewalAfterTheWait(next, for: hat)) }
            }
        }
        rereadTheGatewayLogin?()
        then(outcome)
    }

    func swapLive(
        in incoming: Data,
        hush: CodexWriteJob?,
        deciding decide: (Data?) throws -> CodexSwap
    ) throws -> Bool {
        do {
            return try world.home.swap(in: incoming, deciding: decide)
        } catch let error as CodexError where error.hasReachedTheDisk {
            hush?.noteTheDiskTouched()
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
