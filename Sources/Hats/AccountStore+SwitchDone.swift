import Foundation

extension AccountStore {
    func hasPutOn(
        _ seen: LoginsBeforeTheSwitch,
        over expected: String?,
        using configuration: CLIConfiguration
    ) throws -> Bool {
        let target = seen.target
        let stated = try getStatedOwner(of: seen.live)
        let isNamedAsTarget = stated.map { Account.sameAddress($0, target.email) } ?? false
        if !isNamedAsTarget {
            try requireStillLive(
                expected,
                stated: stated,
                ownedBy: nil
            )
        }
        let stateFile = configuration.stateFile()
        let owner = try getOwner(ofTheLiveLoginIn: seen, statedAs: stated)
        let ownedByTarget = owner.flatMap { Account.sameAddress($0.email, target.email) ? $0 : nil }
        if let ownedByTarget, isNamedAsTarget {
            try storeTheLoginAlreadyLive(
                seen,
                provenBy: ownedByTarget.source,
                using: configuration
            )
            return false
        }
        try requireStillLive(
            expected,
            stated: stated,
            ownedBy: owner
        )
        if ownedByTarget != nil {
            try putTheNameRight(seen, in: stateFile)
            return true
        }
        try requireOwnLogin(seen, ownedBy: owner)

        let stateFileURL = try stateFile.require()
        try requireUnchanged(seen)

        if let outgoing = seen.live, let owner {
            try park(
                outgoing,
                belongingTo: owner.email,
                statedIn: stateFile
            )
        }

        try putLive(seen, statedIn: stateFileURL)
        try noteTheSwitchDone(
            target.id,
            target: target,
            liveAfter: seen.incoming
        )

        return true
    }

    func putLive(_ seen: LoginsBeforeTheSwitch, statedIn stateFileURL: URL) throws {
        guard let identity = seen.target.identity else {
            throw CLIStateError.noIdentityStored(seen.target.display)
        }

        try rollingBackOnFailure(
            incoming: seen.incoming,
            liveBefore: seen.live,
            target: seen.target,
            inSlot: seen.liveSlot
        ) {
            _ = try writeVerified(
                seen.incoming,
                to: seen.liveSlot,
                label: seen.target.display
            )
            try CLIState.writeIdentity(identity, to: stateFileURL)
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
