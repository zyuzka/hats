import Foundation

struct SignInAttempt {
    let run: SignInRun
    let command: SignInCommand
    let tried: [SkippedCopy]
    let mustStillHold: () throws -> Void
}

struct EarlierSignInStillRunning: LocalizedError {
    let pid: Int32

    var errorDescription: String? { HatsCopy.earlierSignInStillRunning(pid) }
}

final class SignInInFlight {
    private let lock = NSLock()
    private var held: SignInAttempt?
    private var isOver = true
    private let processFile: URL?
    private var earlier: SignInProcess?
    private var hasStoppedTheOverdue = false
    var longestStop: TimeInterval = 5
    var now: () -> Date = { Date() }
    var waiting: (Date, @escaping () -> Void) -> Void = { end, check in
        let left = max(0, end.timeIntervalSinceNow)
        DispatchQueue.global(qos: .utility).asyncAfter(wallDeadline: .now() + left, execute: check)
    }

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
        guard process.isRunning else {
            forgetTheEarlier()
            return false
        }
        stopIfOverdue(process)

        return true
    }

    private func stopIfOverdue(_ process: SignInProcess) {
        guard !hasStoppedTheOverdue, process.isOverdue(at: now()) else { return }
        hasStoppedTheOverdue = true
        Journal.log("signIn.earlierTimedOut")
        process.stop()
    }

    func endTheEarlierInTime() {
        lock.lock()
        let end = earlier?.longestEnd
        lock.unlock()
        guard let end else { return }
        waiting(end) { [weak self] in _ = self?.isOfAnEarlierLaunch }
    }

    private func forgetTheEarlier() {
        earlier = nil
        forgetTheSaved()
    }

    private func forgetTheSaved() {
        guard let processFile else { return }
        SignInProcess.forget(in: processFile)
    }

    func stopTheEarlier(then done: @escaping (Result<Void, Error>) -> Void) {
        lock.lock()
        let process = earlier
        lock.unlock()
        guard let process else { return done(.success(())) }
        DispatchQueue.global(qos: .userInitiated).async { [longestStop] in
            process.stop()
            let hasEnded = process.hasEnded(within: longestStop)
            Journal.log("signIn.earlierStopped", ["hasEnded": String(hasEnded)])
            DispatchQueue.main.async {
                done(hasEnded ? .success(()) : .failure(EarlierSignInStillRunning(pid: process.pid)))
            }
        }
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
