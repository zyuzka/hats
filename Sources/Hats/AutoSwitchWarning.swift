import Foundation

enum AutoSwitchWarning: Equatable {
    case willSwitchWhenItCan
    case hatsWaitForTheKeychain
    case hatsWaitForARenewedLogin
    case nowhereFreshToGo
    case everyOtherHatIsSpent
    case everyOtherHatIsSpentOrOnVacation([HatOnVacation])
    case unreadableAndOthersAreOnVacation([HatOnVacation])
    case unreadableAndStranded(AutoSwitchDeadEnd.StrandedBy)
    case unreadableAndPutOnByHand
    case nowhereToGoAtALimit(UsageLimit, AutoSwitchDeadEnd.StrandedBy)
    case loginEnded(EndedLogin, AfterTheEnd)

    static func of(
        decision: AutoSwitchDecision,
        holding: AutoSwitchHold?,
        blindness: UsageBlindness,
        onVacation: [HatOnVacation],
        stranded: AutoSwitchDeadEnd.StrandedBy? = nil
    ) -> AutoSwitchWarning? {
        guard blindness.landedAPoll else { return nil }
        switch decision {
        case .fire, .fireBlind, .fireAfterTheEnd:
            return nil
        case .nowhereToGo(let deadEnd):
            return createWarning(at: deadEnd)
        case .hold:
            return createWarning(
                whileHolding: holding,
                onVacation: onVacation,
                stranded: stranded
            )
        }
    }

    private static func createWarning(
        whileHolding holding: AutoSwitchHold?,
        onVacation: [HatOnVacation],
        stranded: AutoSwitchDeadEnd.StrandedBy?
    ) -> AutoSwitchWarning? {
        switch holding {
        case .blindAndNear, .keychainSilent:
            return .willSwitchWhenItCan
        case .putOnByHandAndBlind:
            return .unreadableAndPutOnByHand
        case .hatsWaitForTheKeychain:
            return .hatsWaitForTheKeychain
        case .hatsWaitForARenewedLogin:
            return .hatsWaitForARenewedLogin
        case .blindTargetSpent:
            if let stranded, !stranded.hatsWithoutLimits.isEmpty { return .unreadableAndStranded(stranded) }

            return onVacation.isEmpty ? .everyOtherHatIsSpent : .everyOtherHatIsSpentOrOnVacation(onVacation)
        case .blindAndOthersAreOnVacation:
            return .unreadableAndOthersAreOnVacation(onVacation)
        case .blindAndNowhereToGo:
            return stranded.map { .unreadableAndStranded($0) } ?? .nowhereFreshToGo
        case .off, .noHatOn, .noReading, .underTheThresholds, .putOnByHand, .blindAndFar, .loginOfAnotherOwner, .none:
            return nil
        }
    }

    private static func createWarning(at deadEnd: AutoSwitchDeadEnd) -> AutoSwitchWarning {
        switch deadEnd {
        case .noFreshReading: return .nowhereFreshToGo
        case .unreadableAndOthersAreOnVacation(let away): return .unreadableAndOthersAreOnVacation(away)
        case .unreadableAndStranded(let by): return .unreadableAndStranded(by)
        case .atALimit(let limit, let by): return .nowhereToGoAtALimit(limit, by)
        case .loginEnded(let login, let by): return .loginEnded(login, .nowhereToGo(by))
        }
    }

    static func isTheSameEpisode(_ one: AutoSwitchWarning?, as two: AutoSwitchWarning?) -> Bool {
        if case .unreadableAndOthersAreOnVacation(let first) = one,
           case .unreadableAndOthersAreOnVacation(let second) = two {
            return HatsCopy.getOthersOnVacation(first) == HatsCopy.getOthersOnVacation(second)
        }
        if case .unreadableAndStranded(let first) = one, case .unreadableAndStranded(let second) = two {
            return first.isTheSameReasonAs(second)
        }
        guard case .nowhereToGoAtALimit(let first, let firstBy) = one,
              case .nowhereToGoAtALimit(let second, let secondBy) = two
        else { return one == two }

        return first == second && firstBy.isTheSameReasonAs(secondBy)
    }

