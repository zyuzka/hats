import Foundation

extension AccountStore {
    func parkTheLiveLoginBeforeSigningIn(_ target: Account, using configuration: CLIConfiguration) throws {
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
        switch getLiveIdentity(using: configuration) {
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
        guard claudeHats.contains(where: { Account.sameAddress($0.email, email) }) else {
            Journal.log("signIn.liveNotParked", [
                "reason": "not a hat",
                "live": Journal.fingerprint(live),
            ])
            return
        }

        try park(
            live,
            belongingTo: email,
            statedIn: configuration.stateFile()
        )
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
            inSlot: configuration.credentialService,
            statedAs: stated,
            among: getStoredLogins(),
            at: "signIn",
            using: configuration
        ).email
    }
}
