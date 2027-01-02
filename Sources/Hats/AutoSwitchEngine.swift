import Foundation

struct AutoSwitchOutcome: Equatable {
    let decision: AutoSwitchDecision
    let record: AutoSwitchRecord?
    let notifies: Bool

    static let hold = AutoSwitchOutcome(decision: .hold, record: nil, notifies: false)

    var wearsHat: String? {
        switch decision {
        case .hold, .nowhereToGo: return nil
        case .fire(let id, _, _): return id
        case .fireBlind(let id, _): return id
        case .fireAfterTheEnd(let id, _): return id
        }
    }
}

struct AutoSwitchWorld: Equatable {
    var readings: [String: UsageReading] = [:]
    var wearing: String?
    var eligible: [String] = []
    var notAllowed: [String] = []
    var blocked: [ShutOutHat] = []
    var onVacation: [HatOnVacation]
    var blindness = UsageBlindness()
    var roomSeenAt: [String: Date] = [:]
    var askedAt: [String: Date] = [:]
    var keychain: KeychainStanding
    var endedLogin: EndedLogin?
    var titles: [String: String] = [:]
    var handWorn: HandWornHat?
    var hasALoginOfAnotherOwner = false

    var withEveryRenewedLoginStored: AutoSwitchWorld {
        var world = self
        world.keychain.hatsWithAnUnstoredLogin = []

        return world
    }

    var mustKeepTheWornLogin: Bool { hasALoginOfAnotherOwner && endedLogin == nil }

    var withReachableHatsOnly: AutoSwitchWorld {
        var world = self
        world.eligible = keychain.getReachable(eligible, wearing: wearing)

        return world
    }
}

enum AutoSwitchEngine {
    static func outcome(
        policy: AutoSwitchPolicy,
        world: AutoSwitchWorld,
        now: Date
    ) -> AutoSwitchOutcome {
        let wearing = world.wearing
        let decision = decide(
            policy,
            world: world,
            at: now
        )
        switch decision {
        case .hold:
            return .hold
        case .nowhereToGo:
            return AutoSwitchOutcome(decision: decision, record: nil, notifies: false)
        case .fire(let id, let limit, let resetsAt):
            guard let from = wearing else { return .hold }
            let record = AutoSwitchRecord(
                firedAt: now,
                from: from,
                to: id,
                limit: limit,
                resetsAt: resetsAt,
                cause: .reachedALimit
            )
            return AutoSwitchOutcome(decision: decision, record: record, notifies: policy.notifies)
        case .fireBlind(let id, let lastSeen):
            guard let from = wearing else { return .hold }
            let record = AutoSwitchRecord(
                firedAt: now,
                from: from,
                to: id,
                limit: lastSeen.limit,
                resetsAt: nil,
                cause: .usageCouldNotBeRead
            )
            return AutoSwitchOutcome(decision: decision, record: record, notifies: policy.notifies)
        case .fireAfterTheEnd(let id, let login):
            return AutoSwitchOutcome(
                decision: decision,
                record: .afterTheEnd(of: login, to: id, at: now),
                notifies: policy.notifies
            )
        }
    }

    static func reasonForHolding(
        policy: AutoSwitchPolicy,
        world: AutoSwitchWorld,
        at now: Date = Date()
    ) -> AutoSwitchHold? {
        let isWanted = choose(
            policy,
            world: world,
            at: now
        ).isASwitch
        let isPossible = decide(
            policy,
            world: world,
            at: now
        ).isASwitch
        guard !isWanted || isPossible else {
            if world.mustKeepTheWornLogin { return .loginOfAnotherOwner }
            if world.keychain.isLiveSlotSilent { return .keychainSilent }
            let isARenewedLoginAllItWaitsFor = choose(
                policy,
                world: world.withEveryRenewedLoginStored.withReachableHatsOnly,
                at: now
            ).isASwitch

            return isARenewedLoginAllItWaitsFor ? .hatsWaitForARenewedLogin : .hatsWaitForTheKeychain
        }

        return findReasonOfThePolicy(
            policy,
            world: world,
            at: now
        )
    }

    private static func decide(
        _ policy: AutoSwitchPolicy,
        world: AutoSwitchWorld,
        at now: Date
    ) -> AutoSwitchDecision {
        let wanted = choose(
            policy,
            world: world,
            at: now
        )
        guard !wanted.isASwitch || !world.mustKeepTheWornLogin else { return .hold }
        guard wanted.isASwitch, world.keychain != .answering else { return wanted }
        let possible = choose(
            policy,
            world: world.withReachableHatsOnly,
            at: now
        )

        return possible.isASwitch ? possible : .hold
    }

