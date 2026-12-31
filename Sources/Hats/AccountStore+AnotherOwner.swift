import Foundation

extension AccountStore {
    func findReplacedOwner(by login: LoginToKeep) throws -> LoginOfAnotherOwner? {
        guard let found = findLoginOfAnotherOwner(login.live, over: login.stored, of: login.hat) else { return nil }
        if operation?.consent == found.consent { return found }
        note(found, live: login.live, stored: login.stored)

        throw SwitchError.loginOfAnotherOwner(found)
    }

    func noteTheOwner(of live: Data, beside stored: Data?, of hat: Account) {
        guard !hasExchanged(live), let found = findLoginOfAnotherOwner(live, over: stored, of: hat) else {
            return anotherOwners.clear(hat.id)
        }
        note(found, live: live, stored: stored)
    }

    private func findLoginOfAnotherOwner(_ live: Data, over stored: Data?, of hat: Account) -> LoginOfAnotherOwner? {
        guard let stored, LiveLoginState.of(stored) != .emptied, !LiveLoginMatch.isSameLogin(stored, live),
              let kept = NamedOwner.of(hat.identity), let new = findOwner(of: live),
              ClaudeOwner.compare(kept.owner, new.owner) == .another
        else { return nil }
        let payload = CredentialPayload(raw: live)

        return LoginOfAnotherOwner(
            consent: LoginConsent(hat: hat.id, login: payload.loginMark),
            token: GatewayCredential.fingerprint(payload.accessToken),
            address: hat.email,
            stored: kept,
            live: NamedOwner(
                owner: new.owner,
                organization: new.organization ?? findNameInTheStateFile(new.owner)
            )
        )
    }

    private func findNameInTheStateFile(_ owner: ClaudeOwner) -> String? {
        operation?.stateFiles.lazy
            .compactMap { NamedOwner.of(CLIState.readIdentity(at: $0)) }
            .first { ClaudeOwner.compare($0.owner, owner) == .same }?
            .organization
    }

    private func findOwner(of live: Data) -> NamedOwner? {
        let payload = CredentialPayload(raw: live)
        let answered = payload.accessToken.flatMap { operation?.findAnswer(about: $0)?.identity }
        guard let said = answered ?? findSaidOwner(payload), let owner = ClaudeOwner.of(said) else {
            return payload.owner.map { NamedOwner(owner: $0, organization: nil) }
        }

        return NamedOwner(owner: owner.completed(by: payload.owner), organization: said.organizationName)
    }

    private func note(_ found: LoginOfAnotherOwner, live: Data, stored: Data?) {
        guard anotherOwners.isNew(found) else { return }
        journaling("login.ofAnotherOwner", [
            "differs": found.isOfAnotherAccount ? "account" : "organization",
            "hat": JournalPrivacy.getShortNumber(found.hat),
            "live": Journal.fingerprint(live),
            "stored": Journal.fingerprint(stored),
        ])
    }
}
