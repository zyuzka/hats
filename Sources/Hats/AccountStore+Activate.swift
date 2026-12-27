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
        guard let incoming = try keychain.read(Slot.parked(id)) else {
            throw SwitchError.notCaptured(target.display)
        }
        let liveSlot = configuration.credentialService
        let liveBefore = try keychain.read(liveSlot)
        Journal.log("activate.begin", beginningOfTheSwitch(
            target: target,
            incoming: incoming,
            liveBefore: liveBefore,
            meters: meters,
            targetMeters: targetMeters
        ))

        let stated = try getStatedOwner(of: liveBefore)
        let isNamedAsTarget = stated.map { Account.sameAddress($0, target.email) } ?? false
        if !isNamedAsTarget { try requireStillLive(expected, stated: stated) }
        let owner = try liveBefore.flatMap { live in
            try stated.map { try getOwner(of: live, inSlot: liveSlot, statedAs: $0, at: "activate") }
        }
        let stateFile = configuration.stateFile()
        if let live = liveBefore, let owner, Account.sameAddress(owner.email, target.email) {
            guard isNamedAsTarget else {
                try putTheNameRight(for: target, holding: live, stored: incoming, inSlot: liveSlot, in: stateFile)
                return true
            }
            try storeTheLoginAlreadyLive(live, of: target, provenBy: owner.source, using: configuration)
            return false
        }
        try requireStillLive(expected, stated: stated)
        try requireOwnLogin(incoming, of: target, over: liveBefore, inSlot: liveSlot, ownedBy: owner)

        let stateFileURL = try stateFile.require()

        if let outgoing = liveBefore, let owner {
            try park(outgoing, belongingTo: owner.email, statedIn: stateFile)
        }

        let liveAfter = try putLive(
            incoming,
            of: target,
            over: liveBefore,
            inSlot: liveSlot,
            statedIn: stateFileURL
        )

        try noteTheSwitchDone(id, target: target, liveAfter: liveAfter)

        return true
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
