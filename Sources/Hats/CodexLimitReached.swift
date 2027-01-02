import Foundation

struct CodexLimitReached: Equatable {
    let refusedBy: String
    let worn: String
    let hasMoved: Bool
    let passedOver: [HatWithoutLimits]
    let notAllowed: [CodexTicket]

    func withoutGoneHats(in rows: [HatRowState]) -> CodexLimitReached {
        let left = Set(rows.filter { !$0.isSkippedByTheSwitch }.map(\.id))

        return CodexLimitReached(
            refusedBy: refusedBy,
            worn: worn,
            hasMoved: hasMoved,
            passedOver: passedOver.filter { left.contains($0.id) },
            notAllowed: notAllowed.filter { left.contains($0.id) }
        )
    }

    func findHatsWithRoom(in rows: [HatRowState], at now: Date) -> [HatOfAnotherOrganization] {
        AutoSwitchPolicy.findHatsWithRoom(
            among: notAllowed.map(\.id),
            titles: Dictionary(notAllowed.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first }),
            readings: CodexAutoSwitch.readings(of: rows, at: now),
            roomSeenAt: AutoSwitchEngine.getRoomSeenAt(in: rows),
            at: now
        )
    }
}

struct CodexRoomNotices: Equatable {
    private var toldAt: [String: Date] = [:]

    mutating func shouldTell(about named: [HatOfAnotherOrganization], at now: Date) -> Bool {
        let wasToldJustNow = named.contains { hat in
            toldAt[hat.id].map { now.timeIntervalSince($0) < CodexGatewayDesk.allAtLimitQuiet } ?? false
        }
        guard !wasToldJustNow else { return false }
        for hat in named { toldAt[hat.id] = now }

        return true
    }
}
