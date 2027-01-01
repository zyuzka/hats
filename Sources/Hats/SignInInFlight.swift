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
    private let processFile: URL?
    private var earlier: SignInProcess?

    init(processFile: URL?) {
        self.processFile = processFile
        earlier = processFile.flatMap(SignInProcess.findSaved)
    }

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
        forgetTheSaved()
    }

    private func forgetTheSaved() {
        guard let processFile else { return }
        SignInProcess.forget(in: processFile)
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
        guard let processFile else { return }
        SignInProcess.find(attempt.run.processID)?.save(to: processFile)
    }

    func finish() {
        lock.lock()
        defer { lock.unlock() }
        guard !isOver else { return }
        isOver = true
        forgetTheSaved()
    }
}
