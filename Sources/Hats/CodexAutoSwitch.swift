import Foundation

enum CodexAutoSwitch {
    static func world(
        of rows: [HatRowState],
        keychain: KeychainStanding,
        allowed: CodexAllowedPairs,
        at now: Date
    ) -> AutoSwitchWorld {
        let eligible = AutoSwitchEngine.eligible(in: rows)
        let notAllowed = findNotAllowed(in: rows, allowed: allowed)

        return AutoSwitchWorld(
            readings: readings(of: rows, at: now),
            wearing: rows.first(where: \.isWearing)?.id,
            eligible: eligible.filter { !notAllowed.contains($0) },
            notAllowed: eligible.filter(notAllowed.contains),
            blocked: AutoSwitchEngine.blocked(in: rows),
            onVacation: AutoSwitchEngine.findOnVacation(in: rows),
            blindness: UsageBlindness(),
            roomSeenAt: AutoSwitchEngine.getRoomSeenAt(in: rows),
            askedAt: Dictionary(
                rows.compactMap { row in row.askedAt.map { (row.id, $0) } },
                uniquingKeysWith: { _, last in last }
            ),
            keychain: keychain,
            titles: AutoSwitchEngine.getTitles(in: rows)
        )
    }

    static func readings(of rows: [HatRowState], at now: Date) -> [String: UsageReading] {
        Dictionary(
            rows.compactMap { row in row.usageForTheSwitch.map { (row.id, afterTheResets($0, at: now)) } },
            uniquingKeysWith: { _, last in last }
        )
    }

    static func outcome(
        policy: AutoSwitchPolicy,
        rows: [HatRowState],
        keychain: KeychainStanding,
        handWorn: HandWornHat?,
        allowed: CodexAllowedPairs,
        at now: Date
    ) -> AutoSwitchOutcome {
        let world = world(
            of: rows,
            keychain: keychain,
            allowed: allowed,
            at: now
        ).keeping(handWorn, at: now)

        return AutoSwitchEngine.outcome(
            policy: policy,
            world: world,
            now: now
        )
    }

    static func reasonForHolding(
        policy: AutoSwitchPolicy,
        rows: [HatRowState],
        keychain: KeychainStanding,
        handWorn: HandWornHat?,
        allowed: CodexAllowedPairs,
        at now: Date
    ) -> AutoSwitchHold? {
        let world = world(
            of: rows,
            keychain: keychain,
            allowed: allowed,
            at: now
        ).keeping(handWorn, at: now)

        return AutoSwitchEngine.reasonForHolding(
            policy: policy,
            world: world,
            at: now
        )
    }

    static func nextHat(
        policy: AutoSwitchPolicy,
        rows: [HatRowState],
        keychain: KeychainStanding,
        allowed: CodexAllowedPairs,
        at now: Date
    ) -> String? {
        let world = world(
            of: rows,
            keychain: keychain,
            allowed: allowed,
            at: now
        )

        return policy.nextHat(
            after: world.wearing,
            among: keychain.getReachable(world.eligible, wearing: world.wearing),
            readings: world.readings,
            roomSeenAt: world.roomSeenAt,
            at: now
        )
    }

    private static func afterTheResets(_ reading: UsageReading, at now: Date) -> UsageReading {
        UsageReading(
            session: reading.session.map { cleared($0, at: now) },
            weekly: reading.weekly.map { cleared($0, at: now) }
        )
    }

    private static func cleared(_ window: UsageWindow, at now: Date) -> UsageWindow {
        guard window.hasReset(by: now) else { return window }

        return UsageWindow(
            used: 0,
            limit: window.limit,
            resetsAt: window.resetsAt
        )
    }
}

extension CodexAutoSwitch {
    static func warning(
        for outcome: AutoSwitchOutcome,
        rows: [HatRowState],
        holding: AutoSwitchHold?
    ) -> AutoSwitchWarning? {
        AutoSwitchWarning.of(
            decision: outcome.decision,
            holding: holding,
            blindness: UsageBlindness(landedAPoll: true),
            onVacation: AutoSwitchEngine.findOnVacation(in: rows)
        )
    }
}
