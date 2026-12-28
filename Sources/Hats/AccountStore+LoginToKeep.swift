import Foundation

struct LoginToKeep {
    let hat: Account
    let live: Data
    let stored: Data?
    let kept: Data
    var answer: HeldLogin?
    var isStoredKept = false

    var slot: String { Slot.parked(hat.id) }
}

extension AccountStore {
    func getLoginToKeep(of live: Data, for hat: Account) throws -> LoginToKeep {
        let stored = try getClaimedStoredLogin(of: hat, besides: live)
        takeTheRenewalNews()
        let replacing = LoginToKeep(
            hat: hat,
            live: live,
            stored: stored,
            kept: live
        )
        guard let stored, !LiveLoginMatch.isSameLogin(stored, live),
              let unused = try findUnusedLogin(in: stored, of: hat) else { return replacing }
        journaling("park.storedKept", [
            "owner": hat.email,
            "live": Journal.fingerprint(live),
            "stored": Journal.fingerprint(stored),
        ])

        return LoginToKeep(
            hat: hat,
            live: live,
            stored: stored,
            kept: CredentialRewrite.merged(unused.login, besideTheRestOf: live) ?? unused.login,
            answer: unused.answer,
            isStoredKept: true
        )
    }

    func requireUnchanged(_ login: LoginToKeep) throws {
        try requireUnchanged(login.stored, inSlot: login.slot)
    }

    func setLogin(_ login: LoginToKeep, label: String) throws {
        guard login.kept != login.stored || login.kept == login.live else { return }
        _ = try writeVerified(
            login.kept,
            to: login.slot,
            label: label
        )
        guard let answer = login.answer else { return }
        renewals.noteStoredByASwitch(answer, in: login.slot)
        setRenewed([login.hat.id: answer.login])
    }

    private func getClaimedStoredLogin(of hat: Account, besides live: Data) throws -> Data? {
        var stored = try getStoredLogin(of: hat)
        while let seen = stored, seen != live,
              let token = CredentialPayload(raw: seen).oauth?.refreshToken, !token.isEmpty, !isClaimed(token) {
            try claim(token, of: hat)
            stored = try getStoredLogin(of: hat)
        }

        return stored
    }

    private func getStoredLogin(of hat: Account) throws -> Data? {
        do {
            return try keychain.read(Slot.parked(hat.id))
        } catch {
            throw SwitchError.storedLoginUnreadable(hat.display, cause: error.localizedDescription)
        }
    }

    private func findUnusedLogin(
        in stored: Data,
        of hat: Account
    ) throws -> (login: Data, answer: HeldLogin?)? {
        let payload = CredentialPayload(raw: stored)
        guard let held = renewals.findAnswer(for: payload) else {
            return isUnused(payload, storedFor: hat) ? (stored, nil) : nil
        }
        try claim(held.login.refreshToken, of: hat)
        guard hat.allowsARenewalFor(held.login.account),
              !usedLogins.contains(GatewayCredential.fingerprint(held.login.refreshToken)),
              let renewed = CredentialRewrite.merged(stored, with: held.login) else { return nil }

        return (renewed, held)
    }
}
