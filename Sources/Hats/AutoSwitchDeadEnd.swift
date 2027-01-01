import Foundation

struct ShutOutHat: Equatable {
    let id: String
    let title: String
    let blocker: String
    let loginAction: String
}

struct HatOnVacation: Equatable {
    let id: String
    let title: String
}

enum AutoSwitchDeadEnd: Equatable {
    case noFreshReading
    case unreadableAndOthersAreOnVacation([HatOnVacation])
    case unreadableAndStranded(StrandedBy)
    case atALimit(UsageLimit, StrandedBy)
    case loginEnded(EndedLogin, StrandedBy)

    static let loginEndedReason = "loginEnded"
    static let othersAreOnVacationReason = "othersAreOnVacation"
    static let othersAreSpentOrOnVacationReason = "othersAreSpentOrOnVacation"

    static let othersHaveNoLimitsReason = "othersHaveNoLimits"
    static let othersAreOfAnotherOrganizationReason = "othersAreOfAnotherOrganization"

    indirect enum StrandedBy: Equatable {
        case noOtherHat
        case othersNeedSigningIn(ShutOutHat, alsoShutOut: [ShutOutHat])
        case othersAreSpent(freesUpAt: Date?)
        case othersAreSpentOrOnVacation(freesUpAt: Date?, onVacation: [HatOnVacation])
        case othersAreOnVacation([HatOnVacation])
        case othersHaveNoLimits([HatWithoutLimits], besides: StrandedBy)
        case othersAreOfAnotherOrganization([HatOfAnotherOrganization])

        func isTheSameReasonAs(_ other: StrandedBy) -> Bool {
            switch (self, other) {
            case (.othersAreSpent, .othersAreSpent):
                return true
            case (.othersNeedSigningIn(let mine, let alsoMine),
                  .othersNeedSigningIn(let theirs, let alsoTheirs)):
                return HatsCopy.signingIn(mine, alsoShutOut: alsoMine)
                    == HatsCopy.signingIn(theirs, alsoShutOut: alsoTheirs)
            case (.othersAreSpentOrOnVacation(_, let mine), .othersAreSpentOrOnVacation(_, let theirs)):
                return HatsCopy.getAlsoOnVacation(mine) == HatsCopy.getAlsoOnVacation(theirs)
            case (.othersAreOnVacation(let mine), .othersAreOnVacation(let theirs)):
                return HatsCopy.getOthersOnVacation(mine) == HatsCopy.getOthersOnVacation(theirs)
            case (.othersHaveNoLimits(let mine, let besideMine), .othersHaveNoLimits(let theirs, let besideTheirs)):
                return mine == theirs && besideMine.isTheSameReasonAs(besideTheirs)
            case (.othersAreOfAnotherOrganization(let mine), .othersAreOfAnotherOrganization(let theirs)):
                return Set(mine.map(\.id)) == Set(theirs.map(\.id))
            default:
                return self == other
            }
        }

        var hatsOnVacation: [HatOnVacation]? {
            switch self {
            case .othersAreOnVacation(let away), .othersAreSpentOrOnVacation(_, let away): return away
            case .othersHaveNoLimits(_, let besides): return besides.hatsOnVacation
            case .noOtherHat, .othersNeedSigningIn, .othersAreSpent, .othersAreOfAnotherOrganization: return nil
            }
        }

        var journalReason: String {
            switch self {
            case .noOtherHat: return "noOtherHat"
            case .othersNeedSigningIn: return "othersNeedSigningIn"
            case .othersAreSpent: return "othersAreSpent"
            case .othersAreSpentOrOnVacation: return AutoSwitchDeadEnd.othersAreSpentOrOnVacationReason
            case .othersAreOnVacation: return AutoSwitchDeadEnd.othersAreOnVacationReason
            case .othersAreOfAnotherOrganization: return AutoSwitchDeadEnd.othersAreOfAnotherOrganizationReason
            case .othersHaveNoLimits(_, .noOtherHat): return AutoSwitchDeadEnd.othersHaveNoLimitsReason
            case .othersHaveNoLimits(_, let besides):
                return "\(besides.journalReason),\(AutoSwitchDeadEnd.othersHaveNoLimitsReason)"
            }
        }
    }

