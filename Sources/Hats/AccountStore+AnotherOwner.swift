import Foundation

extension AccountStore {
    func findReplacedOwner(by login: LoginToKeep) throws -> LoginOfAnotherOwner? {
        guard let found = findLoginOfAnotherOwner(login) else { return nil }
        if operation?.consent == found.consent {
            operation?.isConsentUsed = true
            return found
        }
        note(found, live: login.live, stored: login.stored)

        throw SwitchError.loginOfAnotherOwner(found)
    }

    func noteTheOwner(of live: Data, beside stored: Data?, of hat: Account) {
        let login = LoginToKeep(
            hat: hat,
            live: live,
            stored: stored,
            kept: live,
            owner: findOwner(of: live, over: stored, of: hat)
        )
        guard !hasExchanged(live), !isLoginOfAnotherHat(live, than: hat),
              let found = findLoginOfAnotherOwner(login) else {
            return anotherOwners.clear(hat.id)
        }
        note(found, live: live, stored: stored)
    }

    func findOwner(of live: Data, over stored: Data?, of hat: Account) -> NamedOwner? {
        let payload = CredentialPayload(raw: live)
        let isTheStoredOne = stored.map { LiveLoginMatch.isSameLogin($0, live) } ?? false
        let stated = isTheStoredOne ? NamedOwner.of(hat.identity) : findOwnerInTheStateFile(statedAs: hat.email)
        let said = findAnswer(about: payload)
        guard let owner = said.flatMap(ClaudeOwner.of) ?? payload.owner else { return stated }
        let whole = owner.completed(by: payload.owner).completed(by: stated?.owner)

        return NamedOwner(owner: whole, organization: said?.organizationName ?? findNameInTheStateFile(whole))
    }

    func requireTheConsentWasNeeded() throws {
        guard let operation, operation.consent != nil, !operation.isConsentUsed else { return }

        throw SwitchError.liveMoved("another login")
    }

    private func findLoginOfAnotherOwner(_ login: LoginToKeep) -> LoginOfAnotherOwner? {
        guard let stored = login.stored, LiveLoginState.of(stored) != .emptied,
              !LiveLoginMatch.isSameLogin(stored, login.live),
              let kept = NamedOwner.of(login.hat.identity), let new = login.owner,
              ClaudeOwner.compare(kept.owner, new.owner) == .another
        else { return nil }
        let payload = CredentialPayload(raw: login.live)

        return LoginOfAnotherOwner(
            consent: LoginConsent(
                hat: login.hat.id,
                login: payload.loginMark,
                stored: CredentialPayload(raw: stored).loginMark,
                owners: [kept.owner, new.owner]
            ),
            token: GatewayCredential.fingerprint(payload.accessToken),
            address: login.hat.email,
            stored: kept,
            live: new
        )
    }

    private func isLoginOfAnotherHat(_ live: Data, than hat: Account) -> Bool {
        let payload = CredentialPayload(raw: live)
        if let said = findAnswer(about: payload) {
            return LoginOwners.findHat(named: said, among: claudeHats)?.id != hat.id
        }
        guard let account = payload.owner?.accountUUID else { return false }
        let holders = claudeHats.filter { ClaudeOwner.of($0.identity)?.accountUUID == account }

        return !holders.isEmpty && !holders.contains { $0.id == hat.id }
    }

    private func findAnswer(about payload: CredentialPayload) -> TokenIdentity? {
        payload.accessToken.flatMap { operation?.findAnswer(about: $0)?.identity } ?? findSaidOwner(payload)
    }

    private func findNameInTheStateFile(_ owner: ClaudeOwner) -> String? {
        operation?.stateFiles.lazy
            .compactMap { NamedOwner.of(CLIState.readIdentity(at: $0)) }
            .first { ClaudeOwner.compare($0.owner, owner) == .same }?
            .organization
    }

    private func findOwnerInTheStateFile(statedAs address: String) -> NamedOwner? {
        operation?.stateFiles.lazy
            .compactMap { CLIState.readIdentity(at: $0) }
            .first { $0.matches(address) }
            .flatMap(NamedOwner.of)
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
