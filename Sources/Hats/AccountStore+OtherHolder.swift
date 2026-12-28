import Foundation

extension AccountStore {
    func getOtherHolder(of live: Data, statedAs stated: String) -> Account? {
        let match = getMatchWithNoSlotSkipped(
            for: live,
            statedAs: stated,
            among: getStoredLogins()
        )
        guard !match.holders.contains(where: { $0 == match.named }) else { return nil }

        return claudeHats.first { match.holders.contains($0.id) }
    }

    func requireNotStoredUnderAnotherHat(_ live: Data, statedAs stated: String) throws {
        guard let owner = getOtherHolder(of: live, statedAs: stated) else { return }

        throw SwitchError.identityMismatch(expected: stated, actual: owner.email)
    }

    func isRefusedAsAnotherHats(_ live: Data, statedAs stated: String) -> Bool {
        guard let owner = getOtherHolder(of: live, statedAs: stated) else { return false }
        journaling("reconcile.credentialNotClaimed", [
            "account": stated,
            "heldBy": owner.email,
            "live": Journal.fingerprint(live),
        ])

        return true
    }

    func canStoreTheLiveLogin(for email: String) throws -> Bool {
        let configuration = try CLIState.configurationNow(world: system)
        guard let live = try keychain.read(configuration.credentialService) else { return false }

        return getOtherHolder(of: live, statedAs: email) == nil
    }
}
