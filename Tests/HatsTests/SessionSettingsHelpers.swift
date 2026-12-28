import Foundation
@testable import Hats

extension CLI {
    static func findStatus(from copies: ClaudeCopies) -> Status? { findStatus(from: copies, using: nil) }
}

extension AccountStore {
    @discardableResult
    func reconcileWithLiveLogin(
        observing identity: LiveIdentity,
        claiming claim: CredentialClaim
    ) throws -> ReconcileOutcome {
        try reconcileWithLiveLogin(observing: identity, claiming: claim, using: nil)
    }

    func beginLogin(_ id: String) throws -> SignInCommand {
        try beginLogin(id, using: CLIState.configurationNow(world: system))
    }

    func parkTheLiveLoginBeforeSigningIn(_ target: Account) throws {
        try parkTheLiveLoginBeforeSigningIn(target, using: CLIState.configurationNow(world: system))
    }
}
