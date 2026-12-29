import Foundation

extension AccountStore {
    func parkTheLiveLoginBeforeSigningIn(_ target: Account, using configuration: CLIConfiguration) throws {
        try withOperation { try parkInAnOperation(before: target, using: configuration) }
    }

    private func parkInAnOperation(before target: Account, using configuration: CLIConfiguration) throws {
        try requireTheSnapshot(using: configuration)
        let live: Data
        switch liveSlotNow(inSlot: configuration.credentialService) {
        case .empty:
            return
        case .unreadable:
            Journal.log("signIn.liveNotParked", ["reason": "live slot unreadable"])
            return
        case .holding(let data):
            live = data
        }
        let stated: String
        switch try getAnsweredName(using: configuration) {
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
            using: configuration,
            statedAs: stated,
            before: target
        )
        guard !Account.sameAddress(email, target.email) else { return }
        guard let hat = claudeHats.first(where: { Account.sameAddress($0.email, email) }) else {
            Journal.log("signIn.liveNotParked", [
                "reason": "not a hat",
                "live": Journal.fingerprint(live),
            ])
            return
        }

        let outgoing = try getLoginToKeep(of: live, for: hat)
        try requireTheSnapshotBeforeAWrite(
            of: live,
            using: configuration,
            stored: [outgoing.seen]
        )
        try park(outgoing, statedIn: configuration.stateFile())
    }

    private func getOwner(
        of live: Data,
        using configuration: CLIConfiguration,
        statedAs stated: String,
        before target: Account
    ) throws -> String {
        if Account.sameAddress(stated, target.email) {
            let holder = getMatchWithNoSlotSkipped(
                for: live,
                statedAs: stated,
                among: getStoredLogins()
            ).onlyHolder

            return claudeHats.first { $0.id == holder }?.email ?? stated
        }

        return try getOwner(
            of: live,
            using: configuration,
            statedAs: stated,
            among: getStoredLogins(),
            at: "signIn"
        ).email
    }
}