    var menuBarLabel: String {
        switch self {
        case .willSwitchWhenItCan,
             .nowhereFreshToGo,
             .everyOtherHatIsSpent,
             .everyOtherHatIsSpentOrOnVacation,
             .unreadableAndOthersAreOnVacation,
             .unreadableAndStranded,
             .unreadableAndPutOnByHand:
            return HatsCopy.theWornUsageCannotBeReadAloud
        case .hatsWaitForTheKeychain:
            return HatsCopy.theKeychainIsSilentAloud
        case .hatsWaitForARenewedLogin:
            return HatsCopy.aRenewedLoginIsNotSavedAloud
        case .nowhereToGoAtALimit(let limit, _):
            return HatsCopy.nowhereToGoAloud(limit: limit)
        case .loginEnded(let login, _):
            return HatsCopy.loginEndedAloud(of: login.title)
        }
    }

    func text(hat: String, now: Date, timeZone: TimeZone = .current) -> (String, String) {
        switch self {
        case .willSwitchWhenItCan: return HatsCopy.cannotReadTheUsage(of: hat)
        case .unreadableAndPutOnByHand: return HatsCopy.getCannotReadTheUsageOfAHatPutOnByHand(hat)
        case .hatsWaitForTheKeychain: return HatsCopy.cannotSwitchBecauseOfTheKeychain(from: hat)
        case .hatsWaitForARenewedLogin: return HatsCopy.cannotSwitchBecauseOfARenewedLogin(from: hat)
        case .nowhereFreshToGo: return HatsCopy.cannotReadTheUsageAndHasNowhereToGo(of: hat)
        case .everyOtherHatIsSpent: return HatsCopy.cannotReadTheUsageAndTheOthersAreSpent(of: hat)
        case .everyOtherHatIsSpentOrOnVacation(let away):
            return HatsCopy.getUnreadableAndSpentOrOnVacation(of: hat, onVacation: away)
        case .unreadableAndOthersAreOnVacation(let away):
            return HatsCopy.getCannotReadTheUsageAndTheOthersAreOnVacation(of: hat, onVacation: away)
        case .unreadableAndStranded(let by):
            return HatsCopy.cannotReadTheUsage(of: hat, strandedBy: by)
        case .nowhereToGoAtALimit(let limit, let by):
            return HatsCopy.nowhereToGo(
                of: hat,
                limit: limit,
                strandedBy: by,
                now: now,
                timeZone: timeZone
            )
        case .loginEnded(let login, let then):
            return HatsCopy.loginEnded(
                of: login.title,
                then: then,
                now: now,
                timeZone: timeZone
            )
        }
    }
}

struct WhatTheWearTookAway: Equatable {
    let warning: AutoSwitchWarning?
    let announced: AutoSwitchWarning?
    let pollsLanded: Int
    let wearing: String?

    func isStillTheWorldToPutBack(pollsLanded: Int, wearing: String?) -> Bool {
        guard self.pollsLanded == pollsLanded else { return false }

        return self.wearing == wearing
    }
}

struct AutoSwitchWarningChange: Equatable {
    let keeps: AutoSwitchWarning?
    let remembers: AutoSwitchWarning?
    let redraws: Bool
    let announces: Bool

    static func of(
        _ incoming: AutoSwitchWarning?,
        held: AutoSwitchWarning?,
        announced: AutoSwitchWarning?,
        notifies: Bool
    ) -> AutoSwitchWarningChange {
        let says = isWorthSaying(incoming, after: announced, notifies: notifies)

        return AutoSwitchWarningChange(
            keeps: incoming,
            remembers: remembered(incoming, announced: announced, saying: says),
            redraws: held != incoming,
            announces: says
        )
    }

    private static func isWorthSaying(
        _ incoming: AutoSwitchWarning?,
        after announced: AutoSwitchWarning?,
        notifies: Bool
    ) -> Bool {
        guard let incoming, notifies, !incoming.isAboutAnEndedLogin else { return false }

        return !AutoSwitchWarning.isTheSameEpisode(announced, as: incoming)
    }

    private static func remembered(
        _ incoming: AutoSwitchWarning?,
        announced: AutoSwitchWarning?,
        saying: Bool
    ) -> AutoSwitchWarning? {
        guard incoming != nil else { return nil }

        return saying ? incoming : announced
    }
}
