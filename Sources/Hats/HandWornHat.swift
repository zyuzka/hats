import Foundation

struct HandWornHat: Codable, Equatable {
    struct KeptLimit: Codable, Equatable {
        let limit: UsageLimit
        let resetsAt: Date?
        let wasFull: Bool
    }

    static let waitsForTheFirstAnswer: TimeInterval = 15 * 60
    static let sameWindowWithin = LimitThresholdNotices.episodeSpell

    let hat: String
    let putOnAt: Date
    let limits: [KeptLimit]

    static func putOn(
        _ hat: String,
        reading: UsageReading?,
        policy: AutoSwitchPolicy,
        at now: Date
    ) -> HandWornHat {
        let running = reading.map { policy.runningLimits(in: $0, at: now) } ?? []

        return HandWornHat(
            hat: hat,
            putOnAt: now,
            limits: running.map { KeptLimit(limit: $0.0, resetsAt: $0.1.resetsAt, wasFull: $0.1.isFull) }
        )
    }

    func settled(in world: AutoSwitchWorld, policy: AutoSwitchPolicy, at now: Date) -> HandWornHat? {
        if let wearing = world.wearing, wearing != hat { return nil }
        let reading = world.readings[hat]
        guard limits.isEmpty else {
            return keeping(limits.compactMap { findKept($0, in: reading, policy: policy, at: now) })
        }
        guard now.timeIntervalSince(putOnAt) <= Self.waitsForTheFirstAnswer else { return nil }
        guard let reading, let seenAt = world.roomSeenAt[hat], seenAt > putOnAt else { return self }
        let first = policy.runningLimits(in: reading, at: now).filter { !$0.1.isFull }

        return keeping(first.map { KeptLimit(limit: $0.0, resetsAt: $0.1.resetsAt, wasFull: false) })
    }

    func hideKeptWindows(of reading: UsageReading) -> UsageReading {
        let kept = limits.map(\.limit)

        return UsageReading(
            session: kept.contains(.session) ? nil : reading.session,
            weekly: kept.contains(.weekly) ? nil : reading.weekly
        )
    }

    private func keeping(_ limits: [KeptLimit]) -> HandWornHat? {
        limits.isEmpty ? nil : HandWornHat(hat: hat, putOnAt: putOnAt, limits: limits)
    }

    private func findKept(
        _ kept: KeptLimit,
        in reading: UsageReading?,
        policy: AutoSwitchPolicy,
        at now: Date
    ) -> KeptLimit? {
        if let resetsAt = kept.resetsAt, resetsAt <= now { return nil }
        guard let reading else { return kept }
        guard let window = policy.crossedLimits(in: reading).first(where: { $0.0 == kept.limit })?.1,
              isTheSameWindow(kept.resetsAt, window.resetsAt),
              kept.wasFull || !window.isFull else { return nil }

        return KeptLimit(limit: kept.limit, resetsAt: kept.resetsAt ?? window.resetsAt, wasFull: kept.wasFull)
    }

    private func isTheSameWindow(_ one: Date?, _ other: Date?) -> Bool {
        guard let one, let other else { return true }

        return abs(other.timeIntervalSince(one)) < Self.sameWindowWithin
    }
}

extension AutoSwitchWorld {
    var readingOfTheWornHat: UsageReading? {
        guard let wearing, let reading = readings[wearing] else { return nil }
        guard let handWorn, handWorn.hat == wearing else { return reading }

        return handWorn.hideKeptWindows(of: reading)
    }

    func keeping(_ hat: HandWornHat?, policy: AutoSwitchPolicy, at now: Date) -> AutoSwitchWorld {
        var world = self
        world.handWorn = hat?.settled(in: self, policy: policy, at: now)

        return world
    }
}

extension AppSettings {
    mutating func keepOn(_ hat: String, on tool: Tool, reading: UsageReading?, at now: Date) {
        switch tool {
        case .claudeCode:
            handWorn = .putOn(hat, reading: reading, policy: autoSwitch, at: now)
        case .codex:
            codexHandWorn = .putOn(hat, reading: reading, policy: codexAutoSwitch, at: now)
        }
    }
}
