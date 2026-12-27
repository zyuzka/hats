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
        let match = getMatch(for: live, statedAs: stated)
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
            let verdict = getProfileVerdict(on: live, expecting: stated)
            try requireUnchanged(live, inSlot: liveSlot)
            guard let now = liveEmail(), Account.sameAddress(now, stated) else {
                throw SwitchError.liveChangedDuringTheCheck
            }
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

    func getProfileVerdict(on credential: Data, expecting expected: String) -> IdentityVerdict {
        IdentityCheck.of(
            expected,
            credential: CredentialPayload(raw: credential),
            fetching: fetchingTokenIdentity
        )
    }

    func getOwner(named said: TokenIdentity) -> LiveLoginOwner {
        let known = claudeHats.first { hat in
            guard case .string(let uuid)? = hat.identity?.oauthAccount["accountUuid"] else { return false }

            return uuid == said.accountUUID
        }
        let hat = known ?? getClaudeHat(at: said.email)

        return hat.map { LiveLoginOwner($0, by: .profile) } ?? LiveLoginOwner(address: said.email, by: .profile)
    }

    func requireUnchanged(_ live: Data?, inSlot liveSlot: String) throws {
        guard try keychain.read(liveSlot) == live else { throw SwitchError.liveChangedDuringTheCheck }
    }

    func requireNotStoredUnderAnotherHat(_ live: Data, statedAs stated: String) throws {
        let match = getMatch(for: live, statedAs: stated)
        guard !match.holders.contains(where: { $0 == match.named }),
              let owner = claudeHats.first(where: { match.holders.contains($0.id) }) else { return }

        throw SwitchError.identityMismatch(expected: stated, actual: owner.email)
    }

    func canStoreTheLiveLogin(for email: String) -> Bool {
        guard let configuration = try? CLIState.configurationNow(world: system),
              case .holding(let live) = liveSlotNow(inSlot: configuration.credentialService) else { return false }

        return isKnownToBeFree(live, for: email)
    }

    func isKnownToBeFree(_ live: Data, for email: String) -> Bool {
        let match = getMatch(for: live, statedAs: email)

        return match.unreadable.isEmpty && match.holders.allSatisfy { $0 == match.named }
    }

    func getStatedOwner(of live: Data?) throws -> String? {
        guard live != nil else { return nil }
        guard let email = liveEmail() else { throw SwitchError.identityUnknown }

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

    func getMatch(for login: Data, statedAs stated: String) -> LiveLoginMatch {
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

        return LiveLoginMatch.find(
            login,
            named: getClaudeHat(at: stated)?.id,
            among: stored,
            unreadable: unreadable
        )
    }
}
