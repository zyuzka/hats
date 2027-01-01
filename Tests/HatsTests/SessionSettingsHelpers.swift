import Foundation
import XCTest
@testable import Hats

extension CLI {
    static func findStatus(from copies: ClaudeCopies) -> Status? {
        findStatus(from: copies, using: CLIState.getOwnConfiguration(world: .real))
    }
}

extension AccountStore {
    func findConfigurationOfHats() -> CLIConfiguration { CLIState.getOwnConfiguration(world: system) }

    @discardableResult
    func atOnce<Value>(agreeingTo consent: LoginConsent? = nil, _ body: () throws -> Value) throws -> Value {
        let operation = createOperation { return }
        operation.consent = consent
        defer { end(operation) }
        let answering = createAnswering()
        while true {
            do {
                return try within(operation, body)
            } catch let question as ClaudeQuestion {
                guard operation.canAsk(question) else { throw SwitchError.liveChangedDuringTheCheck }
                operation.take(answering(question))
            }
        }
    }

    @discardableResult
    func reconcileWithLiveLogin(
        observing identity: LiveIdentity,
        claiming claim: CredentialClaim,
        using configuration: CLIConfiguration,
        activating: Bool
    ) throws -> ReconcileOutcome {
        let operation = createOperation { return }
        defer { end(operation) }
        let facts = getFacts(in: configuration, readingTheLogin: true)
        operation.take(.name(StatedName(configuration: configuration, identity: identity, facts: facts)))

        return try within(operation) {
            try reconcileWithLiveLogin(
                claiming: claim,
                using: configuration,
                activating: activating
            )
        }
    }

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
        let configuration = try findConfiguration().get()

        return try atOnce {
            try hasSwitched(
                to: id,
                insteadOf: worn,
                meters: meters,
                targetMeters: targetMeters,
                using: configuration
            )
        }
    }

    func hasSwitched(
        to id: String,
        over expected: String?,
        meters: MeterReading,
        targetMeters: MeterReading
    ) throws -> Bool {
        try hasSwitchedAtOnce(
            to: id,
            over: expected,
            meters: meters,
            targetMeters: targetMeters,
            using: findConfiguration().get()
        )
    }

    func hasSwitchedAtOnce(
        to id: String,
        over expected: String?,
        meters: MeterReading,
        targetMeters: MeterReading,
        using configuration: CLIConfiguration
    ) throws -> Bool {
        try atOnce {
            try hasSwitched(
                to: id,
                over: expected,
                meters: meters,
                targetMeters: targetMeters,
                using: configuration
            )
        }
    }

    func liveEmail() -> String? {
        (try? findConfiguration().get()).flatMap { getLiveIdentity(using: $0).email }
    }

    func capture(into id: String) throws {
        let configuration = try findConfiguration().get()
        try atOnce { try capture(into: id, using: configuration) }
    }

    func canStoreTheLiveLogin(for email: String) throws -> Bool {
        try canStoreTheLiveLogin(for: email, using: findConfiguration().get())
    }

    func canStoreTheLiveLogin(for email: String, using configuration: CLIConfiguration) throws -> Bool {
        try atOnce { try canStoreTheLiveLogin(for: email, in: getComparedLogins(using: configuration)) }
    }

    func beginLogin(_ id: String) throws -> SignInCommand {
        let configuration = try findConfiguration().get()
        let copy = try system.copyForSignIn([])

        return try atOnce {
            try beginLogin(
                id,
                from: copy,
                using: configuration
            )
        }
    }

    func parkTheLiveLoginBeforeSigningIn(_ target: Account) throws {
        let configuration = try findConfiguration().get()
        try atOnce { try parkTheLiveLoginBeforeSigningIn(target, using: configuration) }
    }

    func getShownLogin(using found: FoundConfiguration, knowing known: ShownLogin) -> ShownLogin {
        getShownLogin(from: look(at: found), knowing: known)
    }

    func getSync(
        using found: FoundConfiguration,
        knowing known: ShownLogin,
        claiming claim: CredentialClaim,
        activating: Bool
    ) -> LiveSync {
        getSync(
            from: look(at: found),
            knowing: known,
            claiming: claim,
            activating: activating,
            in: createOperation { return }
        )
    }
}

func runTheMainLoop(until isDone: () -> Bool, for seconds: TimeInterval = 20) {
    let deadline = Date().addingTimeInterval(seconds)
    while !isDone(), Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    XCTAssertTrue(isDone(), "the answer never came to the main thread")
}

extension ShownLoginDesk {
    func syncWithTheCurrentConfiguration(reportingErrors: Bool) {
        var isDone = false
        syncWithTheCurrentConfiguration(reportingErrors: reportingErrors) { _ in isDone = true }
        runTheMainLoop(until: { isDone })
    }

    func readAgain() {
        var isDone = false
        readAgain { isDone = true }
        runTheMainLoop(until: { isDone })
    }

    @discardableResult
    func getResultOfPuttingOn(
        _ hat: String,
        reportingErrors: Bool,
        switching: @escaping ClaudeSwitching,
        settling: @escaping (Result<Bool, Error>) -> Void,
        refusing: @escaping (Error) -> Void
    ) -> Result<Bool, Error> {
        var answer: Result<Bool, Error>?
        XCTAssertTrue(hasStartedPuttingOn(HatToPutOn(
            hat: hat,
            isByHand: true,
            reportingErrors: reportingErrors,
            requireStillWanted: {},
            switching: switching,
            settling: settling,
            refusing: refusing,
            done: { answer = $0 }
        )))
        runTheMainLoop(until: { answer != nil })

        return answer ?? .failure(SwitchError.identityUnknown)
    }
}

extension LoginFlow {
    func begin(_ id: String, expecting: String?) throws {
        var answer: Result<Void, Error>?
        begin(id, expecting: expecting) { answer = $0 }
        runTheMainLoop(until: { answer != nil })
        try answer?.get()
    }

    func openTheSignIn(
        _ command: SignInCommand,
        after skipped: [SkippedCopy],
        expecting: String?
    ) throws {
        var answer: Result<Void, Error>?
        openTheSignIn(
            command,
            after: skipped,
            expecting: expecting,
            requiring: {}
        ) { answer = $0 }
        runTheMainLoop(until: { answer != nil })
        try answer?.get()
    }
}
