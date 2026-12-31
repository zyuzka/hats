import Foundation

extension AccountStore {
    func requireConsent(to login: LoginToKeep) throws {
        if isReplacingALogin(login), let owner = findAnotherHat(of: login.live, than: login.hat) {
            throw SwitchError.identityMismatch(expected: login.hat.email, actual: owner.email)
        }
        guard let found = findLoginOfAnotherOwner(login) else { return try requireTheAgreedLogins(login) }
        guard operation?.consent != found.consent else {
            operation?.isConsentUsed = true
            return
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
        guard !hasExchanged(live),
              !isSaidToBeOfAnotherAddress(live, than: hat),
              findAnotherHat(of: live, than: hat) == nil,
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

    private func requireTheAgreedLogins(_ login: LoginToKeep) throws {
        guard let operation, let consent = operation.consent else { return }
        let isAboutTheseLogins = consent.hat == login.hat.id
            && consent.login == CredentialPayload(raw: login.live).loginMark
            && consent.stored == login.stored.map { CredentialPayload(raw: $0).loginMark }
        guard isAboutTheseLogins, ClaudeOwner.compare(.of(login.hat.identity), login.owner?.owner) == .same else {
            throw SwitchError.liveMoved("another login")
        }
        operation.isConsentUsed = true
    }

    private func isReplacingALogin(_ login: LoginToKeep) -> Bool {
        guard let stored = login.stored, LiveLoginState.of(stored) != .emptied else { return false }

        return !LiveLoginMatch.isSameLogin(stored, login.live)
    }

    private func findLoginOfAnotherOwner(_ login: LoginToKeep) -> LoginOfAnotherOwner? {
        guard let stored = login.stored, isReplacingALogin(login),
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

    private func isSaidToBeOfAnotherAddress(_ live: Data, than hat: Account) -> Bool {
        findAnswer(about: CredentialPayload(raw: live)).map { !Account.sameAddress($0.email, hat.email) } ?? false
    }

    private func findAnotherHat(of live: Data, than hat: Account) -> Account? {
        let payload = CredentialPayload(raw: live)
        if let said = findAnswer(about: payload) {
            guard !Account.sameAddress(said.email, hat.email) else { return nil }
            return LoginOwners.findHat(named: said, among: claudeHats).flatMap { $0.id == hat.id ? nil : $0 }
        }
        guard let account = payload.owner?.accountUUID, ClaudeOwner.of(hat.identity) != nil else { return nil }
        let holders = claudeHats.filter { ClaudeOwner.of($0.identity)?.accountUUID == account }

        return holders.contains { $0.id == hat.id } ? nil : holders.first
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
