import Foundation

extension AccountStore {
    func putLive(
        _ incoming: Data,
        of target: Account,
        over liveBefore: Data?,
        inSlot liveSlot: String,
        statedIn stateFileURL: URL
    ) throws -> Data {
        guard let identity = target.identity else {
            throw CLIStateError.noIdentityStored(target.display)
        }

        return try rollingBackOnFailure(
            incoming: incoming,
            liveBefore: liveBefore,
            target: target,
            inSlot: liveSlot
        ) {
            let liveAfter = try writeVerified(incoming, to: liveSlot, label: target.display)
            try CLIState.writeIdentity(identity, to: stateFileURL)

            return liveAfter
        }
    }

    func noteTheSwitchDone(_ id: String, target: Account, liveAfter: Data) throws {
        Journal.log("activate.done", [
            "target": target.email,
            "liveNow": Journal.fingerprint(liveAfter),
            "stampSays": liveEmail() ?? "-",
        ])
        askWhoseTokenIsInTheSlot(
            expecting: target.email,
            credential: liveAfter,
            at: "activate"
        )
        do {
            try noteActivated(id, target: target)
        } catch {
            throw WornButNotSaved(cause: error)
        }
    }
}
