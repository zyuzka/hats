import Foundation

typealias SignInSync = (
    _ reportingErrors: Bool,
    _ getClaimNow: @escaping () -> CredentialClaim?,
    _ configuration: CLIConfiguration,
    _ done: @escaping (_ reconciled: String?) -> Void
) -> Void

typealias SignInLeaving = (_ configuration: CLIConfiguration, _ done: @escaping () -> Void) -> Void

struct WatchDutyControl {
    let isOnDuty: (Int) -> Bool
    let isTheCurrent: (Int) -> Bool
    let standDown: (Int) -> Void
    let stopPolling: (Int) -> Void
}

final class LoginWatchRun {
    let generation: Int
    let expecting: String?
    let hat: String

    private let reader: LoginWatchReader
    let world: LoginWatchWorld
    let duty: WatchDutyControl
    private let watch: LoginWatch
    private let deadline: Date
    let configuration: CLIConfiguration
    private let credentialBefore: LiveSlotNow

    var observedTheLogin = false
    var windowClosedAt: Date?
    private var sawTheSignInRunning = false

    var syncWithWorld: SignInSync = { $3(nil) }
    var configurationLeft: SignInLeaving = { _, done in
        Journal.log("login.leftIgnored")
        done()
    }
    var lastTrouble: () -> String? = { nil }
    var closeTheLoginWindow: () -> Void = { Journal.log("login.closeIgnored") }
    var journaling: (String, [String: String]) -> Void = { Journal.log($0, $1) }
    var renewalSeen: (LoginWatchReading) -> Void = { _ in Journal.log("login.renewalIgnored") }
    var signInSettled: () -> Void = { Journal.log("login.settledIgnored") }

    init(
        reader: LoginWatchReader,
        world: LoginWatchWorld,
        duty: WatchDutyControl,
        generation: Int,
        watch: LoginWatch,
        deadline: Date,
        expecting: String?,
        hat: String,
        using configuration: CLIConfiguration,
        credentialBefore: LiveSlotNow
    ) {
        self.reader = reader
        self.world = world
        self.duty = duty
        self.generation = generation
        self.watch = watch
        self.deadline = deadline
        self.expecting = expecting
        self.hat = hat
        self.configuration = configuration
        self.credentialBefore = credentialBefore
    }

    func start() { schedule() }

    private func isStillOurs() -> Bool {
        guard duty.isOnDuty(generation) else {
            journaling("login.watchSuperseded", expectedLogin)
            return false
        }
        return true
    }

    private func schedule() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [self] in tick() }
    }

    private func tick() {
        guard isStillOurs() else { return }
        reader.read(using: configuration) { [self] reading in
            guard isStillOurs() else { return }
            apply(reading)
        }
    }

    private func apply(_ reading: LoginWatchReading) {
        let credentialMoved = LiveSlotNow.hasChanged(from: credentialBefore, to: reading.slot)
        let completed = watch.hasCompleted(identityNow: reading.identity, credentialMoved: credentialMoved)
        if credentialMoved || credentialBefore == .unreadable, !completed { renewalSeen(reading) }

        guard !observedTheLogin, completed || windowClosedAt != nil else {
            return goOn(after: reading, completed: completed)
        }
        let claim = CredentialClaim(
            observed: reading.identity,
            slot: reading.slot,
            completed: completed,
            credentialMoved: credentialMoved
        )
        syncWithWorld(
            false,
            { [self] in duty.isOnDuty(generation) ? claim : nil },
            configuration
        ) { [self] reconciled in
            guard completed, let reconciled, watch.hasSettled(onReconciled: reconciled) else {
                return goOn(after: reading, completed: completed)
            }
            observedTheLogin = true
            configurationLeft(configuration) { [self] in
                signInSettled()
                goOn(after: reading, completed: completed)
            }
        }
    }

    private func goOn(after reading: LoginWatchReading, completed: Bool) {
        guard isStillOurs() else { return }
        if windowClosedAt == nil, hasTheLoginWindowClosed(reading, completed: completed) {
            windowClosedAt = Date()
        }

        let expired = WatchExpiry.hasExpired(now: Date(), deadline: deadline, windowClosedAt: windowClosedAt)

        guard !(observedTheLogin && windowClosedAt != nil), !expired else {
            finish()
            return
        }
        schedule()
    }

    private func hasTheLoginWindowClosed(_ reading: LoginWatchReading, completed: Bool) -> Bool {
        if reading.isDone {
            closeTheLoginWindow()
            return true
        }
        if reading.signInRunning == true { sawTheSignInRunning = true }
        guard LoginWatchDuty.hasTheSignInDiedWithoutFinishing(
            seenRunning: sawTheSignInRunning,
            loginInFlight: reading.loginInFlight
        ) else { return false }
        Journal.log("login.signInGone", ["completed": String(completed)])
        return true
    }
}
