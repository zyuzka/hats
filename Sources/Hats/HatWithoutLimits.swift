import Foundation

struct HatWithoutLimits: Equatable {
    let id: String
    let title: String
    var needsSignIn = false
}

struct HatsWithoutLimits: Equatable {
    private(set) var ids: Set<String> = []

    mutating func note(
        _ readings: [String: UsageReading],
        ownerships: [String: LoginOwnership],
        among hats: Set<String>
    ) {
        for (id, reading) in readings where ownerships[id]?.isOfAnotherAccount != true {
            if reading.isWithoutLimits {
                ids.insert(id)
            } else if ownerships[id]?.isUnanswered != true {
                ids.remove(id)
            }
        }
        ids.formIntersection(hats)
    }

    func adding(to readings: [String: UsageReading]) -> [String: UsageReading] {
        readings.merging(ids.map { ($0, .withoutLimits) }) { _, known in known }
    }
}

extension UsageReading {
    static let withoutLimits = UsageReading(session: nil, weekly: nil)

    var isWithoutLimits: Bool { !hasAnyWindow }

    static func hasNoLimits(_ payload: [String: Any]) -> Bool {
        guard payload["five_hour"] is NSNull, payload["seven_day"] is NSNull,
              let extra = payload["extra_usage"] as? [String: Any], isTrue(extra["is_enabled"])
        else { return false }
        let others = payload.filter { $0.key != "extra_usage" }.values
        guard !others.contains(where: { ($0 as? [String: Any])?["utilization"] != nil }) else { return false }
        guard let limits = payload["limits"], !(limits is NSNull) else { return true }

        return (limits as? [Any])?.isEmpty == true
    }

    static func isTrue(_ value: Any?) -> Bool { isFlag(value, true) }

    static func isFlag(_ value: Any?, _ expected: Bool) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }

        return number.boolValue == expected
    }
}

extension CodexUsageFetch {
    static func hasNoLimits(_ payload: [String: Any]) -> Bool {
        guard let limits = payload["rate_limit"], hasCredits(payload["credits"]) else { return false }
        guard !(limits is NSNull) else { return true }
        guard let limits = limits as? [String: Any],
              limits["limit_reached"] == nil || UsageReading.isFlag(limits["limit_reached"], false),
              limits["allowed"] == nil || UsageReading.isTrue(limits["allowed"]) else { return false }

        return families.allSatisfy { limits[$0] is NSNull }
    }

    private static func hasCredits(_ value: Any?) -> Bool {
        guard let credits = value as? [String: Any] else { return false }

        return UsageReading.isTrue(credits["has_credits"]) || UsageReading.isTrue(credits["unlimited"])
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
        let blocked = Dictionary(world.blocked.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })

        return candidates(after: world.wearing, among: world.eligible + world.notAllowed + world.blocked.map(\.id))
            .filter { room(for: $0, readings: world.readings) == .withoutLimits }
            .map {
                HatWithoutLimits(
                    id: $0,
                    title: world.titles[$0] ?? blocked[$0] ?? $0,
                    needsSignIn: blocked[$0] != nil
                )
            }
    }
}
