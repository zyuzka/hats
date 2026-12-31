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

        return try withOperation {
            try hasSwitchedInAnOperation(
                to: id,
                leaving: .anyOf(expected),
                meters: (meters, targetMeters),
                using: configuration
            )
        }
    }

    func hasSwitchedInAnOperation(
        to id: String,
        leaving: LoginToLeave,
        meters: (worn: MeterReading, target: MeterReading),
        using configuration: CLIConfiguration
    ) throws -> Bool {
        guard let target = claudeHats.first(where: { $0.id == id }) else {
            throw SwitchError.unknownAccount(id)
        }
        operation?.needed.insert(Slot.parked(id))
        let compared = try getComparedLogins(leaving, using: configuration)
        guard let parked = try getStoredLogin(of: target, among: compared.stored) else {
            throw SwitchError.notCaptured(target.display)
        }
        let liveBefore = try getLive(in: compared)
        try requireTheLoginIsNotInAFile(liveBefore, in: configuration)
        try requireStillEmptied(liveBefore, leaving: leaving)
        let incoming = try getLoginToPutOn(
            parked,
            over: configuration.credentialService,
            for: target
        )
        journalOnce("activate.begin", beginningOfTheSwitch(
            target: target,
            incoming: incoming,
            liveBefore: liveBefore,
            meters: meters.worn,
            targetMeters: meters.target
        ))

        let seen = LoginsBeforeTheSwitch(
            configuration: configuration,
            live: liveBefore,
            target: target,
            incoming: incoming,
            logins: compared.stored.createCopy(with: incoming, of: id)
        )

        return try hasPutOn(seen, leaving: leaving)
    }

    func begin(_ operation: LoginOperation, toPutOn id: String) throws {
        try requireReadableIndex()
        guard let target = claudeHats.first(where: { $0.id == id }) else { throw SwitchError.unknownAccount(id) }
        let slot = Slot.parked(id)
        guard let parked = try keychain.read(slot) else { throw SwitchError.notCaptured(target.display) }
        operation.needed.insert(slot)
        operation.noteStored(parked, in: slot)
        try within(operation) {
            _ = try getClaimedLogin(
                CredentialPayload(raw: parked),
                in: slot,
                of: target
            )
        }
    }

    private func getComparedLogins(
        _ leaving: LoginToLeave,
        using configuration: CLIConfiguration
    ) throws -> ComparedLogins {
        do {
            return try getComparedLogins(using: configuration)
        } catch SwitchError.liveChangedDuringTheCheck where leaving.ended != nil {
            throw SwitchError.liveMoved("another login")
        }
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
            "hat": target.shortNumber,
            "incoming": Journal.fingerprint(incoming),
            "live": Journal.fingerprint(liveBefore),
            "activeID": String((activeID ?? "-").prefix(8)),
        ]
        if let trouble = meters.trouble { begin["usageTrouble"] = trouble }

        return begin
    }

    func getHat(ownedBy email: String) throws -> Account {
        guard let owner = claudeHats.first(where: { Account.sameAddress($0.email, email) }) else {
            throw SwitchError.outgoingUnknown(email)
        }

        return owner
    }

    func park(_ outgoing: LoginToKeep, statedIn stateFile: CLIStateReading) throws {
        let owner = outgoing.hat
        let identity = stateFile.url
            .flatMap { CLIState.readIdentity(at: $0) }
            .flatMap { $0.matches(owner.email) ? $0 : nil }
        Journal.log("park.outgoing", [
            "owner": owner.email,
            "hat": owner.shortNumber,
            "payload": Journal.fingerprint(outgoing.kept),
            "identity": identity?.email ?? "none",
            "stateFile": stateFile.journalName,
        ])
        try setLogin(outgoing, label: "\(owner.display)'s previous login")
        noteStored(
            owner.id,
            payload: CredentialPayload(raw: outgoing.kept),
            identity: outgoing.getIdentity(knowing: identity),
            disagreement: outgoing.isStoredKept ? owner.identityDisagreement : nil
        )
    }
}
