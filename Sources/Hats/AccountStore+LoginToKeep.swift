import Foundation

struct LoginToKeep {
    let hat: Account
    let live: Data
    let stored: Data?
    let kept: Data
    var answer: HeldLogin?
    var isStoredKept = false
    var owner: NamedOwner?

    var slot: String { Slot.parked(hat.id) }

    func getIdentity(knowing read: CLIIdentity?) -> CLIIdentity? {
        guard !isStoredKept else { return hat.identity == nil ? read : nil }
        guard let owner else { return read }

        return owner.findIdentity(knowing: read, of: hat)
    }
}

extension AccountStore {
    func getLoginToKeep(
        of live: Data,
        for hat: Account,
        among logins: StoredLogins
    ) throws -> LoginToKeep {
        let stored = try getClaimedStoredLogin(of: hat, among: logins)
        takeTheRenewalNews()
        guard let stored, hasExchanged(live) || LiveLoginState.of(live) == .emptied else {
            return try getReplacing(stored, by: live, of: hat)
        }
        let found = try findStayingLogin(
            in: stored,
            of: hat,
            besides: live
        )
        guard let staying = found else { return try getReplacing(stored, by: live, of: hat) }
        journaling("park.storedKept", [
            "owner": hat.email,
            "hat": hat.shortNumber,
            "live": Journal.fingerprint(live),
            "stored": Journal.fingerprint(stored),
        ])

        return LoginToKeep(
            hat: hat,
            live: live,
            stored: stored,
            kept: CredentialRewrite.merged(staying.login, besideTheRestOf: live) ?? staying.login,
            answer: staying.answer,
            isStoredKept: true
        )
    }

    private func getReplacing(_ stored: Data?, by live: Data, of hat: Account) throws -> LoginToKeep {
        let login = LoginToKeep(
            hat: hat,
            live: live,
            stored: stored,
            kept: live,
            owner: findOwner(of: live, over: stored, of: hat)
        )
        _ = try findReplacedOwner(by: login)

        return login
    }

    func setLogin(_ login: LoginToKeep, label: String) throws {
        guard login.kept != login.stored || login.kept == login.live else { return }
        _ = try writeVerified(
            login.kept,
            to: login.slot,
            label: label
        )
        operation?.noteStored(login.kept, in: login.slot)
        if !login.isStoredKept { anotherOwners.clear(login.hat.id) }
        guard let answer = login.answer else { return }
        renewals.noteStoredByASwitch(answer, in: login.slot)
        setRenewed([login.hat.id: answer.login])
    }

    func getClaimedStoredLogin(of hat: Account, among logins: StoredLogins) throws -> Data? {
        var stored = try getStoredLogin(of: hat, among: logins)
        while let seen = stored,
              let token = CredentialPayload(raw: seen).oauth?.refreshToken, !token.isEmpty, !isClaimed(token) {
            try claim(token, of: hat)
            stored = try readStoredLogin(of: hat)
        }

        return stored
    }

    private func findStayingLogin(
        in stored: Data,
        of hat: Account,
        besides live: Data
    ) throws -> (login: Data, answer: HeldLogin?)? {
        guard let held = renewals.findAnswer(for: CredentialPayload(raw: stored)) else {
            return LiveLoginMatch.isSameLogin(stored, live) ? nil : (stored, nil)
        }
        try claim(held.login.refreshToken, of: hat)
        guard hat.allowsARenewalFor(held.login.account),
              let renewed = CredentialRewrite.merged(stored, with: held.login) else { return nil }

        return (renewed, held)
    }
}
