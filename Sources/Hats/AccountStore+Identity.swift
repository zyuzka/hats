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
        let match = matchWithStoredLogins(live, statedAs: stated)
        var line = [
            "at": moment,
            "stated": stated,
            "live": Journal.fingerprint(live),
        ]
        if !match.unreadable.isEmpty {
            line["unreadableSlots"] = match.unreadable.map { String($0.prefix(8)) }.joined(separator: " ")
        }
        var said: LiveLoginOwner?
        if let doubt = match.doubt {
            let verdict = askTheProfile(whose: live, expecting: stated)
            try requireUnchanged(live, inSlot: liveSlot)
            line["reason"] = doubt
            line["profile"] = verdict.reading
            said = verdict.identity.map(getOwner(named:))
        }
        let owner = said ?? getOwner(from: match, statedAs: stated)
        line["by"] = owner.source.rawValue
        line["owner"] = owner.email
        journaling("live.owner", line)

        return owner
    }

    func askTheProfile(whose credential: Data, expecting expected: String) -> IdentityVerdict {
        IdentityCheck.of(
            expected,
            credential: CredentialPayload(raw: credential),
            fetching: fetchingTokenIdentity
        )
    }

    func getOwner(named said: TokenIdentity) -> LiveLoginOwner {
        let hat = claudeHat(at: said.email) ?? claudeHats.first { hat in
            guard case .string(let uuid)? = hat.identity?.oauthAccount["accountUuid"] else { return false }

            return uuid == said.accountUUID
        }

        return hat.map { LiveLoginOwner($0, by: .profile) } ?? LiveLoginOwner(address: said.email, by: .profile)
    }

    func requireUnchanged(_ live: Data?, inSlot liveSlot: String) throws {
        guard try keychain.read(liveSlot) == live else { throw SwitchError.liveChangedDuringTheCheck }
    }

    func requireNotStoredUnderAnotherHat(_ live: Data, statedAs stated: String) throws {
        let match = matchWithStoredLogins(live, statedAs: stated)
        guard let holder = match.onlyHolder, holder != match.named,
              let owner = claudeHats.first(where: { $0.id == holder }) else { return }

        throw SwitchError.identityMismatch(expected: stated, actual: owner.email)
    }

    func requireTheLiveLoginIsFree(for email: String) throws {
        let configuration = try CLIState.configurationNow(world: system)
        guard let live = try keychain.read(configuration.credentialService) else { return }

        try requireNotStoredUnderAnotherHat(live, statedAs: email)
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

    private func getOwner(from match: LiveLoginMatch, statedAs stated: String) -> LiveLoginOwner {
        let holder = claudeHats.first { $0.id == match.onlyHolder }

        return holder.map { LiveLoginOwner($0, by: .slots) } ?? LiveLoginOwner(address: stated, by: .name)
    }

    func matchWithStoredLogins(_ login: Data, statedAs stated: String) -> LiveLoginMatch {
        var stored: [StoredLogin] = []
        var unreadable: [String] = []
        for hat in claudeHats {
            do {
                guard let credential = try keychain.read(Slot.parked(hat.id)) else { continue }
                stored.append(StoredLogin(hatID: hat.id, credential: credential))
            } catch {
                unreadable.append(hat.id)
            }
        }

        return LiveLoginMatch.of(login, named: claudeHat(at: stated)?.id, among: stored, unreadable: unreadable)
    }
}
