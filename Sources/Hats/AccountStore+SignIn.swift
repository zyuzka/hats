import Foundation

extension AccountStore {
    func parkTheLiveLoginBeforeSigningIn(_ target: Account, using configuration: CLIConfiguration) throws {
        try withOperation {
            try parkInAnOperation(before: target, using: configuration)
            try requireTheConsentWasNeeded()
        }
    }

    private func parkInAnOperation(before target: Account, using configuration: CLIConfiguration) throws {
        let compared = try getComparedLogins(using: configuration)
        let live: Data
        switch compared.live {
        case .empty:
            return
        case .unreadable:
            Journal.log("signIn.liveNotParked", ["reason": "live slot unreadable"])
            return
        case .holding(let data):
            live = data
        }
        let stated: String
        switch compared.name.identity {
        case .loggedOut:
            return
        case .unreadable:
            Journal.log("signIn.liveNotParked", [
                "reason": "owner unknown",
                "live": Journal.fingerprint(live),
            ])
            return
        case .account(let owner):
            stated = owner
        }
        let email = try getOwner(
            of: live,
            statedAs: stated,
            before: target,
            among: compared.stored
        )
        guard !Account.sameAddress(email, target.email) else { return }
        guard let hat = claudeHats.first(where: { Account.sameAddress($0.email, email) }) else {
            Journal.log("signIn.liveNotParked", [
                "reason": "not a hat",
                "live": Journal.fingerprint(live),
            ])
            return
        }

        _ = try store(
            live,
            of: hat,
            among: compared.stored,
            using: configuration
        )
        operation?.hatLeft = hat.id
    }

    func store(
        _ live: Data,
        of hat: Account,
        among logins: StoredLogins,
        using configuration: CLIConfiguration
    ) throws -> LoginToKeep {
        let outgoing = try getLoginToKeep(
            of: live,
            for: hat,
            among: logins
        )
        try requireNothingHasMoved(from: live, using: configuration)
        try park(outgoing, statedIn: configuration.stateFile())

        return outgoing
    }

    private func getOwner(
        of live: Data,
        statedAs stated: String,
        before target: Account,
        among logins: StoredLogins
    ) throws -> String {
        if Account.sameAddress(stated, target.email) {
            let holder = getMatchWithNoSlotSkipped(
                for: live,
                statedAs: stated,
                among: logins
            ).onlyHolder

            return claudeHats.first { $0.id == holder }?.email ?? stated
        }

        return try getOwner(
            of: live,
            statedAs: stated,
            among: logins,
            at: "signIn"
        ).email
    }
}
