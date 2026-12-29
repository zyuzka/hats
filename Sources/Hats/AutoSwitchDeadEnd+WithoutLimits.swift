import Foundation

extension AutoSwitchDecision {
    func naming(_ hats: [HatWithoutLimits]) -> AutoSwitchDecision {
        guard case .nowhereToGo(let deadEnd) = self else { return self }

        return .nowhereToGo(deadEnd.naming(hats))
    }
}

extension AutoSwitchDeadEnd {
    func naming(_ hats: [HatWithoutLimits]) -> AutoSwitchDeadEnd {
        switch self {
        case .noFreshReading, .unreadableAndOthersAreOnVacation: return self
        case .unreadableAndStranded(let by): return .unreadableAndStranded(by.naming(hats))
        case .atALimit(let limit, let by): return .atALimit(limit, by.naming(hats))
        case .loginEnded(let login, let by): return .loginEnded(login, by.naming(hats))
        }
    }
}

extension AutoSwitchDeadEnd.StrandedBy {
    func naming(_ hats: [HatWithoutLimits]) -> AutoSwitchDeadEnd.StrandedBy {
        hats.isEmpty ? self : .othersHaveNoLimits(hats, besides: self)
    }

    var withoutThoseWithNoLimits: AutoSwitchDeadEnd.StrandedBy {
        guard case .othersHaveNoLimits(_, let besides) = self else { return self }

        return besides
    }

    var hatsWithoutLimits: [HatWithoutLimits] {
        guard case .othersHaveNoLimits(let hats, _) = self else { return [] }

        return hats
    }
}

extension AutoSwitchWarning {
    var strandedBy: AutoSwitchDeadEnd.StrandedBy? {
        switch self {
        case .nowhereToGoAtALimit(_, let by), .unreadableAndStranded(let by): return by
        case .loginEnded(_, let then): return then.strandedBy
        case .willSwitchWhenItCan, .hatsWaitForTheKeychain, .hatsWaitForARenewedLogin, .nowhereFreshToGo,
             .unreadableAndPutOnByHand,
             .everyOtherHatIsSpent, .everyOtherHatIsSpentOrOnVacation, .unreadableAndOthersAreOnVacation:
            return nil
        }
    }
}
