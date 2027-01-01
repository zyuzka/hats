import Foundation

struct LoginsBeforeTheSwitch {
    let configuration: CLIConfiguration
    let live: Data?
    let target: Account
    let incoming: Data
    let logins: StoredLogins

    var liveSlot: String { configuration.credentialService }

    func createCopy(putting login: Data) -> LoginsBeforeTheSwitch {
        LoginsBeforeTheSwitch(
            configuration: configuration,
            live: live,
            target: target,
            incoming: login,
            logins: logins
        )
    }
}

extension AccountStore {
    func requireNothingHasMoved(from seen: LoginsBeforeTheSwitch) throws {
        try requireNoRenewal(in: seen.configuration)
        try requireNothingHasMoved(from: seen.live, using: seen.configuration)
        try requireNoRenewal(in: seen.configuration)
    }

    func getOwner(ofTheLiveLoginIn seen: LoginsBeforeTheSwitch, statedAs stated: String?) throws -> LiveLoginOwner? {
        guard let live = seen.live, let stated else { return nil }

        return try getOwner(
            of: live,
            statedAs: stated,
            among: seen.logins,
            at: "activate"
        )
    }

    func putTheNameRight(_ seen: LoginsBeforeTheSwitch, in stateFile: CLIStateReading) throws {
        let target = seen.target
        guard let live = seen.live else { return }
        guard let identity = target.identity else {
            throw CLIStateError.noIdentityStored(target.display)
        }
        let stateFileURL = try stateFile.require()
        let outgoing = try live == seen.incoming ? nil : getLoginToKeep(
            of: live,
            for: target,
            among: seen.logins
        )
        try requireNothingHasMoved(from: seen)
        let name = outgoing?.getIdentity(knowing: identity) ?? identity
        try writingIdentity(name, stateFileURL)
        var isParked = true
        if let outgoing {
            do {
                try park(outgoing, statedIn: stateFile)
            } catch {
                isParked = false
                journaling("park.failed", [
                    "owner": target.email,
                    "hat": target.shortNumber,
                    "payload": Journal.fingerprint(live),
                    "reason": error.localizedDescription,
                ])
            }
        }
        try noteTheSwitchDone(
            target.id,
            target: target,
            liveAfter: live,
            using: seen.configuration
        )
        guard isParked else { throw WornButNotSaved(cause: SwitchError.wornButNotParked(target.display)) }
    }

    func storeTheLoginAlreadyLive(
        _ seen: LoginsBeforeTheSwitch,
        provenBy source: LiveLoginOwner.Source
    ) throws {
        Journal.log("activate.alreadyLive", [
            "target": seen.target.email,
            "hat": seen.target.shortNumber,
        ])
        guard source == .profile, let live = seen.live else {
            return try capture(into: seen.target.id, using: seen.configuration)
        }

        try storeLive(
            live,
            into: seen.target,
            observing: seen.target.email,
            among: seen.logins,
            using: seen.configuration,
            activating: true
        )
    }

    func requireOwnLogin(_ seen: LoginsBeforeTheSwitch, ownedBy owner: LiveLoginOwner?) throws {
        let (target, incoming) = (seen.target, seen.incoming)
        if let live = seen.live, let owner, LiveLoginMatch.isSameLogin(incoming, live) {
            throw owner.source == .name
                ? SwitchError.storedLoginIsTheLiveOne(target.display, statedAs: owner.display)
                : SwitchError.storedLoginIsAnothers(target.display, owner: owner.display)
        }
        let match = getMatch(
            for: incoming,
            statedAs: target.email,
            among: seen.logins
        )
        let isHeldByAnother = (match.holders + match.unreadable).contains { $0 != target.id }
        let another = findAnotherHat(of: incoming, than: target)
        guard isHeldByAnother || another != nil || hasAnAnswer(about: incoming) else { return }
        let verdict = try getProfileVerdict(on: incoming, expecting: target.email)
        let said = verdict.identity.map(getOwner(named:))
        journalOnce("incoming.owner", [
            "target": target.email,
            "hat": target.shortNumber,
            "incoming": Journal.fingerprint(incoming),
            "reason": match.doubt ?? "-",
            "profile": verdict.reading,
            "owner": said?.email ?? "-",
            "ownerHat": said?.hat ?? "-",
        ])
        if let said, Account.sameAddress(said.email, target.email) { return }
        guard let owner = said?.display ?? another?.display else { return }

        throw SwitchError.storedLoginIsAnothers(target.display, owner: owner)
    }
}
