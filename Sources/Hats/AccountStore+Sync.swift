import Foundation

typealias FoundConfiguration = Result<CLIConfiguration, Error>

struct LiveSync {
    let shown: ShownLogin
    let outcome: Result<ReconcileOutcome, Error>

    var hasStoredTheLiveLogin: Bool { (try? outcome.get())?.hasObservedTheLiveLogin ?? false }

    var hasFailed: Bool { (try? outcome.get()) == nil }

    var loginOfAnotherOwner: LoginOfAnotherOwner? {
        guard case .failure(let error) = outcome else { return nil }

        return error.loginOfAnotherOwner
    }

    var isLeftUnclaimed: Bool { (try? outcome.get()) == .credentialUnclaimed }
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
        activating: Bool,
        in operation: LoginOperation
    ) -> LiveSync {
        defer { end(operation) }
        let shown = getShownLogin(from: look, knowing: known)
        let outcome = look.found.flatMap { configuration in
            Result {
                guard let name = look.name else { throw SwitchError.identityUnknown }
                operation.take(.name(name))

                return try within(operation) {
                    try reconcileWithLiveLogin(
                        claiming: claim,
                        using: configuration,
                        activating: activating
                    )
                }
            }
        }

        return LiveSync(shown: shown, outcome: outcome)
    }
}
