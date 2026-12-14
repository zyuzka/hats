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
    private var flying: Set<Int> = []
    private var nextFlight = 0
    private var waitedOutBelow = 0
    private var closers = 0
    private var wroteWhileClosed = false
    private var firstAfterAWrite = false
    private var held: [CodexHeldSend] = []
    private var listeners: [() -> Void] = []

    var inFlight: Int { locked { flying.count } }

    var isClosed: Bool { locked { closers > 0 } }

    var heldCount: Int { locked { held.count } }

    func admit(orHold resume: @escaping () -> Void) -> CodexGatewayFlight? {
        locked {
            guard closers == 0 else {
                held.append(.again(resume))
                return nil
            }
            return takeOff()
        }
    }

    func admit(_ send: @escaping CodexAdmittedSend) {
        let go: (() -> Void)? = locked {
            guard closers == 0 else {
                held.append(.admitted(send))
                return nil
            }
            return send(takeOff())
        }
        go?()
    }

    func hush(_ writer: CodexQuietWriter, then body: @escaping (CodexHush) -> Void) {
        let wait = CodexHushWait(writer: writer, hush: CodexHush(quiet: self), body: body)
        let count: Int = locked {
            closers += 1
            wait.inFlight = flying.count
            let handOver: () -> Void = { [weak self] in
                self?.handOff.async { self?.proceed(wait, outcome: "quiet") }
            }
            let awaited = awaitedCount
            if awaited > 0 { listeners.append(handOver) } else { handOver() }
            return awaited
        }
        guard count > 0 else { return }
        handOff.asyncAfter(deadline: .now() + longestWait) { [self] in waitedOut(wait) }
    }

    func shut() -> CodexHush {
        locked { closers += 1 }
        return CodexHush(quiet: self)
    }

    func reopen(afterAWrite wrote: Bool) {
        let released: [() -> Void] = locked {
            closers -= 1
            if wrote { wroteWhileClosed = true }
            guard closers == 0 else { return [] }
            firstAfterAWrite = wroteWhileClosed
            wroteWhileClosed = false
            defer { held = [] }
            return held.map { entry in
                switch entry {
                case .again(let resume): return resume
                case .admitted(let send): return send(takeOff())
                }
            }
        }
        released.forEach { $0() }
    }

    private var awaitedCount: Int { flying.filter { $0 >= waitedOutBelow }.count }

    private func takeOff() -> CodexGatewayFlight {
        let id = nextFlight
        nextFlight += 1
        flying.insert(id)
        let first = firstAfterAWrite
        firstAfterAWrite = false
        return CodexGatewayFlight(isFirstAfterAWrite: first) { [weak self] in self?.landed(id) }
    }

    private func waitedOut(_ wait: CodexHushWait) {
        guard wait.isFirstToClaim() else { return }
        locked {
            waitedOutBelow = nextFlight
            wakeTheListeners()
        }
        report(wait, outcome: "timeout")
    }

    private func proceed(_ wait: CodexHushWait, outcome: String) {
        guard wait.isFirstToClaim() else { return }
        report(wait, outcome: outcome)
    }

    private func report(_ wait: CodexHushWait, outcome: String) {
        journaling("codexGateway.quiet", [
            "writer": wait.writer.rawValue,
            "waited": String(wait.waitedMilliseconds),
            "inFlight": String(wait.inFlight),
            "inFlightAtEnd": String(inFlight),
            "outcome": outcome,
        ])
        wait.body(wait.hush)
    }

    private func landed(_ id: Int) {
        locked {
            flying.remove(id)
            guard awaitedCount == 0 else { return }
            wakeTheListeners()
        }
    }

    private func wakeTheListeners() {
        listeners.forEach { $0() }
        listeners = []
    }

    private func locked<Result>(_ body: () -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
