import Foundation

struct CodexLimitReached: Equatable {
    let worn: String
    let passedOver: [HatWithoutLimits]
    let notAllowed: [CodexTicket]

    func findHatsWithRoom(in rows: [HatRowState], at now: Date) -> [HatOfAnotherOrganization] {
        AutoSwitchPolicy.untilTheLimitItself.findHatsWithRoom(
            among: notAllowed.map(\.id),
            titles: Dictionary(notAllowed.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first }),
            readings: CodexAutoSwitch.readings(of: rows, at: now),
            roomSeenAt: AutoSwitchEngine.getRoomSeenAt(in: rows),
            at: now
        )
    }
}

struct CodexRoomNotices: Equatable {
    private var hats: Set<String> = []
    private var toldAt: Date?

    mutating func shouldTell(about named: [HatOfAnotherOrganization], at now: Date) -> Bool {
        let named = Set(named.map(\.id))
        if let toldAt, now.timeIntervalSince(toldAt) < CodexGatewayDesk.allAtLimitQuiet,
           !hats.isDisjoint(with: named) { return false }
        hats = named
        toldAt = now

        return true
    }
}
