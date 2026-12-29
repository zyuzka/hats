import Foundation

struct HandWornHat: Codable, Equatable {
    static let waitsForTheFirstAnswer: TimeInterval = 15 * 60

    let hat: String
    let clickedAt: Date
    let limits: [KeptLimit]

    static func putOn(
        _ hat: String,
        reading: UsageReading?,
        policy: AutoSwitchPolicy,
        at now: Date
    ) -> HandWornHat {
        let thresholds = [
            (UsageLimit.session, policy.sessionThresholdPercent),
            (.weekly, policy.weeklyThresholdPercent),
        ]

        return HandWornHat(
            hat: hat,
            clickedAt: now,
            limits: thresholds.compactMap { limit, threshold in
                threshold.map { .atTheClick(limit, threshold: $0, seeing: reading?.getWindow(of: limit), at: now) }
            }
        )
    }

    func settled(in world: AutoSwitchWorld, at now: Date) -> HandWornHat? {
        if let wearing = world.wearing, wearing != hat { return nil }

        return settled(by: world.readings[hat], askedAt: world.askedAt[hat], at: now)
    }

    func settled(by answer: UsageReading?, askedAt: Date?, at now: Date) -> HandWornHat? {
        let heard = isHeard(askedAt, at: now) ? answer : nil
        let left = limits
            .filter { $0.hasCrossed || isStillWaiting(at: now) }
            .compactMap { $0.settled(by: heard, at: now) }

        return left.isEmpty ? nil : HandWornHat(hat: hat, clickedAt: clickedAt, limits: left)
    }

    func getWhatTheSwitchMaySee(of answer: UsageReading, askedAt: Date?, at now: Date) -> UsageReading {
        guard isHeard(askedAt, at: now) else { return UsageReading(session: nil, weekly: nil) }
        let kept = settled(by: answer, askedAt: askedAt, at: now)?.limits.map(\.limit) ?? []

        return UsageReading(
            session: kept.contains(.session) ? nil : answer.session,
            weekly: kept.contains(.weekly) ? nil : answer.weekly
        )
    }

    private func isHeard(_ askedAt: Date?, at now: Date) -> Bool {
        guard isStillWaiting(at: now) else { return true }

        return askedAt.map { $0 > clickedAt } ?? false
    }

    private func isStillWaiting(at now: Date) -> Bool {
        (0...Self.waitsForTheFirstAnswer).contains(now.timeIntervalSince(clickedAt))
    }
}

struct KeptLimit: Codable, Equatable {
    static let sameWindowWithin = LimitThresholdNotices.episodeSpell

    let limit: UsageLimit
    let threshold: Int
    let resetsAt: Date?
    let hasCrossed: Bool
    let wasFull: Bool

    static func atTheClick(
        _ limit: UsageLimit,
        threshold: Int,
        seeing window: UsageWindow?,
        at now: Date
    ) -> KeptLimit {
        let running = window.flatMap { $0.hasReset(by: now) ? nil : $0 }

        return KeptLimit(
            limit: limit,
            threshold: threshold,
            resetsAt: running?.resetsAt,
            hasCrossed: running.map { $0.percent >= threshold } ?? false,
            wasFull: running?.isFull ?? false
        )
    }

    func settled(by answer: UsageReading?, at now: Date) -> KeptLimit? {
        guard let window = answer?.getWindow(of: limit) else {
            return isOver(at: now) || (answer != nil && !hasCrossed) ? nil : self
        }
        guard isTheSameWindow(as: window) else { return nil }
        let seen = KeptLimit(
            limit: limit,
            threshold: threshold,
            resetsAt: [resetsAt, window.resetsAt].compactMap { $0 }.max(),
            hasCrossed: true,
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

struct HandWornClicks: Equatable {
    private var holds: [String: HandWornHat] = [:]

    mutating func note(_ hold: HandWornHat) { holds[hold.hat] = hold }

    mutating func settle(in world: AutoSwitchWorld, at now: Date) {
        holds = holds.compactMapValues { hold in
            hold.settled(by: world.readings[hold.hat], askedAt: world.askedAt[hold.hat], at: now)
        }
    }

    mutating func take(_ hat: String) -> HandWornHat? { holds.removeValue(forKey: hat) }
}

extension UsageReading {
    func getWindow(of limit: UsageLimit) -> UsageWindow? {
        switch limit {
        case .session: return session
        case .weekly: return weekly
        }
    }
}
