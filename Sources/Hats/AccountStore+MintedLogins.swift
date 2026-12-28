import Foundation

extension AccountStore {
    func isUnused(_ login: CredentialPayload, storedFor hat: Account) -> Bool {
        guard let mark = login.renewalMark, !usedLogins.contains(mark) else { return false }

        return claudeHats.first { $0.id == hat.id }?.mintedLogin == mark
    }

    func findMark(of login: RenewedLogin, storedFor id: String) -> String? {
        let slot = Slot.parked(id)
        guard !keychain.mustWait(slot, at: Date()),
              let stored = try? keychain.read(slot),
              CredentialRewrite.matches(login.refreshToken, in: stored),
              let mark = CredentialPayload(raw: stored).renewalMark,
              !usedLogins.contains(mark) else { return nil }

        return mark
    }

    func forgetMinted(_ login: Data) {
        guard let mark = CredentialPayload(raw: login).renewalMark else { return }
        forgetMinted([mark])
    }

    func takeTheRenewalNews() {
        let news = renewals.takeNews()
        if !news.used.isEmpty { forgetMinted(Set(news.used.map { GatewayCredential.fingerprint($0) })) }
        let minted = claudeHats.compactMap { hat in news.minted[Slot.parked(hat.id)].map { (hat.id, $0) } }
        if !minted.isEmpty { setRenewed(Dictionary(uniqueKeysWithValues: minted)) }
    }
}
