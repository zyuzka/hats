import Foundation

struct LoginToLeave {
    let expected: String?
    let ended: EndedLogin?

    static func anyOf(_ expected: String?) -> LoginToLeave { LoginToLeave(expected: expected, ended: nil) }
}

private struct ServicesToKeep {
    let hat: Account
    let stored: Data
    let kept: Data
}

extension AccountStore {
    func hasSwitched(
        by outcome: AutoSwitchOutcome,
        meters: MeterReading,
        targetMeters: MeterReading,
        using configuration: CLIConfiguration
    ) throws -> Bool {
        guard let record = outcome.record else { return false }
        guard case .fireAfterTheEnd(_, let login) = outcome.decision else {
            return try hasSwitched(
                to: record.to,
                insteadOf: record.from,
                meters: meters,
                targetMeters: targetMeters,
                using: configuration
            )
        }
        guard login.configuration?.hasTheSettings(of: configuration) == true else {
            throw SwitchError.liveMoved("another configuration folder")
        }
        try requireReadableIndex()

        return try withOperation {
            try hasSwitchedInAnOperation(
                to: record.to,
                leaving: LoginToLeave(expected: nil, ended: login),
                meters: (meters, targetMeters),
                using: configuration
            )
        }
    }

    func hasSwitched(
        to id: String,
        over expected: String?,
        shownIn shown: CLIConfiguration?,
        meters: MeterReading,
        targetMeters: MeterReading,
        using configuration: CLIConfiguration
    ) throws -> Bool {
        if let shown, !shown.hasTheSettings(of: configuration) {
            throw SwitchError.liveMoved("another configuration folder")
        }

        return try hasSwitched(
            to: id,
            over: expected,
            meters: meters,
            targetMeters: targetMeters,
            using: configuration
        )
    }

    func requireStillEmptied(_ live: Data?, leaving: LoginToLeave) throws {
        guard leaving.ended != nil, LiveLoginState.of(live) != .emptied else { return }

        throw SwitchError.liveMoved("another login")
    }

    func isOverAnEmptiedLogin(_ seen: LoginsBeforeTheSwitch, leaving: LoginToLeave) -> Bool {
        LiveLoginState.of(seen.live) == .emptied && (seen.live != nil || leaving.ended != nil)
    }

    func putOnOverTheEmptied(_ seen: LoginsBeforeTheSwitch, leaving: LoginToLeave) throws {
        do {
            try putOnCheckingTheLiveSlot(seen, leaving: leaving)
        } catch SwitchError.liveChangedDuringTheCheck where leaving.ended != nil {
            throw SwitchError.liveMoved("another login")
        }
    }

    private func putOnCheckingTheLiveSlot(_ seen: LoginsBeforeTheSwitch, leaving: LoginToLeave) throws {
        let stated = try getNameOverTheEmptied(seen, leaving: leaving)
        let stateFileURL = try seen.configuration.stateFile().require()
        try requireOwnLogin(
            seen,
            ownedBy: nil,
            among: getStoredLogins(knowing: [seen.target.id: seen.incoming])
        )
        let services = try findRestToKeep(
            seen,
            leaving: leaving,
            statedAs: stated,
            in: stateFileURL
        )
        try requireTheNameStillTrue(using: seen.configuration)
        try requireUnchanged(seen)
        var incoming = seen.incoming
        if let services {
            try store(services)
            if services.hat.id == seen.target.id { incoming = services.kept }
        }
        try requireUnchanged(seen.live, inSlot: seen.liveSlot)
        let putting = LoginsBeforeTheSwitch(
            configuration: seen.configuration,
            live: seen.live,
            target: seen.target,
            incoming: incoming
        )
        try putLive(putting, statedIn: stateFileURL)
        try noteTheSwitchDone(
            seen.target.id,
            target: seen.target,
            liveAfter: incoming,
            using: seen.configuration
        )
    }

    private func getNameOverTheEmptied(
        _ seen: LoginsBeforeTheSwitch,
        leaving: LoginToLeave
    ) throws -> String? {
        let identity = try getAnsweredName(using: seen.configuration)
        guard identity != .unreadable else { throw SwitchError.identityUnknown }
        guard let ended = leaving.ended else {
            try requireStillLive(leaving.expected, stated: identity.email, ownedBy: nil)
            return identity.email
        }
        if let stated = identity.email, findClaudeHat(at: stated)?.id != ended.hat {
            throw SwitchError.liveMoved(stated)
        }

        return identity.email
    }

    private func findRestToKeep(
        _ seen: LoginsBeforeTheSwitch,
        leaving: LoginToLeave,
        statedAs stated: String?,
        in stateFile: URL
    ) throws -> ServicesToKeep? {
        guard let live = seen.live, CredentialRewrite.hasMoreThanALogin(live) else { return nil }
        do {
            return try findProvenRest(
                of: live,
                in: seen.configuration,
                leaving: leaving,
                names: [stated].compactMap { $0 },
                stateFile: stateFile
            )
        } catch let error as SwitchError where !CredentialRewrite.hasServices(live) {
            journaling("park.restDropped", ["reason": error.localizedDescription])
            return nil
        }
    }

    private func findProvenRest(
        of live: Data,
        in configuration: CLIConfiguration,
        leaving: LoginToLeave,
        names: [String],
        stateFile: URL
    ) throws -> ServicesToKeep {
        guard let hat = findRememberedHat(in: configuration, leaving: leaving),
              let named = CLIState.readNames(at: stateFile),
              (names + named).allSatisfy({ Account.sameAddress($0, hat.email) })
        else { throw SwitchError.servicesOfNobodyKnown }
        guard let stored = try getClaimedStoredLogin(of: hat),
              CredentialPayload(raw: stored).oauth != nil,
              let kept = CredentialRewrite.withTheRest(of: live, in: stored)
        else { throw SwitchError.servicesHaveNoPlace(hat.display) }

        return ServicesToKeep(hat: hat, stored: stored, kept: kept)
    }

    private func findRememberedHat(in configuration: CLIConfiguration, leaving: LoginToLeave) -> Account? {
        if let ended = leaving.ended { return claudeHats.first { $0.id == ended.hat } }
        guard let login = findRememberedLogin(), login.isIn(configuration), login.hat == activeID else { return nil }

        return claudeHats.first { $0.id == login.hat }
    }

    private func store(_ services: ServicesToKeep) throws {
        let slot = Slot.parked(services.hat.id)
        try requireUnchanged(services.stored, inSlot: slot)
        journaling("park.services", ["owner": services.hat.email])
        guard services.kept != services.stored else { return }
        _ = try writeVerified(
            services.kept,
            to: slot,
            label: "\(services.hat.display)'s connected services"
        )
    }
}
