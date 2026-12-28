import AppKit

final class LoginFlow {
    let store: AccountStore
    let world: LoginWatchWorld
    let reader: LoginWatchReader
    let inFlight: SignInInFlight
    private let window: SignInWindowFace
    private var model: SignInModel?
    private var afterTheSignInStops: (() -> Void)?
    var generations = WatchGeneration()

    var liveLoginMoved: (LiveIdentity) -> Void = { _ in Journal.log("login.moveIgnored") }
    var syncWithWorld: (Bool, CredentialClaim?) -> String? = { _, _ in nil }
    var lastTrouble: () -> String? = { nil }
    var signInSettled: () -> Void = { Journal.log("login.settledIgnored") }
    var sayItDidNotStart: (Error) -> Void = { HatDialogs.present($0, title: "Could not start that login") }
    var journaling: (String, [String: String]) -> Void = { Journal.log($0, $1) }

    init(
        store: AccountStore,
        world injected: LoginWatchWorld? = nil,
        window: SignInWindowFace = SignInWindow()
    ) {
        self.window = window
        let inFlight = SignInInFlight()
        self.store = store
        self.inFlight = inFlight
        let world = injected ?? .of(store: store, signIn: inFlight)
        self.world = world
        self.reader = .of(world: world)
    }

    func duty() -> LoginWatchDuty {
        let duty = LoginWatchDuty.of(
            onDuty: generations.dutyHolder,
            pollAlive: generations.pollHolder,
            loginInFlight: world.loginInFlight(),
            signInRunning: world.signInRunning()
        )
        if duty.releasesTheWatch {
            generations.standDown(generations.dutyHolder)
            Journal.log("login.staleWatchReleased", ["signInRunning": "no"])
        }
        return duty
    }

    func canStartALogin() -> Bool { !world.loginInFlight() }

    func showTheSignInWindow() {
        guard let model else { return }
        window.show(model)
    }

    func abandonTheSignIn(then resume: @escaping () -> Void) {
        guard let run = inFlight.run, run.isInFlight else { return resume() }
        afterTheSignInStops = resume
        Journal.log("signIn.abandonAsked")
        run.cancel()
    }

    func begin(_ id: String, expecting: String?) throws {
        do {
            try startAndWatch(id, expecting: expecting)
        } catch {
            closeAfterNotStarting(error)
            throw error
        }
    }

    private func startAndWatch(_ id: String, expecting: String?) throws {
        let configuration = try CLIState.configurationNow(world: store.system)
        let liveSlot = configuration.credentialService
        let pinned = configuration.source == .liveCLI
        let credentialBefore = store.liveSlotNow(inSlot: liveSlot)
        let command = try store.beginLogin(id, using: configuration)
        let identityBefore = store.getLiveIdentity(using: configuration)
        let current = try store.system.currentCopy() ?? store.system.copyForSignIn([])
        let currentCommand = command.createCopy(
            startedFrom: current.path,
            own: store.system.ownEnvironment()
        )
        try openTheSignIn(
            currentCommand,
            after: current.skipped,
            expecting: expecting
        )
        awaitCompletion(
            expecting: expecting,
            identityBefore: identityBefore,
            credentialBefore: credentialBefore,
            inSlot: liveSlot,
            pinned: pinned
        )
    }

    func openTheSignIn(
        _ command: SignInCommand,
        after skipped: [SkippedCopy],
        expecting: String?
    ) throws {
        let model = SignInModel(title: HatsCopy.signingInAs(expecting))
        model.stop = { [weak self] in self?.cancelTheSignIn() }
        window.wasClosedByAPerson = { [weak self] in self?.cancelTheSignIn() }
        try start(
            command,
            after: skipped,
            showing: model
        )
        self.model = model
        window.show(model)
    }

    func cancelTheSignIn() {
        guard let run = inFlight.run, run.isInFlight else { return window.close() }
        run.cancel()
    }

    func theSignInEnded(_ ending: SignInRun.Ending) {
        if afterTheSignInStops == nil, let model, let attempt = inFlight.attempt, let failed = attempt.run.skippedCopy {
            return replace(attempt, failed: failed, showing: model)
        }
        if ending == .signedIn { store.system.noteASignIn() }
        inFlight.finish()
        if let resume = afterTheSignInStops {
            afterTheSignInStops = nil
            window.close()
            model = nil
            return resume()
        }
        switch ending {
        case .signedIn, .cancelled:
            window.close()
            model = nil
        case .failed(let status):
            model?.trouble = HatsCopy.signInFailed(status)
        }
    }

    private func replace(
        _ attempt: SignInAttempt,
        failed: SkippedCopy,
        showing model: SignInModel
    ) {
        do {
            try startAgain(
                attempt.command,
                after: attempt.tried,
                failed: failed,
                showing: model
            )
        } catch {
            inFlight.finish()
            generations.standDown(generations.dutyHolder)
            generations.stopPolling(generations.pollHolder)
            closeAfterNotStarting(error)
            RunLoop.main.perform { [sayItDidNotStart] in sayItDidNotStart(error) }
        }
    }

    private func closeAfterNotStarting(_ error: Error) {
        window.close()
        model = nil
        journaling("signIn.notStarted", [
            "reason": error.localizedDescription,
        ])
    }
}
