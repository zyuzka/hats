import Foundation

final class SeenSessions {
    typealias Use = ([Session]?) -> Void

    private let queue = DispatchQueue(label: "hats.seen-sessions", qos: .userInitiated)
    private let read: () -> [Session]?
    private let window: Duration
    private var waiting: [Use] = []
    private var drawing: (() -> Void)?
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

    var fresh: [Session]?? {
        guard let lookedAt, lookedAt.duration(to: .now) < window else { return nil }

        return latest
    }

    func lookAgainWhenOld(then use: @escaping () -> Void) {
        if isLooking {
            drawing = use
            return
        }
        guard fresh == nil else { return }
        drawing = use
        look { _ in return }
    }

    private func land(_ seen: [Session]?) {
        isLooking = false
        lookedAt = .now
        latest = .some(seen)
        let (landed, draw) = (waiting, drawing)
        waiting = []
        drawing = nil
        landed.forEach { $0(seen) }
        draw?()
    }
}
