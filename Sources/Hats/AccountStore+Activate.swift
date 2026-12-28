import Foundation

extension AccountStore {
    func hasSwitched(
        to id: String,
        insteadOf worn: String,
        meters: MeterReading,
        targetMeters: MeterReading
    ) throws -> Bool {
        guard let hat = claudeHats.first(where: { $0.id == worn }) else { throw SwitchError.unknownAccount(worn) }

        return try hasSwitched(
            to: id,
            over: hat.email,
            meters: meters,
            targetMeters: targetMeters
        )
    }

    func hasSwitched(
        to id: String,
        over expected: String?,
        meters: MeterReading,
        targetMeters: MeterReading
    ) throws -> Bool {
        try requireReadableIndex()
        let configuration = try CLIState.configurationNow(world: system)
        guard let target = claudeHats.first(where: { $0.id == id }) else {
            throw SwitchError.unknownAccount(id)
        }
        guard let parked = try keychain.read(Slot.parked(id)) else {
            throw SwitchError.notCaptured(target.display)
        }
        let liveSlot = configuration.credentialService
        let liveBefore = try keychain.read(liveSlot)
        var claimed: [String] = []
        defer { claimed.forEach(renewals.endTheClaim) }
        let incoming = try getLoginToPutOn(
            parked,
            over: liveSlot,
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
            liveSlot: liveSlot,
            live: liveBefore,
            target: target,
            incoming: incoming
        )

        return try hasPutOn(
            seen,
            over: expected,
            using: configuration
        )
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
