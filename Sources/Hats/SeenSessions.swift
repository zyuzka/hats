import Foundation

final class SeenSessions {
    typealias Use = ([Session]?) -> Void

    private let queue = DispatchQueue(label: "hats.seen-sessions", qos: .userInitiated)
    private let read: () -> [Session]?
    private let window: Duration
    private var waiting: [Use] = []
    private var isLooking = false
    private var lookedAt: ContinuousClock.Instant?
    private(set) var latest: [Session]??

    init(
        window: Duration = RecentSessions.window,
        read: @escaping () -> [Session]? = { SessionDiscovery.everySessionSeenRecently() }
    ) {
        self.window = window
        self.read = read
    }

    func look(then use: @escaping Use) {
        waiting.append(use)
        guard !isLooking else { return }
        isLooking = true
        queue.async { [read] in
            let seen = read()
            DispatchQueue.main.async { [self] in land(seen) }
        }
    }

    func lookAgainWhenOld(then use: @escaping () -> Void) {
        if isLooking { return }
        if let lookedAt, lookedAt.duration(to: .now) < window { return }
        look { _ in use() }
    }

    private func land(_ seen: [Session]?) {
        isLooking = false
        lookedAt = .now
        latest = .some(seen)
        let landed = waiting
        waiting = []
        landed.forEach { $0(seen) }
    }
}
