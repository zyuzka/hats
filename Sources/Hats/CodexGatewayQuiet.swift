import Foundation

final class CodexGatewayQuiet: @unchecked Sendable {
    static let longestWaitByDefault: TimeInterval = 90
    static let afterTheWriteByDefault: TimeInterval = 2
    static let unreadGraceByDefault: TimeInterval = 10

    var longestWait = longestWaitByDefault
    var afterTheWrite = afterTheWriteByDefault
    var journaling: (String, [String: String]) -> Void = { Journal.log($0, $1) }

    private let lock = NSLock()
    private let handOff = DispatchQueue(label: "hats.codex-gateway-quiet", qos: .utility)
    private var flying = 0
    private var closers = 0
    private var wroteWhileClosed = false
    private var firstAfterAWrite = false
    private var held: [() -> Void] = []
    private var listeners: [() -> Void] = []

    var inFlight: Int { locked { flying } }

    var isClosed: Bool { locked { closers > 0 } }

    var heldCount: Int { locked { held.count } }

    func admit(orHold resume: @escaping () -> Void) -> CodexGatewayFlight? {
        locked {
            guard closers == 0 else {
                held.append(resume)
                return nil
            }
            flying += 1
            let first = firstAfterAWrite
            firstAfterAWrite = false
            return CodexGatewayFlight(isFirstAfterAWrite: first) { [weak self] in self?.landed() }
        }
    }

    func hush(_ writer: CodexQuietWriter, then body: @escaping (CodexHush) -> Void) {
        let wait = CodexHushWait(writer: writer, hush: CodexHush(quiet: self), body: body)
        let count: Int = locked {
            closers += 1
            wait.inFlight = flying
            let handOver: () -> Void = { [weak self] in
                self?.handOff.async { self?.proceed(wait, outcome: "quiet") }
            }
            if flying > 0 { listeners.append(handOver) } else { handOver() }
            return flying
        }
        guard count > 0 else { return }
        handOff.asyncAfter(deadline: .now() + longestWait) { [self] in proceed(wait, outcome: "timeout") }
    }

    func reopen(afterAWrite wrote: Bool) {
        let released: [() -> Void] = locked {
            closers -= 1
            if wrote { wroteWhileClosed = true }
            guard closers == 0 else { return [] }
            firstAfterAWrite = wroteWhileClosed
            wroteWhileClosed = false
            defer { held = [] }
            return held
        }
        released.forEach { $0() }
    }

    private func proceed(_ wait: CodexHushWait, outcome: String) {
        guard wait.isFirstToClaim() else { return }
        journaling("codexGateway.quiet", [
            "writer": wait.writer.rawValue,
            "waited": String(wait.waitedMilliseconds),
            "inFlight": String(wait.inFlight),
            "inFlightAtEnd": String(inFlight),
            "outcome": outcome,
        ])
        wait.body(wait.hush)
    }

    private func landed() {
        locked {
            flying -= 1
            guard flying == 0 else { return }
            listeners.forEach { $0() }
            listeners = []
        }
    }

    private func locked<Result>(_ body: () -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
