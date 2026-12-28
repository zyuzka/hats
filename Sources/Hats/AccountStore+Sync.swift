import Foundation

typealias FoundConfiguration = Result<CLIConfiguration, Error>

struct LiveSync {
    let identity: LiveIdentity
    let outcome: Result<ReconcileOutcome, Error>
}

extension AccountStore {
    func findConfiguration() -> FoundConfiguration {
        FoundConfiguration { try CLIState.configurationNow(world: system) }
    }

    func findConfiguration(unlessStill used: CLIConfiguration) -> FoundConfiguration? {
        let found = findConfiguration()
        if case .success(let now) = found, now.variables == used.variables { return nil }

        return found
    }

    func getLiveIdentity(using found: FoundConfiguration, knowing known: LiveIdentity) -> LiveIdentity {
        switch found {
        case .success(let configuration):
            return getLiveIdentity(using: configuration)
        case .failure(CLIStateError.liveSessionsUnreadable):
            return known
        case .failure:
            return getLiveIdentity(using: CLIState.getOwnConfiguration(world: system))
        }
    }

    func getSync(
        using found: FoundConfiguration,
        knowing known: LiveIdentity,
        claiming claim: CredentialClaim
    ) -> LiveSync {
        let identity = getLiveIdentity(using: found, knowing: known)
        let outcome = found.flatMap { configuration in
            Result {
                try reconcileWithLiveLogin(
                    observing: identity,
                    claiming: claim,
                    using: configuration
                )
            }
        }

        return LiveSync(identity: identity, outcome: outcome)
    }
}
