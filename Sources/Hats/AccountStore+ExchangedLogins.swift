import Foundation

extension AccountStore {
    func hasExchanged(_ login: Data) -> Bool {
        guard let mark = CredentialPayload(raw: login).renewalMark else { return false }

        return claudeHats.contains { $0.exchangedLogins?.contains(mark) == true }
    }

    func hasExchanged(_ login: Data, in slot: String) -> Bool {
        guard let token = CredentialPayload(raw: login).oauth?.refreshToken else { return false }

        return renewals.hasExchanged(token, in: slot) || hasExchanged(login)
    }

    func isRenewed(_ before: Data, by login: Data, in slot: String) -> Bool {
        let key = CredentialPayload(raw: before).oauth?.refreshToken ?? ""
        let hasKeptItsKey = !key.isEmpty && CredentialPayload(raw: login).oauth?.refreshToken == key

        return hasKeptItsKey || hasExchanged(before, in: slot)
    }

    func takeTheRenewalNews() {
        let exchanged = renewals.takeExchanged()
        let marks = claudeHats.compactMap { hat in
            exchanged[Slot.parked(hat.id)].map { (hat.id, $0.map(CredentialPayload.getRenewalMark)) }
        }
        guard !marks.isEmpty else { return }
        noteExchanged(Dictionary(uniqueKeysWithValues: marks))
    }
}
