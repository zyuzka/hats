import Foundation

enum ClaudeQuestion: Error, Equatable {
    case name(CLIConfiguration)
    case profile(accessToken: String)
    case sessionSlots
}

enum ClaudeAnswer {
    case name(StatedName)
    case profile(ProfileFetch, accessToken: String)
    case sessionSlots([String]?)
}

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
}

struct ClaudeLook {
    let found: FoundConfiguration
    let name: StatedName?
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

    func getStatedName(in configuration: CLIConfiguration) -> StatedName {
        let facts = getFacts(in: configuration, readingTheLogin: true)

        return StatedName(
            configuration: configuration,
            identity: getLiveIdentity(using: configuration),
            facts: facts
        )
    }

    func getShownName(in configuration: CLIConfiguration) -> StatedName {
        let isSomebodyNamed = getFacts(in: configuration, readingTheLogin: false).names != []
        let before = getFacts(in: configuration, readingTheLogin: isSomebodyNamed)
        let identity = getLiveIdentity(using: configuration)
        guard before.live == nil, case .account = identity else {
            return StatedName(
                configuration: configuration,
                identity: identity,
                facts: before
            )
        }

        return StatedName(
            configuration: configuration,
            identity: identity,
            facts: LoginFacts(
                live: liveSlotNow(inSlot: configuration.credentialService),
                stateFile: before.stateFile,
                names: before.names
            )
        )
    }

    func isStillTrue(_ name: StatedName) -> Bool {
        let now = getFacts(in: name.configuration, readingTheLogin: name.hasReadTheLogin)

        return (!name.hasReadTheLogin || now.live == name.facts.live)
            && now.stateFile == name.facts.stateFile
            && now.names == name.facts.names
    }

    func hasMoved(since name: StatedName) -> Bool {
        let now = getFacts(in: name.configuration, readingTheLogin: name.facts.live != nil)
        guard now.live == name.facts.live else { return true }
        guard let named = now.names?.first else { return false }
        guard let before = name.facts.names else {
            return name.identity.email.map { !Account.sameAddress($0, named) } ?? false
        }

        return before.first.map { !Account.sameAddress($0, named) } ?? true
    }

    func look(within budget: TimeInterval = ProcessTable.budget) -> ClaudeLook {
        look(at: findConfiguration(within: budget))
    }

    func look(at found: FoundConfiguration) -> ClaudeLook {
        switch found {
        case .success(let configuration):
            return ClaudeLook(found: found, name: getShownName(in: configuration))
        case .failure(CLIStateError.liveSessionsUnreadable):
            return ClaudeLook(found: found, name: nil)
        case .failure:
            return ClaudeLook(found: found, name: getShownName(in: CLIState.getOwnConfiguration(world: system)))
        }
    }

    func lookBeforeAWrite() -> ClaudeLook {
        let found = findConfiguration()

        return ClaudeLook(found: found, name: (try? found.get()).map(getStatedName))
    }

    func createAnswering() -> (ClaudeQuestion) -> ClaudeAnswer {
        let fetching = fetchingTokenIdentity

        return { [self] question in
            switch question {
            case .name(let configuration):
                return .name(getStatedName(in: configuration))
            case .profile(let accessToken):
                return .profile(fetching(accessToken), accessToken: accessToken)
            case .sessionSlots:
                return .sessionSlots(CLIState.findCredentialServices(world: system))
            }
        }
    }
}
