import Foundation

struct HandWornHat: Codable, Equatable {
    struct Thresholds: Codable, Equatable {
        let session: Int?
        let weekly: Int?
    }

    static let waitsForTheFirstAnswer: TimeInterval = 15 * 60

    let hat: String
    let putOnAt: Date
    let limits: [KeptLimit]
    let awaited: Thresholds?

    static func putOn(
        _ hat: String,
        reading: UsageReading?,
        policy: AutoSwitchPolicy,
        at now: Date
    ) -> HandWornHat {
        let thresholds = Thresholds(
            session: policy.sessionThresholdPercent,
            weekly: policy.weeklyThresholdPercent
        )

        return HandWornHat(
            hat: hat,
            putOnAt: now,
            limits: reading.map { thresholds.findCrossed(in: $0, at: now) } ?? [],
            awaited: thresholds
        )
    }

    func settled(in world: AutoSwitchWorld, at now: Date) -> HandWornHat? {
        if let wearing = world.wearing, wearing != hat { return nil }
        let isWaiting = awaited != nil && isStillWaiting(at: now)
        let reading = world.readings[hat]
        guard isWaiting, let awaited else {
            return with(limits.compactMap { $0.settled(by: reading, at: now) }, awaiting: nil)
        }
        guard let reading, isAfterTheClick(world.roomSeenAt[hat]) else {
            return with(limits.compactMap { $0.settled(by: nil, at: now) }, awaiting: awaited)
        }
        let added = awaited.findCrossed(in: reading, at: now).filter { first in
            !first.wasFull && !limits.contains { $0.limit == first.limit }
        }

        return with(limits.compactMap { $0.settled(by: reading, at: now) } + added, awaiting: nil)
    }

    func getWhatTheSwitchMaySee(of reading: UsageReading, seenAt: Date?, at now: Date) -> UsageReading {
        guard awaited == nil || isAfterTheClick(seenAt) else { return UsageReading(session: nil, weekly: nil) }
        let kept = limits.filter { $0.settled(by: reading, at: now) != nil }.map(\.limit)

        return UsageReading(
            session: kept.contains(.session) ? nil : reading.session,
            weekly: kept.contains(.weekly) ? nil : reading.weekly
        )
    }

    private func isAfterTheClick(_ seenAt: Date?) -> Bool { seenAt.map { $0 > putOnAt } ?? false }

    private func isStillWaiting(at now: Date) -> Bool {
        (0...Self.waitsForTheFirstAnswer).contains(now.timeIntervalSince(putOnAt))
    }

    private func with(_ limits: [KeptLimit], awaiting awaited: Thresholds?) -> HandWornHat? {
        guard !limits.isEmpty || awaited != nil else { return nil }

        return HandWornHat(
            hat: hat,
            putOnAt: putOnAt,
            limits: limits,
            awaited: awaited
        )
    }
}

struct KeptLimit: Codable, Equatable {
    static let sameWindowWithin = LimitThresholdNotices.episodeSpell

    let limit: UsageLimit
    let threshold: Int
    let resetsAt: Date?
    let wasFull: Bool

    func settled(by reading: UsageReading?, at now: Date) -> KeptLimit? {
        guard !isOver(at: now) else { return nil }
        guard let window = reading?.getWindow(of: limit) else { return self }
        guard isTheSameWindow(as: window) else { return nil }
        let seen = KeptLimit(
            limit: limit,
            threshold: threshold,
            resetsAt: [resetsAt, window.resetsAt].compactMap { $0 }.max(),
            wasFull: wasFull
        )
        guard !seen.isOver(at: now) else { return nil }
        guard !window.hasReset(by: now) else { return seen }

        return window.percent >= threshold && (wasFull || !window.isFull) ? seen : nil
    }

    private func isOver(at now: Date) -> Bool { resetsAt.map { $0 <= now } ?? false }

    private func isTheSameWindow(as window: UsageWindow) -> Bool {
        guard let one = resetsAt, let other = window.resetsAt else { return true }

        return abs(other.timeIntervalSince(one)) < Self.sameWindowWithin
    }
}

extension HandWornHat.Thresholds {
    func findCrossed(in reading: UsageReading, at now: Date) -> [KeptLimit] {
        [(UsageLimit.session, session), (.weekly, weekly)].compactMap { limit, threshold in
            guard let threshold, let window = reading.getWindow(of: limit),
                  window.percent >= threshold, !window.hasReset(by: now) else { return nil }

            return KeptLimit(
                limit: limit,
                threshold: threshold,
                resetsAt: window.resetsAt,
                wasFull: window.isFull
            )
        }
    }
}

extension UsageReading {
    func getWindow(of limit: UsageLimit) -> UsageWindow? {
        switch limit {
        case .session: return session
        case .weekly: return weekly
        }
    }
}
