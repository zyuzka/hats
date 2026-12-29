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

    var attempt: SignInAttempt? {
        lock.lock()
        defer { lock.unlock() }

        return held
    }

    var run: SignInRun? { attempt?.run }

    var isInFlight: Bool {
        lock.lock()
        defer { lock.unlock() }

        return !isOver
    }

    func begin(_ attempt: SignInAttempt) {
        lock.lock()
        defer { lock.unlock() }
        held = attempt
        isOver = false
    }

    func finish() {
        lock.lock()
        defer { lock.unlock() }
        isOver = true
    }
}
