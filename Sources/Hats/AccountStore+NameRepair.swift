import Foundation

extension AccountStore {
    func putTheNameRight(
        for target: Account,
        holding live: Data,
        stored: Data,
        inSlot liveSlot: String,
        in stateFile: CLIStateReading
    ) throws {
        guard let identity = target.identity else {
            throw CLIStateError.noIdentityStored(target.display)
        }
        let stateFileURL = try stateFile.require()
        try requireUnchanged(live, inSlot: liveSlot)
        try CLIState.writeIdentity(identity, to: stateFileURL)
        if live != stored {
            try park(live, belongingTo: target.email, statedIn: stateFile)
        }
        noteTheLiveLoginWasClaimed(target.id)
        try noteTheSwitchDone(target.id, target: target, liveAfter: live)
    }

    func storeTheLoginAlreadyLive(
        _ live: Data,
        of target: Account,
        provenBy source: LiveLoginOwner.Source,
        using configuration: CLIConfiguration
    ) throws {
        Journal.log("activate.alreadyLive", ["target": target.email])
        guard source == .profile else { return try capture(into: target.id) }

        try storeLive(live, into: target, observing: target.email, using: configuration)
    }

    func requireOwnLogin(
        _ incoming: Data,
        of target: Account,
        over live: Data?,
        inSlot liveSlot: String,
        ownedBy owner: LiveLoginOwner?
    ) throws {
        if let live, let owner, LiveLoginMatch.isSameLogin(incoming, live) {
            throw owner.source == .name
                ? SwitchError.storedLoginIsTheLiveOne(target.display, statedAs: owner.display)
                : SwitchError.storedLoginIsAnothers(target.display, owner: owner.display)
        }
        let holders = matchWithStoredLogins(incoming, statedAs: target.email).holders
        guard holders.contains(where: { $0 != target.id }) else { return }
        let verdict = askTheProfile(whose: incoming, expecting: target.email)
        try requireUnchanged(live, inSlot: liveSlot)
        let said = verdict.identity.map(getOwner(named:))
        journaling("incoming.owner", [
            "target": target.email,
            "incoming": Journal.fingerprint(incoming),
            "reason": LiveLoginMatch.heldByMany,
            "profile": verdict.reading,
            "owner": said?.email ?? "-",
        ])
        guard let said, !Account.sameAddress(said.email, target.email) else { return }

        throw SwitchError.storedLoginIsAnothers(target.display, owner: said.display)
    }
}
