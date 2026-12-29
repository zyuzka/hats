import Foundation

struct LoginFacts: Equatable {
    let live: LiveSlotNow?
    let stateFile: URL?
    let names: [String]?
}

struct StatedName {
    let configuration: CLIConfiguration
    let identity: LiveIdentity
    let facts: LoginFacts

    var hasReadTheLogin: Bool { facts.live != nil && facts.live != .unreadable }

    fileprivate func isStillTrue(by now: LoginFacts, needingTheName: Bool) -> Bool {
        guard now.stateFile == facts.stateFile else { return false }
        if now.names == facts.names { return true }
        guard let named = now.names?.first else { return !needingTheName }
        let before = facts.names == nil ? identity.email : facts.names?.first

        return before.map { Account.sameAddress($0, named) } ?? false
    }
}

extension AccountStore {
    func getFacts(in configuration: CLIConfiguration, readingTheLogin: Bool) -> LoginFacts {
        let stateFile = configuration.stateFile().url

        return LoginFacts(
            live: readingTheLogin ? liveSlotNow(inSlot: configuration.credentialService) : nil,
            stateFile: stateFile,
            names: stateFile.flatMap { CLIState.readNames(at: $0) }
        )
    }

    func isStillTrue(
        _ name: StatedName,
        readingTheLogin: Bool,
        needingTheName: Bool
    ) -> Bool {
        let now = getFacts(in: name.configuration, readingTheLogin: readingTheLogin)
        guard !readingTheLogin || now.live == name.facts.live else { return false }

        return name.isStillTrue(by: now, needingTheName: needingTheName)
    }

    func requireStillTrue(_ name: StatedName, needingTheName: Bool = false) throws {
        let isStillTrue = isStillTrue(
            name,
            readingTheLogin: name.facts.live != nil,
            needingTheName: needingTheName
        )
        guard isStillTrue else { throw SwitchError.liveChangedDuringTheCheck }
    }

    func requireTheSnapshot(using configuration: CLIConfiguration, needingTheName: Bool = false) throws {
        guard let operation else { throw ClaudeQuestion.name(configuration) }
        try requireStillTrue(try operation.getName(in: configuration), needingTheName: needingTheName)
        try operation.requireStillWanted()
    }

    func requireTheSnapshotBeforeAWrite(
        of live: Data?,
        using configuration: CLIConfiguration,
        stored: [SeenSlot]
    ) throws {
        try requireTheSnapshot(using: configuration)
        try operation?.requireNothingMissed(among: claudeHats)
        try requireUnchanged(live, inSlot: configuration.credentialService)
        for seen in stored { try requireUnchanged(seen.login, inSlot: seen.slot) }
    }

    func requireUnchanged(_ login: Data?, inSlot slot: String) throws {
        guard try keychain.read(slot) == login else { throw SwitchError.liveChangedDuringTheCheck }
    }
}

struct SeenSlot {
    let slot: String
    let login: Data?
}

extension LoginToKeep {
    var seen: SeenSlot { SeenSlot(slot: slot, login: stored) }
}

extension LoginsBeforeTheSwitch {
    var seenTarget: SeenSlot { SeenSlot(slot: Slot.parked(target.id), login: incoming) }
}
