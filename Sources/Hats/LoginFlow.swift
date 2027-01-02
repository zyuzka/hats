import AppKit

final class LoginFlow {
    let store: AccountStore
    let world: LoginWatchWorld
    let reader: LoginWatchReader
    let inFlight: SignInInFlight
    private let window: SignInWindowFace
    private var model: SignInModel?
    private var afterTheSignInStops: (() -> Void)?
    private var afterTheEarlierStops: (() -> Void)?
    var generations = WatchGeneration()
    private var replacements = 0
    private var replacementInHand: Int?
    var isStarting = false

    var isReplacing: Bool { replacementInHand != nil }

    var syncWithWorld: SignInSync = { $3(nil) }
    var configurationLeft: SignInLeaving = { _, done in
        Journal.log("login.leftIgnored")
        done()
    }
    var lastTrouble: () -> String? = { nil }
    var askAboutTheOwner: OwnerQuestion = { _, answer in
        Journal.log("login.ownerQuestionIgnored")
        answer(false)
    }
    var signInSettled: () -> Void = { Journal.log("login.settledIgnored") }
    var sayItDidNotStart: (Error) -> Void = { HatDialogs.present($0, title: "Could not start that login") }
    var journaling: (String, [String: String]) -> Void = { Journal.log($0, $1) }

    init(
        store: AccountStore,
        world injected: LoginWatchWorld? = nil,
        window: SignInWindowFace = SignInWindow(),
        processFile: URL?
    ) {
        self.window = window
        let inFlight = SignInInFlight(processFile: processFile)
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

    func canStartALogin() -> Bool { !isStarting && !world.loginInFlight() }

    var question: SignInInFlightQuestion {
        !isStarting && inFlight.isOfAnEarlierLaunch ? .ofAnEarlierLaunch : .of(isPreparing: isStarting)
    }

    func showTheSignInWindow() {
        guard let model else { return }
        window.show(model)
    }

    func abandonTheSignIn(then resume: @escaping () -> Void) {
        if isStarting {
            afterTheSignInStops = resume
            Journal.log("signIn.abandonAsked")
            return
        }
        guard isReplacing || inFlight.run?.isInFlight == true else { return stopTheEarlier(then: resume) }
        afterTheSignInStops = resume
        Journal.log("signIn.abandonAsked")
        cancelTheSignIn()
    }

    private func stopTheEarlier(then resume: @escaping () -> Void) {
        guard inFlight.isOfAnEarlierLaunch else { return resume() }
        let isBeingStopped = afterTheEarlierStops != nil
        afterTheEarlierStops = resume
        guard !isBeingStopped else { return }
        inFlight.stopTheEarlier { [self] result in
            let resume = afterTheEarlierStops
            afterTheEarlierStops = nil
            RunLoop.main.perform { [sayItDidNotStart] in
                if case .failure(let error) = result { return sayItDidNotStart(error) }
                resume?()
            }
        }
    }

    var isAbandoned: Bool { isStarting && afterTheSignInStops != nil }

    func resumeAfterTheAbandoned() {
        guard let resume = afterTheSignInStops else { return }
        afterTheSignInStops = nil
        RunLoop.main.perform(resume)
    }

    func cancelTheSignIn() {
        if isReplacing {
            replacementInHand = nil
            return settle(.cancelled)
        }
        guard let run = inFlight.run, run.isInFlight else { return window.close() }
        run.cancel()
    }

    func theSignInEnded(_ ending: SignInRun.Ending) {
        if afterTheSignInStops == nil, let model, let attempt = inFlight.attempt, let failed = attempt.run.skippedCopy {
            return replace(attempt, failed: failed, showing: model)
        }
        settle(ending)
    }

    private func settle(_ ending: SignInRun.Ending) {
        if ending == .signedIn { store.turns.tell { [store] in store.system.noteASignIn() } }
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
        replacements += 1
        let replacement = replacements
        replacementInHand = replacement
        store.turns.take { [self] end in
            let start = SignInStart(
                command: attempt.command,
                tried: attempt.tried,
                model: model,
                mustStillHold: attempt.mustStillHold,
                isWanted: { [weak self] in self?.replacementInHand == replacement },
                done: { [weak self] in
                    self?.goOn(after: $0, replacement: replacement)
                    end()
                }
            )
            startAgain(start, failed: failed)
        }
    }

    private func goOn(after result: Result<Void, Error>, replacement: Int) {
        guard replacementInHand == replacement else { return }
        replacementInHand = nil
        guard case .failure(let error) = result else { return }
        inFlight.finish()
        generations.standDown(generations.dutyHolder)
        generations.stopPolling(generations.pollHolder)
        closeAfterNotStarting(error)
        RunLoop.main.perform { [sayItDidNotStart] in sayItDidNotStart(error) }
    }

    func setShown(_ model: SignInModel) {
        self.model = model
        window.show(model)
    }

    func listenToTheWindow() { window.wasClosedByAPerson = { [weak self] in self?.cancelTheSignIn() } }

    func closeAfterNotStarting(_ error: Error) {
        window.close()
        model = nil
        journaling("signIn.notStarted", [
            "reason": error.localizedDescription,
        ])
    }
}
