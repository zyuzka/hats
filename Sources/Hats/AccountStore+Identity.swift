import Foundation

extension AccountStore {
    func askWhoseTokenIsInTheSlot(
        expecting expected: String,
        of hat: String,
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
            let details = verdict.journalled(at: moment, expecting: expected, of: hat)
            DispatchQueue.main.async {
                Journal.log(IdentityCheck.operation, details)
            }
        }
    }

    func getOwner(
        of live: Data,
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
            "statedHat": getHatNumber(at: stated),
            "live": Journal.fingerprint(live),
        ]
        var said: LiveLoginOwner?
        if match.doubt != nil || hasAnAnswer(about: live) {
            let verdict = try getProfileVerdict(on: live, expecting: stated)
            if verdict.identity == nil {
                match = getMatchWithNoSlotSkipped(
                    for: live,
                    statedAs: stated,
                    among: logins
                )
            }
            line["reason"] = match.doubt ?? "asked before"
            line["profile"] = verdict.reading
            said = verdict.identity.map(getOwner(named:))
        }
        if !match.unreadable.isEmpty {
            line["unreadableSlots"] = match.unreadable.map { String($0.prefix(8)) }.joined(separator: " ")
        }
        let owner = said ?? getOwner(from: match, statedAs: stated)
        line["by"] = owner.source.rawValue
        line["owner"] = owner.email
        line["ownerHat"] = owner.hat ?? "-"
        journalOnce("live.owner", line)

        return owner
    }

    func getProfileVerdict(on credential: Data, expecting expected: String) throws -> IdentityVerdict {
        let payload = CredentialPayload(raw: credential)
        if let token = payload.accessToken, let answer = operation?.findProfile(of: token) {
            return IdentityVerdict(expecting: expected, fetch: answer)
        }

        return try IdentityCheck.of(expected, credential: payload) { token in
            throw ClaudeQuestion.profile(accessToken: token)
        }
    }

    func getOwner(named said: TokenIdentity) -> LiveLoginOwner {
        let hat = LoginOwners.findHat(named: said, among: claudeHats)

        return hat.map { LiveLoginOwner($0, by: .profile) } ?? LiveLoginOwner(address: said.email, by: .profile)
    }

    func getStatedOwner(of live: Data?, using configuration: CLIConfiguration) throws -> String? {
        guard live != nil else { return nil }
        guard let email = try getAnsweredName(using: configuration).email else { throw SwitchError.identityUnknown }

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

    func findClaudeHat(at email: String) -> Account? {
        claudeHats.first { Account.sameAddress($0.email, email) }
    }

    func getHatNumber(at email: String?) -> String {
        email.flatMap { findClaudeHat(at: $0) }?.shortNumber ?? "-"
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
            named: findClaudeHat(at: stated)?.id,
            among: logins.stored,
            unreadable: logins.unreadable + logins.skipped
        )
    }
}
