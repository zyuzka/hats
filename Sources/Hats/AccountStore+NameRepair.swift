import Foundation

extension AccountStore {
    func putTheNameRight(for target: Account, holding live: Data, stored: Data, in stateFile: CLIStateReading) throws {
        guard let identity = target.identity else {
            throw CLIStateError.noIdentityStored(target.display)
        }
        let stateFileURL = try stateFile.require()
        if live != stored {
            try park(live, belongingTo: target.email, statedIn: stateFile)
        }
        try CLIState.writeIdentity(identity, to: stateFileURL)
        try noteTheSwitchDone(target.id, target: target, liveAfter: live)
    }

    func requireOwnLogin(
        _ incoming: Data,
        of target: Account,
        over live: Data?,
        ownedBy owner: LiveLoginOwner?
    ) throws {
        guard let live, case .hat(let hat) = owner, LiveLoginMatch.isSameLogin(incoming, live) else { return }

        throw SwitchError.storedLoginIsAnothers(target.display, owner: hat.display)
    }
}
