import Foundation

enum ClaudeQuestion: Error, Equatable {
    case name(CLIConfiguration)
    case profile(accessToken: String)
    case sessionSlots
    case renewal(CLIConfiguration, within: TimeInterval)
}

enum ClaudeAnswer {
    case name(StatedName)
    case profile(ProfileFetch, accessToken: String)
    case sessionSlots([String]?)
    case renewal(RenewalWait)
}

struct ClaudeLook {
    let found: FoundConfiguration
    let name: StatedName?
}

extension AccountStore {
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
            case .renewal(let configuration, let limit):
                return .renewal(ClaudeRefreshLock(of: configuration).waitForTheEnd(within: limit))
            }
        }
    }
}
