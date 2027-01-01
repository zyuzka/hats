import Foundation

struct HatOfAnotherOrganization: Equatable {
    let id: String
    let title: String
    let isKnownToHaveRoom: Bool
}

extension AutoSwitchPolicy {
    private static let untilTheLimitItself = AutoSwitchPolicy(
        isOn: true,
        sessionThresholdPercent: 100,
        weeklyThresholdPercent: 100
    )

    static func findHatsWithRoom(
        among hats: [String],
        titles: [String: String],
        readings: [String: UsageReading],
        roomSeenAt: [String: Date],
        at now: Date
    ) -> [HatOfAnotherOrganization] {
        let policy = untilTheLimitItself
        let known = policy.getReadingsForChoosing(
            readings,
            roomSeenAt: roomSeenAt,
            at: now
        )
        let withRoom = hats.filter { policy.room(for: $0, readings: known) == .free }
        let perhaps = hats.filter { policy.room(for: $0, readings: known) == .unknown }

        return (withRoom.isEmpty ? perhaps : withRoom).map {
            HatOfAnotherOrganization(id: $0, title: titles[$0] ?? $0, isKnownToHaveRoom: !withRoom.isEmpty)
        }
    }

    func nameHatsOfAnotherOrganization(
        in decision: AutoSwitchDecision,
        world: AutoSwitchWorld,
        at now: Date
    ) -> AutoSwitchDecision {
        guard !world.notAllowed.isEmpty, case .nowhereToGo(.atALimit(let limit, _)) = decision else { return decision }
        let others = candidates(after: world.wearing, among: world.notAllowed)
        let withRoom = Self.findHatsWithRoom(
            among: others,
            titles: world.titles,
            readings: world.readings,
            roomSeenAt: world.roomSeenAt,
            at: now
        )
        guard withRoom.isEmpty else {
            return .nowhereToGo(.atALimit(limit, .othersAreOfAnotherOrganization(withRoom)))
        }
        let by = strandedBy(
            after: world.wearing,
            among: world.eligible + others,
            blocked: world.blocked,
            onVacation: world.onVacation,
            readings: getReadingsForChoosing(
                world.readings,
                roomSeenAt: world.roomSeenAt,
                at: now
            ),
            at: now
        )

        return .nowhereToGo(.atALimit(limit, by))
    }
}

extension AutoSwitchDeadEnd.StrandedBy {
    var hatsOfAnotherOrganization: [HatOfAnotherOrganization] {
        guard case .othersAreOfAnotherOrganization(let hats) = withoutThoseWithNoLimits else { return [] }

        return hats
    }
}

extension CodexAutoSwitch {
    static func findNotAllowed(in rows: [HatRowState], allowed: CodexSwitchScope) -> Set<String> {
        let worn = rows.first(where: \.isWearing).map { CodexMember(hat: $0.id, organization: $0.codexOrganization) }

        return Set(rows.filter { row in
            !row.isWearing && !allowed.allowsGoing(
                from: worn,
                to: CodexMember(hat: row.id, organization: row.codexOrganization)
            )
        }.map(\.id))
    }
}
