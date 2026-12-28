import Foundation
@testable import Hats

extension CLI {
    static func findStatus(from copies: ClaudeCopies) -> Status? {
        findStatus(from: copies, using: CLIState.getOwnConfiguration(world: .real))
    }
}

extension AccountStore {
    func findConfigurationOfHats() -> CLIConfiguration { CLIState.getOwnConfiguration(world: system) }

    @discardableResult
    func reconcileWithLiveLogin(
        observing identity: LiveIdentity,
        claiming claim: CredentialClaim
    ) throws -> ReconcileOutcome {
        try reconcileWithLiveLogin(
            observing: identity,
            claiming: claim,
            using: findConfiguration().get(),
            activating: true
        )
    }

    func hasSwitched(
        to id: String,
        insteadOf worn: String,
        meters: MeterReading,
        targetMeters: MeterReading
    ) throws -> Bool {
        try hasSwitched(
            to: id,
            insteadOf: worn,
            meters: meters,
            targetMeters: targetMeters,
            using: findConfiguration().get()
        )
    }

    func hasSwitched(
        to id: String,
        over expected: String?,
        meters: MeterReading,
        targetMeters: MeterReading
    ) throws -> Bool {
        try hasSwitched(
            to: id,
            over: expected,
            meters: meters,
            targetMeters: targetMeters,
            using: findConfiguration().get()
        )
    }

    func liveEmail() -> String? {
        (try? findConfiguration().get()).flatMap { getLiveIdentity(using: $0).email }
    }

    func capture(into id: String) throws {
        try capture(into: id, using: findConfiguration().get())
    }

    func canStoreTheLiveLogin(for email: String) throws -> Bool {
        try canStoreTheLiveLogin(for: email, using: findConfiguration().get())
    }

    func beginLogin(_ id: String) throws -> SignInCommand {
        try beginLogin(id, using: findConfiguration().get())
    }

    func parkTheLiveLoginBeforeSigningIn(_ target: Account) throws {
        try parkTheLiveLoginBeforeSigningIn(target, using: findConfiguration().get())
    }
}