    var journalLimit: String {
        switch self {
        case .atALimit(let limit, _): return limit.rawValue
        case .loginEnded: return Self.loginEndedReason
        case .noFreshReading, .unreadableAndOthersAreOnVacation, .unreadableAndStranded:
            return AutoSwitchCause.usageCouldNotBeRead.rawValue
        }
    }

    var journalReason: String {
        switch self {
        case .noFreshReading: return "-"
        case .unreadableAndOthersAreOnVacation: return Self.othersAreOnVacationReason
        case .unreadableAndStranded(let by): return by.journalReason
        case .atALimit(_, let by), .loginEnded(_, let by): return by.journalReason
        }
    }
}

struct NowhereToGoLine: Equatable {
    let limit: String
    let reason: String

    var key: String { "\(limit) \(reason)" }

    static func of(_ deadEnd: AutoSwitchDeadEnd) -> NowhereToGoLine {
        NowhereToGoLine(limit: deadEnd.journalLimit, reason: deadEnd.journalReason)
    }
}

extension AutoSwitchPolicy {
    func freesUpAt(_ reading: UsageReading) -> Date? {
        let resets = crossedLimits(in: reading).map { $0.1.resetsAt }
        guard !resets.isEmpty, !resets.contains(where: { $0 == nil }) else { return nil }

        return resets.compactMap { $0 }.max()
    }

    func whenSomethingFreesUp(
        wearing: String?,
        among hats: [String],
        readings: [String: UsageReading],
        at now: Date
    ) -> Date? {
        let everyHat = [wearing].compactMap { $0 } + hats

        return everyHat.compactMap { readings[$0] }
            .compactMap { freesUpAt($0) }
            .filter { $0 > now }
            .min()
    }

    func findEveryOtherHatOnVacation(
        after wearing: String?,
        among eligible: [String],
        blocked: [ShutOutHat],
        onVacation: [HatOnVacation]
    ) -> [HatOnVacation]? {
        guard !onVacation.isEmpty, candidates(after: wearing, among: eligible).isEmpty else { return nil }
        guard !blocked.contains(where: { $0.id != wearing }) else { return nil }

        return onVacation
    }

    func strandedBy(
        after wearing: String?,
        among eligible: [String],
        blocked: [ShutOutHat],
        onVacation: [HatOnVacation],
        readings: [String: UsageReading],
        at now: Date
    ) -> AutoSwitchDeadEnd.StrandedBy {
        let shutOut = blocked.filter {
            $0.id != wearing && room(for: $0.id, readings: readings) != .withoutLimits
        }
        let withRoom = shutOut.filter { [.free, .unknown].contains(room(for: $0.id, readings: readings)) }
        if let first = withRoom.first {
            return .othersNeedSigningIn(first, alsoShutOut: Array(withRoom.dropFirst()))
        }
        let others = getCandidatesWithLimits(after: wearing, among: eligible, readings: readings)
        guard !others.isEmpty || !shutOut.isEmpty else {
            return onVacation.isEmpty ? .noOtherHat : .othersAreOnVacation(onVacation)
        }
        let wornIsShutOutToo = blocked.contains { $0.id == wearing }
        let comesBack = wornIsShutOutToo ? nil : wearing

        let freesUpAt = whenSomethingFreesUp(
            wearing: comesBack,
            among: others,
            readings: readings,
            at: now
        )
        guard !onVacation.isEmpty else { return .othersAreSpent(freesUpAt: freesUpAt) }

        return .othersAreSpentOrOnVacation(freesUpAt: freesUpAt, onVacation: onVacation)
    }
}
