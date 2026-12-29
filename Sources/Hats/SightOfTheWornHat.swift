import Foundation

struct SightOfTheWornHat: Equatable {
    let whole: UsageReading
    let open: UsageReading
    let hold: HandWornHat?

    func getReasonOfTheHold(_ policy: AutoSwitchPolicy, at now: Date) -> AutoSwitchHold {
        policy.runningLimits(in: whole, at: now).isEmpty ? .underTheThresholds : .putOnByHand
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
        let open = hold?.getWhatTheSwitchMaySee(of: whole, askedAt: askedAt[wearing], at: now)

        return SightOfTheWornHat(whole: whole, open: open ?? whole, hold: hold)
    }

    func isBlindToTheHold(_ policy: AutoSwitchPolicy, at now: Date) -> Bool {
        guard let hold = holdOnTheWornHat, blindness.isBlind, !blindness.fresh.contains(hold.hat) else { return false }
        let whole = readings[hold.hat]
        let isAKeptLimitOutOfSight = hold.limits.contains { kept in
            kept.hasCrossed && whole?.getWindow(of: kept.limit) == nil && policy.hasAThreshold(for: kept.limit)
        }

        return isAKeptLimitOutOfSight || whole.map { policy.isNearAThreshold($0, at: now) } ?? false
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

    mutating func keepOn(_ hold: HandWornHat?, on tool: Tool) {
        switch tool {
        case .claudeCode: handWorn = hold
        case .codex: codexHandWorn = hold
        }
    }
}
