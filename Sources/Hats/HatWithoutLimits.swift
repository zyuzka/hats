import Foundation

struct HatWithoutLimits: Equatable {
    let id: String
    let title: String
}

extension UsageReading {
    static let withoutLimits = UsageReading(session: nil, weekly: nil)

    var isWithoutLimits: Bool { !hasAnyWindow }

    static func hasNoLimits(_ payload: [String: Any]) -> Bool {
        guard payload["five_hour"] is NSNull, payload["seven_day"] is NSNull,
              let extra = payload["extra_usage"] as? [String: Any], extra["is_enabled"] as? Bool == true
        else { return false }
        let others = payload.filter { $0.key != "extra_usage" }.values
        guard !others.contains(where: { ($0 as? [String: Any])?["utilization"] != nil }) else { return false }
        guard let limits = payload["limits"], !(limits is NSNull) else { return true }

        return (limits as? [Any])?.isEmpty == true
    }
}

extension CodexUsageFetch {
    static func hasNoLimits(_ payload: [String: Any]) -> Bool {
        guard let limits = payload["rate_limit"] else { return false }
        guard !(limits is NSNull) else { return true }
        guard let limits = limits as? [String: Any],
              limits["limit_reached"] as? Bool != true, limits["allowed"] as? Bool != false else { return false }

        return families.allSatisfy { limits[$0] is NSNull }
    }
}

extension AutoSwitchPolicy {
    func getCandidatesWithLimits(
        after wearing: String?,
        among eligible: [String],
        readings: [String: UsageReading]
    ) -> [String] {
        candidates(after: wearing, among: eligible).filter { room(for: $0, readings: readings) != .withoutLimits }
    }

    func findHatsWithoutLimits(in world: AutoSwitchWorld) -> [HatWithoutLimits] {
        candidates(after: world.wearing, among: world.eligible)
            .filter { room(for: $0, readings: world.readings) == .withoutLimits }
            .map { HatWithoutLimits(id: $0, title: world.titles[$0] ?? $0) }
    }
}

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
             .everyOtherHatIsSpent, .everyOtherHatIsSpentOrOnVacation, .unreadableAndOthersAreOnVacation:
            return nil
        }
    }
}
