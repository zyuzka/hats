import Foundation

struct SightOfTheWornHat: Equatable {
    let whole: UsageReading
    let open: UsageReading
    let hold: HandWornHat?

    func getReasonOfTheHold(_ policy: AutoSwitchPolicy, blindness: UsageBlindness, at now: Date) -> AutoSwitchHold {
        guard !blindness.isBlind || !isNearAThreshold(policy, at: now) else { return .putOnByHandAndBlind }

        return policy.runningLimits(in: whole, at: now).isEmpty ? .underTheThresholds : .putOnByHand
    }

    private func isNearAThreshold(_ policy: AutoSwitchPolicy, at now: Date) -> Bool {
        let hasAKeptLimitOutOfSight = hold?.limits.contains { kept in
            whole.getWindow(of: kept.limit) == nil && policy.hasAThreshold(for: kept.limit)
        } ?? false

        return hasAKeptLimitOutOfSight || policy.isNearAThreshold(whole, at: now)
    }
}

extension AutoSwitchPolicy {
    func hasAThreshold(for limit: UsageLimit) -> Bool {
        switch limit {
        case .session: return sessionThresholdPercent != nil
        case .weekly: return weeklyThresholdPercent != nil
        }
    }
}

extension AutoSwitchWorld {
    var holdOnTheWornHat: HandWornHat? { handWorn.flatMap { $0.hat == wearing ? $0 : nil } }

    func getSight(at now: Date) -> SightOfTheWornHat? {
        guard let wearing, let whole = readings[wearing] else { return nil }
        let hold = holdOnTheWornHat
        let open = hold?.getWhatTheSwitchMaySee(of: whole, seenAt: roomSeenAt[wearing], at: now)

        return SightOfTheWornHat(whole: whole, open: open ?? whole, hold: hold)
    }

    func keeping(_ hat: HandWornHat?, at now: Date) -> AutoSwitchWorld {
        var world = self
        world.handWorn = hat?.settled(in: self, at: now)

        return world
    }
}

extension AppSettings {
    func createHold(
        on hat: Account,
        claude: [String: UsageReading],
        codexRows: [HatRowState],
        at now: Date
    ) -> HandWornHat {
        switch hat.wornTool {
        case .claudeCode:
            return .putOn(
                hat.id,
                reading: claude[hat.id],
                policy: autoSwitch,
                at: now
            )
        case .codex:
            return .putOn(
                hat.id,
                reading: CodexAutoSwitch.readings(of: codexRows, at: now)[hat.id],
                policy: codexAutoSwitch,
                at: now
            )
        }
    }

    mutating func keepOn(_ hold: HandWornHat, on tool: Tool) {
        switch tool {
        case .claudeCode: handWorn = hold
        case .codex: codexHandWorn = hold
        }
    }
}
