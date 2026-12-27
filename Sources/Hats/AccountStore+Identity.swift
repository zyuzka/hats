import Foundation

extension AccountStore {
    func askWhoseTokenIsInTheSlot(
        expecting expected: String,
        credential: Data,
        at moment: String
    ) {
        let fetching = fetchingTokenIdentity
        identityQueue.async {
            let verdict = IdentityCheck.of(
                expected,
                credential: CredentialPayload(raw: credential),
                fetching: fetching
            )
            let details = verdict.journalled(at: moment, expecting: expected)
            DispatchQueue.main.async {
                Journal.log(IdentityCheck.operation, details)
            }
        }
    }

    func getOwner(
        of live: Data,
        inSlot liveSlot: String,
        statedAs stated: String,
        at moment: String
    ) throws -> LiveLoginOwner {
        let (match, unreadable) = matchWithStoredLogins(live, statedAs: stated)
        var line = [
            "at": moment,
            "stated": stated,
            "live": Journal.fingerprint(live),
        ]
        if !unreadable.isEmpty { line["unreadableSlots"] = unreadable.joined(separator: " ") }
        let owner: LiveLoginOwner
        switch match {
        case .named:
            line["by"] = "slots"
            owner = claudeHat(at: stated).map { .hat($0) } ?? .unproven(statedAs: stated)
        case .hat(let id):
            line["by"] = "slots"
            owner = claudeHats.first { $0.id == id }.map { .hat($0) } ?? .unproven(statedAs: stated)
        case .unclear(let reason):
            line["reason"] = reason
            let verdict = IdentityCheck.of(
                stated,
                credential: CredentialPayload(raw: live),
                fetching: fetchingTokenIdentity
            )
            guard try keychain.read(liveSlot) == live else { throw SwitchError.liveMoved("another login") }
            line["profile"] = verdict.reading
            line["by"] = verdict.identity == nil ? "name" : "profile"
            owner = verdict.identity.map { said in
                claudeHat(at: said.email).map { .hat($0) } ?? .stranger(said.email)
            } ?? .unproven(statedAs: stated)
        }
        line["owner"] = owner.email
        journaling("live.owner", line)

        return owner
    }

    func requireNotStoredUnderAnotherHat(_ live: Data, statedAs stated: String) throws {
        guard case .hat(let id) = matchWithStoredLogins(live, statedAs: stated).match,
              let owner = claudeHats.first(where: { $0.id == id }) else { return }

        throw SwitchError.identityMismatch(expected: stated, actual: owner.email)
    }

    func getStatedOwner(of live: Data?) throws -> String? {
        guard live != nil else { return nil }
        guard let email = liveEmail() else { throw SwitchError.identityUnknown }

        return email
    }

    func requireStillLive(_ expected: String?, stated: String?) throws {
        guard let expected else { return }
        if let stated, Account.sameAddress(stated, expected) { return }

        throw SwitchError.liveMoved(stated ?? "nobody")
    }

    private func claudeHat(at email: String) -> Account? {
        claudeHats.first { Account.sameAddress($0.email, email) }
    }

    private func matchWithStoredLogins(
        _ live: Data,
        statedAs stated: String
    ) -> (match: LiveLoginMatch, unreadable: [String]) {
        var stored: [StoredLogin] = []
        var unreadable: [String] = []
        for hat in claudeHats {
            do {
                guard let credential = try keychain.read(Slot.parked(hat.id)) else { continue }
                stored.append(StoredLogin(hatID: hat.id, credential: credential))
            } catch {
                unreadable.append(String(hat.id.prefix(8)))
            }
        }

        return (LiveLoginMatch.of(live, named: claudeHat(at: stated)?.id, among: stored), unreadable)
    }
}
