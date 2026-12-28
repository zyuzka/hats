import Foundation

struct LoginToKeep {
    let hat: Account
    let live: Data
    let stored: Data?
    let kept: Data
    let isStoredKept: Bool

    var slot: String { Slot.parked(hat.id) }
}

extension AccountStore {
    func getLoginToKeep(of live: Data, for hat: Account) throws -> LoginToKeep {
        let stored = try getClaimedStoredLogin(of: hat, besides: live)
        let replacing = LoginToKeep(
            hat: hat,
            live: live,
            stored: stored,
            kept: live,
            isStoredKept: false
        )
        guard let stored, stored != live, try mustKeepTheStored(insteadOf: replacing) else { return replacing }
        journaling("park.storedKept", [
            "owner": hat.email,
            "live": Journal.fingerprint(live),
            "stored": Journal.fingerprint(stored),
        ])

        return LoginToKeep(
            hat: hat,
            live: live,
            stored: stored,
            kept: CredentialRewrite.merged(stored, besideTheRestOf: live) ?? stored,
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

    private func mustKeepTheStored(insteadOf replacing: LoginToKeep) throws -> Bool {
        guard let stored = replacing.stored else { return false }
        let (hat, live) = (replacing.hat, replacing.live)
        let sent = CredentialPayload(raw: stored).oauth?.refreshToken
        guard sent.map(renewals.isRefused) != true else { return false }
        let held = renewals.findAnswer(for: CredentialPayload(raw: stored))
        if let answer = held?.login {
            try claim(answer.refreshToken, of: hat)
            guard !isOfAnotherHat(answer, than: hat) else { return false }
        }
        let newest = held.flatMap { CredentialRewrite.merged(stored, with: $0.login) } ?? stored
        let login = CredentialPayload(raw: newest)
        let isSame = LiveLoginMatch.isSameLogin(stored, live)
        if !login.isBetter(than: CredentialPayload(raw: live), at: Date()) {
            return !isSame && login.hasAUsableAccessToken() && isRefusedByTheServer(live)
                && isNamedByTheServer(newest, as: hat)
        }
        guard !isSame else { return true }

        return isTheLogin(newest, of: hat, storedAs: stored)
    }

    private func isTheLogin(
        _ newest: Data,
        of hat: Account,
        storedAs stored: Data
    ) -> Bool {
        let login = CredentialPayload(raw: newest)
        if login.hasAUsableAccessToken(), let token = login.accessToken {
            switch getAnswer(about: token) {
            case .identity(let said):
                return Account.sameAddress(getOwner(named: said).email, hat.email)
            case .refused(401):
                return false
            case .refused, .errored, .unreadable, .unreachable:
                break
            }
        }

        return !getStoredLogins().stored.contains { other in
            other.hatID != hat.id
                && [stored, newest].contains { LiveLoginMatch.isSameLogin(other.credential, $0) }
        }
    }

    private func isOfAnotherHat(_ answer: RenewedLogin, than hat: Account) -> Bool {
        guard let address = answer.account else { return false }

        return claudeHats.contains { $0.id != hat.id && Account.sameAddress($0.email, address) }
    }

    private func isRefusedByTheServer(_ login: Data) -> Bool {
        let payload = CredentialPayload(raw: login)
        guard payload.hasAUsableAccessToken(), let token = payload.accessToken,
              case .refused(401) = getAnswer(about: token) else { return false }

        return true
    }

    private func isNamedByTheServer(_ login: Data, as hat: Account) -> Bool {
        guard let token = CredentialPayload(raw: login).accessToken,
              case .identity(let said) = getAnswer(about: token) else { return false }

        return Account.sameAddress(getOwner(named: said).email, hat.email)
    }
}
