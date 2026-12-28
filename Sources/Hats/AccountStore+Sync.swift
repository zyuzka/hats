import Foundation

typealias FoundConfiguration = Result<CLIConfiguration, Error>

struct LiveSync {
    let shown: ShownLogin
    let outcome: Result<ReconcileOutcome, Error>
}

extension AccountStore {
    func findConfiguration(within budget: TimeInterval = ProcessTable.budget) -> FoundConfiguration {
        FoundConfiguration { try CLIState.configurationNow(world: system, within: budget) }
    }

    func getShownLogin(using found: FoundConfiguration, knowing known: ShownLogin) -> ShownLogin {
        switch found {
        case .success(let configuration):
            return .read(getLiveIdentity(using: configuration), using: configuration)
        case .failure(CLIStateError.liveSessionsUnreadable):
            return known
        case .failure:
            let own = CLIState.getOwnConfiguration(world: system)
            return .read(getLiveIdentity(using: own), using: own)
        }
    }

    func getSync(
        using found: FoundConfiguration,
        knowing known: ShownLogin,
        claiming claim: CredentialClaim,
        activating: Bool
    ) -> LiveSync {
        let shown = getShownLogin(using: found, knowing: known)
        let outcome = found.flatMap { configuration in
            Result {
                try reconcileWithLiveLogin(
                    observing: shown.identity,
                    claiming: claim,
                    using: configuration,
                    activating: activating
                )
            }
        }

        return LiveSync(shown: shown, outcome: outcome)
    }
}
