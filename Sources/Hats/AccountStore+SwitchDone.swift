import Foundation

extension AccountStore {
    func hasPutOn(_ seen: LoginsBeforeTheSwitch, leaving: LoginToLeave) throws -> Bool {
        if isOverAnEmptiedLogin(seen, leaving: leaving) {
            try putOnOverTheEmptied(seen, leaving: leaving)
            return true
        }
        let (target, expected) = (seen.target, leaving.expected)
        let stated = try getStatedOwner(of: seen.live, using: seen.configuration)
        let isNamedAsTarget = stated.map { Account.sameAddress($0, target.email) } ?? false
        if !isNamedAsTarget {
            try requireStillLive(
                expected,
                stated: stated,
                ownedBy: nil
            )
        }
        let stateFile = seen.configuration.stateFile()
        let owner = try getOwner(ofTheLiveLoginIn: seen, statedAs: stated)
        let ownedByTarget = owner.flatMap { Account.sameAddress($0.email, target.email) ? $0 : nil }
        if ownedByTarget == nil || !isNamedAsTarget {
            try requireStillLive(
                expected,
                stated: stated,
                ownedBy: owner
            )
        }
        if let ownedByTarget {
            guard try !hasPutOnTheStored(seen, statedIn: stateFile) else { return true }
            guard !isNamedAsTarget else {
                try storeTheLoginAlreadyLive(seen, provenBy: ownedByTarget.source)
                return false
            }
            try putTheNameRight(seen, in: stateFile)
            return true
        }
        try requireOwnLogin(seen, ownedBy: owner)
        try replaceTheLive(
            seen,
            ownedBy: owner,
            statedIn: stateFile
        )

        return true
    }

    private func replaceTheLive(
        _ seen: LoginsBeforeTheSwitch,
        ownedBy owner: LiveLoginOwner?,
        statedIn stateFile: CLIStateReading
    ) throws {
        try requireRoom(for: seen.incoming, of: seen.target, in: seen.liveSlot)
        let stateFileURL = try stateFile.require()
        let outgoing = try seen.live.flatMap { live in
            try owner.map {
                try getLoginToKeep(
                    of: live,
                    for: getHat(ownedBy: $0.email),
                    among: seen.logins
                )
            }
        }
        try requireNothingHasMoved(from: seen)
        if let outgoing {
            try park(outgoing, statedIn: stateFile)
            try requireTheLiveLogin(outgoing.live, in: seen.configuration)
        }
        try putLive(seen, statedIn: stateFileURL, keptWith: outgoing?.hat)
        try noteTheSwitchDone(
            seen.target.id,
            target: seen.target,
            liveAfter: seen.incoming,
            using: seen.configuration
        )
    }

    func putLive(_ seen: LoginsBeforeTheSwitch, statedIn stateFileURL: URL, keptWith owner: Account?) throws {
        guard let identity = seen.target.identity else {
            throw CLIStateError.noIdentityStored(seen.target.display)
        }

        try requireTheLoginIsNotInAFile(seen.live, in: seen.configuration)
        try rollingBackOnFailure(
            incoming: seen.incoming,
            previous: PreviousLogin(login: seen.live, keptWith: owner, stateFile: stateFileURL),
            target: seen.target,
            inSlot: seen.liveSlot
        ) {
            _ = try writeVerified(
                seen.incoming,
                to: seen.liveSlot,
                label: seen.target.display
            )
            try writingIdentity(identity, stateFileURL)
        }
    }

    func noteTheSwitchDone(
        _ id: String,
        target: Account,
        liveAfter: Data,
        using configuration: CLIConfiguration
    ) throws {
        let stampSays = getFacts(in: configuration, readingTheLogin: false).names?.first
        Journal.log("activate.done", [
            "target": target.email,
            "hat": target.shortNumber,
            "liveNow": Journal.fingerprint(liveAfter),
            "stampSays": stampSays ?? "-",
            "stampSaysHat": getHatNumber(at: stampSays),
        ])
        askWhoseTokenIsInTheSlot(
            expecting: target.email,
            of: target.id,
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
