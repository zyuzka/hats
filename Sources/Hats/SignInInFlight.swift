import Foundation

struct SignInAttempt {
    let run: SignInRun
    let command: SignInCommand
    let tried: [SkippedCopy]
    let mustStillHold: () throws -> Void
}

final class SignInInFlight {
    private let lock = NSLock()
    private var held: SignInAttempt?
    private var isOver = true
    private var earlier: SignInProcess?

    init(after earlier: SignInProcess?) { self.earlier = earlier }

    var attempt: SignInAttempt? {
        lock.lock()
        defer { lock.unlock() }

        return held
    }

    var run: SignInRun? { attempt?.run }

    var isInFlight: Bool {
        lock.lock()
        defer { lock.unlock() }

        return !isOver || isTheEarlierAwaited()
    }

    var isOfAnEarlierLaunch: Bool {
        lock.lock()
        defer { lock.unlock() }

        return isOver && isTheEarlierAwaited()
    }

    private func isTheEarlierAwaited() -> Bool {
        guard let process = earlier else { return false }
        guard !process.isStillAwaited() else { return true }
        forgetTheEarlier()

        return false
    }

    private func forgetTheEarlier() {
        earlier = nil
        SignInProcess.forget()
    }

    func stopTheEarlier() {
        lock.lock()
        defer { lock.unlock() }
        guard let process = earlier else { return }
        Journal.log("signIn.earlierStopped", ["isStopped": String(process.hasBeenStopped())])
        forgetTheEarlier()
    }

    func begin(_ attempt: SignInAttempt) {
        lock.lock()
        defer { lock.unlock() }
        held = attempt
        isOver = false
        forgetTheEarlier()
        SignInProcess.find(attempt.run.processID)?.save()
    }

    func finish() {
        lock.lock()
        defer { lock.unlock() }
        guard !isOver else { return }
        isOver = true
        SignInProcess.forget()
    }
}
