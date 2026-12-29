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

    func getShownLogin(from look: ClaudeLook, knowing known: ShownLogin) -> ShownLogin {
        look.name.map { .read($0.identity, using: $0.configuration) } ?? known
    }

    func getSync(
        from look: ClaudeLook,
        knowing known: ShownLogin,
        claiming claim: CredentialClaim,
        activating: Bool
    ) -> LiveSync {
        let shown = getShownLogin(from: look, knowing: known)
        let outcome = look.found.flatMap { configuration in
            Result {
                if case .account = shown.identity, look.name?.facts.live == .unreadable {
                    try requireReadableIndex()
                    lastLiveRead = nil
                    return ReconcileOutcome.liveSlotUnreadable
                }

                return try reconcileWithLiveLogin(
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
