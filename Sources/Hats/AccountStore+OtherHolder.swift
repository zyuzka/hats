import Foundation

extension AccountStore {
    func getOtherHolder(
        of live: Data,
        statedAs stated: String,
        among logins: StoredLogins
    ) -> Account? {
        let match = getMatchWithNoSlotSkipped(
            for: live,
            statedAs: stated,
            among: logins
        )
        guard !match.holders.contains(where: { $0 == match.named }) else { return nil }

        return claudeHats.first { match.holders.contains($0.id) }
    }

    func requireNotStoredUnderAnotherHat(
        _ live: Data,
        statedAs stated: String,
        among logins: StoredLogins
    ) throws {
        guard let owner = getOtherHolder(of: live, statedAs: stated, among: logins) else { return }

        throw SwitchError.identityMismatch(expected: stated, actual: owner.email)
    }

    func isRefusedAsAnotherHats(
        _ live: Data,
        statedAs stated: String,
        among logins: StoredLogins
    ) -> Bool {
        guard let owner = getOtherHolder(of: live, statedAs: stated, among: logins) else { return false }
        journaling("reconcile.credentialNotClaimed", [
            "account": stated,
            "hat": getHatNumber(at: stated),
            "heldBy": owner.email,
            "heldByHat": owner.shortNumber,
            "live": Journal.fingerprint(live),
        ])

        return true
    }

    func canStoreTheLiveLogin(for email: String, in compared: ComparedLogins) throws -> Bool {
        guard let live = try getLive(in: compared) else { return false }

        return getOtherHolder(of: live, statedAs: email, among: compared.stored) == nil
    }
}
