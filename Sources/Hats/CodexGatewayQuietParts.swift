import Foundation

enum CodexQuietWriter: String {
    case wear
    case renew
    case relogin
}

final class CodexGatewayFlight: @unchecked Sendable {
    let isFirstAfterAWrite: Bool
    private let lock = NSLock()
    private var hasLandedFlag = false
    private let onLanding: () -> Void

    init(isFirstAfterAWrite: Bool, onLanding: @escaping () -> Void) {
        self.isFirstAfterAWrite = isFirstAfterAWrite
        self.onLanding = onLanding
    }

    var hasLanded: Bool {
        lock.lock()
        defer { lock.unlock() }
        return hasLandedFlag
    }

    func land() {
        _ = isFirstToLand()
    }

    func isFirstToLand() -> Bool {
        lock.lock()
        let isFirst = !hasLandedFlag
        hasLandedFlag = true
        lock.unlock()
        if isFirst { onLanding() }

        return isFirst
    }
}

final class CodexHush: @unchecked Sendable {
    private let quiet: CodexGatewayQuiet
    private let lock = NSLock()
    private var isSettled = false

    init(quiet: CodexGatewayQuiet) { self.quiet = quiet }

    func noteTheWrite() {
        guard isFirstToSettle() else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + quiet.afterTheWrite) { [quiet] in
            quiet.reopen(afterAWrite: true)
        }
    }

    func settle() {
        guard isFirstToSettle() else { return }
        quiet.reopen(afterAWrite: false)
    }

    private func isFirstToSettle() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isSettled else { return false }
        isSettled = true

        return true
    }
}

final class CodexHushWait: @unchecked Sendable {
    let writer: CodexQuietWriter
    let hush: CodexHush
    let body: (CodexHush) -> Void
    var inFlight = 0
    private let started = DispatchTime.now()
    private let lock = NSLock()
    private var isClaimed = false

    init(writer: CodexQuietWriter, hush: CodexHush, body: @escaping (CodexHush) -> Void) {
        self.writer = writer
        self.hush = hush
        self.body = body
    }

    var waitedMilliseconds: UInt64 { (DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000 }

    func isFirstToClaim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isClaimed else { return false }
        isClaimed = true

        return true
    }
}

final class CodexQuietDoor: @unchecked Sendable {
    private let lock = NSLock()
    private var serving: CodexGatewayQuiet?

    var quiet: CodexGatewayQuiet? {
        lock.lock()
        defer { lock.unlock() }
        return serving
    }

    func serve(_ quiet: CodexGatewayQuiet) {
        lock.lock()
        defer { lock.unlock() }
        serving = quiet
    }

    func retire(_ quiet: CodexGatewayQuiet) {
        lock.lock()
        defer { lock.unlock() }
        if serving === quiet { serving = nil }
    }
}

final class CodexGatewayProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var last = DispatchTime.now()

    var secondsSinceTheLast: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return TimeInterval(DispatchTime.now().uptimeNanoseconds - last.uptimeNanoseconds) / 1_000_000_000
    }

    func note() {
        lock.lock()
        defer { lock.unlock() }
        last = DispatchTime.now()
    }
}
