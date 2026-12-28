import Foundation

struct LoginToKeep {
    let hat: Account
    let live: Data
    let stored: Data?
    let kept: Data

    var slot: String { Slot.parked(hat.id) }
}

extension AccountStore {
    func getLoginToKeep(of live: Data, for hat: Account) throws -> LoginToKeep {
        let stored: Data?
        do {
            stored = try keychain.read(Slot.parked(hat.id))
        } catch {
            throw SwitchError.storedLoginUnreadable(hat.display, cause: error.localizedDescription)
        }
        let replacing = LoginToKeep(
            hat: hat,
            live: live,
            stored: stored,
            kept: live
        )
        guard let stored, stored != live, mustKeepTheStored(insteadOf: replacing) else { return replacing }
        journaling("park.storedKept", [
            "owner": hat.email,
            "live": Journal.fingerprint(live),
            "stored": Journal.fingerprint(stored),
        ])

        return LoginToKeep(
            hat: hat,
            live: live,
            stored: stored,
            kept: CredentialRewrite.merged(stored, besideTheRestOf: live) ?? stored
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

    private func mustKeepTheStored(insteadOf replacing: LoginToKeep) -> Bool {
        guard let stored = replacing.stored else { return false }
        let (hat, live) = (replacing.hat, replacing.live)
        let held = renewals.findAnswer(for: CredentialPayload(raw: stored))
        let newest = held.flatMap { CredentialRewrite.merged(stored, with: $0.login) } ?? stored
        let login = CredentialPayload(raw: newest)
        guard login.isBetter(than: CredentialPayload(raw: live), at: Date()) else { return false }
        guard !LiveLoginMatch.isSameLogin(stored, live) else { return true }
        if login.hasAUsableAccessToken(), let token = login.accessToken {
            switch fetchingTokenIdentity(token) {
            case .identity(let said):
                return Account.sameAddress(getOwner(named: said).email, hat.email)
            case .refused:
                return false
            case .errored, .unreadable, .unreachable:
                break
            }
        }

        return !getStoredLogins().stored.contains { other in
            other.hatID != hat.id
                && [stored, newest].contains { LiveLoginMatch.isSameLogin(other.credential, $0) }
        }
    }
}
