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
        using configuration: CLIConfiguration,
        statedAs stated: String,
        among logins: StoredLogins,
        at moment: String
    ) throws -> LiveLoginOwner {
        var match = getMatch(
            for: live,
            statedAs: stated,
            among: logins
        )
        var line = [
            "at": moment,
            "stated": stated,
            "live": Journal.fingerprint(live),
        ]
        var said: LiveLoginOwner?
        if let doubt = match.doubt {
            let verdict = getProfileVerdict(on: live, expecting: stated)
            if verdict.identity == nil {
                match = getMatchWithNoSlotSkipped(
                    for: live,
                    statedAs: stated,
                    among: logins
                )
            }
            try requireUnchanged(live, inSlot: configuration.credentialService)
            if let now = getLiveIdentity(using: configuration).email, !Account.sameAddress(now, stated) {
                throw SwitchError.liveChangedDuringTheCheck
            }
            line["reason"] = doubt
            line["profile"] = verdict.reading
            said = verdict.identity.map(getOwner(named:))
        }
        if !match.unreadable.isEmpty {
            line["unreadableSlots"] = match.unreadable.map { String($0.prefix(8)) }.joined(separator: " ")
        }
        let owner = said ?? getOwner(from: match, statedAs: stated)
        line["by"] = owner.source.rawValue
        line["owner"] = owner.email
        journaling("live.owner", line)

        return owner
    }

    func getProfileVerdict(on credential: Data, expecting expected: String) -> IdentityVerdict {
        IdentityCheck.of(
            expected,
            credential: CredentialPayload(raw: credential),
            fetching: fetchingTokenIdentity
        )
    }

    func getOwner(named said: TokenIdentity) -> LiveLoginOwner {
        let known = claudeHats.filter { hat in
            guard case .string(let uuid)? = hat.identity?.oauthAccount["accountUuid"] else { return false }

            return uuid == said.accountUUID
        }
        let hat = known.first { Account.sameAddress($0.email, said.email) }
            ?? known.first
            ?? getClaudeHat(at: said.email)

        return hat.map { LiveLoginOwner($0, by: .profile) } ?? LiveLoginOwner(address: said.email, by: .profile)
    }

    func requireUnchanged(_ live: Data?, inSlot liveSlot: String) throws {
        guard try keychain.read(liveSlot) == live else { throw SwitchError.liveChangedDuringTheCheck }
    }

    func getStatedOwner(of live: Data?, using configuration: CLIConfiguration) throws -> String? {
        guard live != nil else { return nil }
        guard let email = getLiveIdentity(using: configuration).email else { throw SwitchError.identityUnknown }

        return email
    }

    func requireStillLive(
        _ expected: String?,
        stated: String?,
        ownedBy owner: LiveLoginOwner?
    ) throws {
        guard let expected else { return }
        if let owner, owner.source == .profile, Account.sameAddress(owner.email, expected) { return }
        if let stated, Account.sameAddress(stated, expected) { return }

        throw SwitchError.liveMoved(stated ?? "nobody")
    }

    private func getClaudeHat(at email: String) -> Account? {
        claudeHats.first { Account.sameAddress($0.email, email) }
    }

    private func getOwner(from match: LiveLoginMatch, statedAs stated: String) -> LiveLoginOwner {
        let holder = claudeHats.first { $0.id == match.onlyHolder }

        return holder.map { LiveLoginOwner($0, by: .slots) } ?? LiveLoginOwner(address: stated, by: .name)
    }

    func getMatch(
        for login: Data,
        statedAs stated: String,
        among logins: StoredLogins
    ) -> LiveLoginMatch {
        LiveLoginMatch.find(
            login,
            named: getClaudeHat(at: stated)?.id,
            among: logins.stored,
            unreadable: logins.unreadable + logins.skipped
        )
    }
}
