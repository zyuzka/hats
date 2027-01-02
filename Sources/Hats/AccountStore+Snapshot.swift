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

    func getComparedLogins(
        using configuration: CLIConfiguration,
        needingTheName: Bool = false
    ) throws -> ComparedLogins {
        try getComparedLogins(
            using: configuration,
            needingTheName: needingTheName,
            isBeforeAWrite: false
        )
    }

    func requireNothingHasMoved(from live: Data?, using configuration: CLIConfiguration) throws {
        let now = try getComparedLogins(
            using: configuration,
            needingTheName: false,
            isBeforeAWrite: true
        )
        guard now.live == LiveSlotNow(live) else { throw SwitchError.liveChangedDuringTheCheck }
        try operation?.requireEveryAnswerIsUsed()
    }

    func requireTheLiveLogin(_ live: Data, in configuration: CLIConfiguration) throws {
        do {
            try requireNoRenewal(in: configuration)
            guard try keychain.read(configuration.credentialService) == live else {
                throw SwitchError.liveChangedDuringTheCheck
            }
            try requireNoRenewal(in: configuration)
        } catch {
            operation?.noteTheOutgoingIsStored()
            try? recordCompletedChange("storing the outgoing login")
            throw error
        }
    }

    private func getComparedLogins(
        using configuration: CLIConfiguration,
        needingTheName: Bool,
        isBeforeAWrite: Bool
    ) throws -> ComparedLogins {
        guard let operation else { throw ClaudeQuestion.name(configuration) }
        let name = try operation.getName(in: configuration)
        try operation.requireStillWanted()
        let now = getFacts(in: configuration, readingTheLogin: name.facts.live != nil)
        guard now.live == name.facts.live, name.isStillTrue(by: now, needingTheName: needingTheName) else {
            throw SwitchError.liveChangedDuringTheCheck
        }
        try operation.requireTheSameHats(claudeHats)
        let stored = getStoredLogins(needing: operation.needed)
        try requireStillStored(stored, isBeforeAWrite: isBeforeAWrite)
        guard !isBeforeAWrite || isStillLive(now.live, in: configuration) else {
            throw SwitchError.liveChangedDuringTheCheck
        }

        return ComparedLogins(name: name, live: now.live ?? .unreadable, stored: stored)
    }

    private func isStillLive(_ live: LiveSlotNow?, in configuration: CLIConfiguration) -> Bool {
        live == nil || liveSlotNow(inSlot: configuration.credentialService) == live
    }

    func getLive(in compared: ComparedLogins) throws -> Data? {
        switch compared.live {
        case .holding(let live): return live
        case .empty: return nil
        case .unreadable:
            _ = try keychain.read(compared.name.configuration.credentialService)
            throw SwitchError.liveChangedDuringTheCheck
        }
    }
}

struct ComparedLogins {
    let name: StatedName
    let live: LiveSlotNow
    let stored: StoredLogins
}

private extension LiveSlotNow {
    init(_ login: Data?) { self = login.map { .holding($0) } ?? .empty }
}
