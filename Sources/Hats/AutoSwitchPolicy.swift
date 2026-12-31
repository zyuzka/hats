import Foundation

enum UsageLimit: String, Codable, Equatable {
    case session
    case weekly

    var displayName: String {
        switch self {
        case .session: return "5-hour limit"
        case .weekly: return "weekly limit"
        }
    }
}

struct AutoSwitchPolicy: Codable, Equatable {
    static let thresholdRange = 50...100
    var isOn = false
    var sessionThresholdPercent: Int? = 90
    var weeklyThresholdPercent: Int? = 95
    var order: [String] = []
    var notifies = true

    var wantsNotifications: Bool { isOn && notifies }

    func hasJustBeenTurnedOn(from previous: AutoSwitchPolicy) -> Bool { isOn && !previous.isOn }

    func crossedLimits(in reading: UsageReading) -> [(UsageLimit, UsageWindow)] {
        var crossed: [(UsageLimit, UsageWindow)] = []
        if let threshold = sessionThresholdPercent, let window = reading.session,
           window.percent >= threshold {
            crossed.append((.session, window))
        }
        if let threshold = weeklyThresholdPercent, let window = reading.weekly,
           window.percent >= threshold {
            crossed.append((.weekly, window))
        }
        return crossed
    }

    func room(for id: String, readings: [String: UsageReading]) -> HatRoom {
        guard let reading = readings[id] else { return .unknown }
        guard !reading.isWithoutLimits else { return .withoutLimits }

        return crossedLimits(in: reading).isEmpty ? .free : .spent
    }

    func nextHat(after wearing: String?,
                 among eligible: [String],
                 readings: [String: UsageReading]) -> String? {
        let shown = candidates(after: wearing, among: eligible)
        return shown.first { room(for: $0, readings: readings) == .free }
            ?? shown.first { room(for: $0, readings: readings) == .unknown }
    }
}

enum AutoSwitchCause: String, Codable, Equatable {
    case reachedALimit
    case usageCouldNotBeRead
}

struct LastLiveWindow: Equatable {
    let limit: UsageLimit
    let percent: Int
}

struct AutoSwitchRecord: Codable, Equatable {
    let firedAt: Date
    let from: String
    let to: String
    let limit: UsageLimit?
    let resetsAt: Date?
    var cause: AutoSwitchCause?
    var seenInPopover = false
    var hasTheLoginEnded: Bool?

    var journalReason: String {
        if hasTheLoginEnded == true { return AutoSwitchDeadEnd.loginEndedReason }
        switch cause {
        case .usageCouldNotBeRead: return AutoSwitchCause.usageCouldNotBeRead.rawValue
        case .reachedALimit, .none: return limit?.rawValue ?? "-"
        }
    }
}

enum HatRoom: Equatable {
    case free
    case unknown
    case spent
    case withoutLimits
}

enum AutoSwitchHold: String, Equatable {
    case off
    case noHatOn
    case noReading
    case underTheThresholds
    case putOnByHand
    case putOnByHandAndBlind
    case blindAndNear
    case blindAndFar
    case blindTargetSpent
    case blindAndOthersAreOnVacation
    case blindAndNowhereToGo
    case keychainSilent
    case hatsWaitForTheKeychain
    case hatsWaitForARenewedLogin
    case loginOfAnotherOwner

    var isWorthAJournalLine: Bool { self != .off && self != .loginOfAnotherOwner }
}

enum AutoSwitchDecision: Equatable {
    case hold
    case nowhereToGo(AutoSwitchDeadEnd)
    case fire(to: String, limit: UsageLimit, resetsAt: Date?)
    case fireBlind(to: String, lastSeen: LastLiveWindow)
    case fireAfterTheEnd(to: String, of: EndedLogin)

    var isASwitch: Bool {
        switch self {
        case .fire, .fireBlind, .fireAfterTheEnd: return true
        case .hold, .nowhereToGo: return false
        }
    }
}

extension AutoSwitchPolicy {
    func decide(
        reading: UsageReading?,
        wearing: String?,
        eligible: [String],
        readings: [String: UsageReading],
        blocked: [ShutOutHat],
        onVacation: [HatOnVacation],
        blindness: UsageBlindness = UsageBlindness(),
        roomSeenAt: [String: Date] = [:],
        at now: Date = Date()
    ) -> AutoSwitchDecision {
        guard isOn, let reading else { return .hold }
        let known = getReadingsForChoosing(
            readings,
            roomSeenAt: roomSeenAt,
            at: now
        )
        if let (limit, window) = runningLimits(in: reading, at: now).first {
            guard let next = nextHat(
                after: wearing,
                among: eligible,
                readings: known
            ) else {
                let by = strandedBy(
                    after: wearing,
                    among: eligible,
                    blocked: blocked,
                    onVacation: onVacation,
                    readings: known,
                    at: now
                )
                return .nowhereToGo(.atALimit(limit, by))
            }
            return .fire(to: next, limit: limit, resetsAt: window.resetsAt)
        }
        guard blindness.isBlindEnoughToSwitch,
              let near = nearestWindow(in: reading, at: now)
        else { return .hold }
        if let away = findEveryOtherHatOnVacation(
            after: wearing,
            among: eligible,
            blocked: blocked,
            onVacation: onVacation
        ) {
            return .nowhereToGo(.unreadableAndOthersAreOnVacation(away))
        }
        guard !getCandidatesWithLimits(after: wearing, among: eligible, readings: known).isEmpty else {
            let by = strandedBy(
                after: wearing,
                among: eligible,
                blocked: blocked,
                onVacation: onVacation,
                readings: known,
                at: now
            )
            return .nowhereToGo(.unreadableAndStranded(by))
        }
        let blindness = getBlindnessWithoutOldAnswers(
            blindness,
            roomSeenAt: roomSeenAt,
            at: now
        )
        let seen = candidatesReadInThisPoll(
            after: wearing,
            among: eligible,
            readings: readings,
            fresh: blindness.fresh
        )
        guard !seen.isEmpty else { return .nowhereToGo(.noFreshReading) }
        guard let next = blindTarget(
            after: wearing,
            among: eligible,
            readings: readings,
            blindness: blindness,
            at: now
        ) else { return .hold }

        return .fireBlind(to: next, lastSeen: near)
    }
}