    private static func choose(
        _ policy: AutoSwitchPolicy,
        world: AutoSwitchWorld,
        at now: Date
    ) -> AutoSwitchDecision {
        let withoutLimits = policy.findHatsWithoutLimits(in: world)
        if let login = world.endedLogin {
            return policy.decide(afterTheEndOf: login, world: world, at: now).naming(withoutLimits)
        }

        let decision = policy.decide(
            reading: world.getSight(at: now)?.open,
            wearing: world.wearing,
            eligible: world.eligible,
            readings: world.readings,
            blocked: world.blocked,
            onVacation: world.onVacation,
            blindness: world.holdOnTheWornHat == nil ? world.blindness : UsageBlindness(),
            roomSeenAt: world.roomSeenAt,
            at: now
        )

        return policy.nameHatsOfAnotherOrganization(in: decision, world: world, at: now).naming(withoutLimits)
    }

    private static func findReasonOfThePolicy(
        _ policy: AutoSwitchPolicy,
        world: AutoSwitchWorld,
        at now: Date
    ) -> AutoSwitchHold? {
        guard policy.isOn else { return .off }
        guard world.endedLogin == nil else { return nil }
        guard let wearing = world.wearing else { return .noHatOn }
        let sight = world.getSight(at: now)
        guard policy.runningLimits(in: sight?.open ?? .withoutLimits, at: now).isEmpty else { return nil }
        guard !world.isBlindToTheHold(policy, at: now) else { return .putOnByHandAndBlind }
        guard let sight else { return .noReading }
        guard sight.hold == nil else { return sight.getReasonOfTheHold(policy, at: now) }
        guard world.blindness.isBlind else { return .underTheThresholds }
        guard policy.isNearAThreshold(sight.open, at: now) else { return .blindAndFar }
        guard policy.findEveryOtherHatOnVacation(
            after: wearing,
            among: world.eligible,
            blocked: world.blocked,
            onVacation: world.onVacation
        ) == nil else { return .blindAndOthersAreOnVacation }
        guard !policy.getCandidatesWithLimits(
            after: wearing,
            among: world.eligible,
            readings: world.readings
        ).isEmpty else { return .blindAndNowhereToGo }
        guard world.blindness.isBlindEnoughToSwitch else { return .blindAndNear }
        guard policy.blindTarget(
            after: wearing,
            among: world.eligible,
            readings: world.readings,
            blindness: policy.getBlindnessWithoutOldAnswers(
                world.blindness,
                roomSeenAt: world.roomSeenAt,
                at: now
            ),
            at: now
        ) == nil else { return nil }

        return .blindTargetSpent
    }

    static func strandedWhileBlind(
        policy: AutoSwitchPolicy,
        world: AutoSwitchWorld,
        at now: Date
    ) -> AutoSwitchDeadEnd.StrandedBy {
        policy.strandedBy(
            after: world.wearing,
            among: world.eligible,
            blocked: world.blocked,
            onVacation: world.onVacation,
            readings: policy.getReadingsForChoosing(
                world.readings,
                roomSeenAt: world.roomSeenAt,
                at: now
            ),
            at: now
        ).naming(policy.findHatsWithoutLimits(in: world))
    }

    static func getTitles(in rows: [HatRowState]) -> [String: String] {
        Dictionary(rows.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
    }

    static func eligible(in rows: [HatRowState]) -> [String] {
        rows.filter { $0.isSwitchable && $0.largeLogin == nil && !$0.isSkippedByTheSwitch }.map(\.id)
    }

    static func blocked(in rows: [HatRowState]) -> [ShutOutHat] {
        rows.filter { !$0.isSkippedByTheSwitch }.compactMap { row in
            row.switchBlocker.map {
                ShutOutHat(id: row.id, title: row.title, blocker: $0, loginAction: row.loginAction)
            }
        }
    }

    static func findOnVacation(in rows: [HatRowState]) -> [HatOnVacation] {
        rows.filter(\.isSkippedByTheSwitch).map { HatOnVacation(id: $0.id, title: $0.title) }
    }

    static func notice(
        for outcome: AutoSwitchOutcome,
        lastSeen age: TimeInterval? = nil,
        title: (String) -> String
    ) -> (String, String)? {
        guard outcome.notifies, let record = outcome.record else { return nil }
        switch outcome.decision {
        case .hold, .nowhereToGo:
            return nil
        case .fire(let id, let limit, _):
            return (HatsCopy.switched(to: title(id)),
                    "\(title(record.from)) reached its \(limit.displayName).")
        case .fireBlind(let id, let lastSeen):
            return (HatsCopy.switched(to: title(id)),
                    HatsCopy.switchedBecauseTheUsageWasUnreadable(
                        from: title(record.from), lastSeen: lastSeen, age: age
                    ))
        case .fireAfterTheEnd(let id, let login):
            return (HatsCopy.switched(to: title(id)), HatsCopy.switchedBecauseTheLoginEnded(from: login.title))
        }
    }
}
