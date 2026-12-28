import Foundation

extension AccountStore {
    func hasSwitched(
        to id: String,
        insteadOf worn: String,
        meters: MeterReading,
        targetMeters: MeterReading,
        using configuration: CLIConfiguration
    ) throws -> Bool {
        guard let hat = claudeHats.first(where: { $0.id == worn }) else { throw SwitchError.unknownAccount(worn) }

        return try hasSwitched(
            to: id,
            over: hat.email,
            meters: meters,
            targetMeters: targetMeters,
            using: configuration
        )
    }

    func hasSwitched(
        to id: String,
        over expected: String?,
        meters: MeterReading,
        targetMeters: MeterReading,
        using configuration: CLIConfiguration
    ) throws -> Bool {
        try requireReadableIndex()
        guard let target = claudeHats.first(where: { $0.id == id }) else {
            throw SwitchError.unknownAccount(id)
        }
        guard let parked = try keychain.read(Slot.parked(id)) else {
            throw SwitchError.notCaptured(target.display)
        }
        let liveBefore = try keychain.read(configuration.credentialService)
        var claimed: [String] = []
        defer { claimed.forEach(renewals.endTheClaim) }
        let incoming = try getLoginToPutOn(
            parked,
            over: configuration.credentialService,
            for: target,
            claiming: &claimed
        )
        Journal.log("activate.begin", beginningOfTheSwitch(
            target: target,
            incoming: incoming,
            liveBefore: liveBefore,
            meters: meters,
            targetMeters: targetMeters
        ))

        let seen = LoginsBeforeTheSwitch(
            configuration: configuration,
            live: liveBefore,
            target: target,
            incoming: incoming
        )

        return try hasPutOn(seen, over: expected)
    }

    func beginningOfTheSwitch(
        target: Account,
        incoming: Data,
        liveBefore: Data?,
        meters: MeterReading,
        targetMeters: MeterReading
    ) -> [String: String] {
        var begin = [
            "usage": meters.line,
            "usageAge": meters.age,
            "targetUsage": targetMeters.line,
            "targetUsageAge": targetMeters.age,
            "target": target.email,
            "incoming": Journal.fingerprint(incoming),
            "live": Journal.fingerprint(liveBefore),
            "activeID": String((activeID ?? "-").prefix(8)),
        ]
        if let trouble = meters.trouble { begin["usageTrouble"] = trouble }

        return begin
    }

    func park(_ outgoing: Data, belongingTo email: String, statedIn stateFile: CLIStateReading) throws {
        guard let owner = claudeHats.first(where: { Account.sameAddress($0.email, email) }) else {
            throw SwitchError.outgoingUnknown(email)
        }
        if let stored = findLaterLogin(of: owner, than: outgoing) {
            journaling("park.storedKept", [
                "owner": owner.email,
                "live": Journal.fingerprint(outgoing),
                "stored": Journal.fingerprint(stored),
            ])
            return
        }
        let identity = stateFile.url
            .flatMap { CLIState.readIdentity(at: $0) }
            .flatMap { $0.matches(email) ? $0 : nil }
        Journal.log("park.outgoing", [
            "owner": owner.email,
            "payload": Journal.fingerprint(outgoing),
            "identity": identity?.email ?? "none",
            "stateFile": stateFile.journalName,
        ])
        _ = try writeVerified(
            outgoing,
            to: Slot.parked(owner.id),
            label: "\(owner.display)'s previous login"
        )
        noteStored(owner.id, payload: CredentialPayload(raw: outgoing), identity: identity)
    }

    private func findLaterLogin(of hat: Account, than outgoing: Data) -> Data? {
        guard let stored = try? keychain.read(Slot.parked(hat.id)) else { return nil }
        let held = renewals.findAnswer(for: CredentialPayload(raw: stored))
        let newest = held.flatMap { CredentialRewrite.merged(stored, with: $0.login) } ?? stored
        guard let storedEnd = CredentialPayload(raw: newest).accessExpires,
              let outgoingEnd = CredentialPayload(raw: outgoing).accessExpires,
              storedEnd > outgoingEnd,
              !isAnothers(
                  stored,
                  storedUnder: hat,
                  renewedAs: newest
              ) else { return nil }

        return stored
    }

    private func isAnothers(
        _ login: Data,
        storedUnder hat: Account,
        renewedAs newest: Data
    ) -> Bool {
        let holders = getStoredLogins().stored.filter { LiveLoginMatch.isSameLogin($0.credential, login) }
        guard holders.allSatisfy({ $0.hatID == hat.id }) else { return true }
        guard let said = getProfileVerdict(on: newest, expecting: hat.email).identity else { return false }

        return !Account.sameAddress(getOwner(named: said).email, hat.email)
    }

    @discardableResult
    func rollingBackOnFailure<Result>(
        incoming: Data,
        liveBefore: Data?,
        target: Account,
        inSlot liveSlot: String,
        _ step: () throws -> Result
    ) throws -> Result {
        do {
            return try step()
        } catch {
            try restoreLiveSlot(
                liveBefore,
                attempted: incoming,
                target: target,
                inSlot: liveSlot,
                after: error
            )
            throw error
        }
    }
}
