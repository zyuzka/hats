import Foundation

extension AutoSwitchPolicy {
    static let lowNumberLastsFor: TimeInterval = 15 * 60

    func getReadingsForChoosing(
        _ readings: [String: UsageReading],
        roomSeenAt: [String: Date],
        wearing: String?,
        at now: Date
    ) -> [String: UsageReading] {
        let wornHasReset = wearing
            .flatMap { readings[$0] }
            .map { hasEveryCrossedWindowReset(in: $0, at: now) } ?? false

        return readings.filter { id, reading in
            guard crossedLimits(in: reading).isEmpty else {
                return wornHasReset || !hasEveryCrossedWindowReset(in: reading, at: now)
            }

            return roomSeenAt[id].map { now.timeIntervalSince($0) <= Self.lowNumberLastsFor } ?? true
        }
    }

    private func hasEveryCrossedWindowReset(in reading: UsageReading, at now: Date) -> Bool {
        let crossed = crossedLimits(in: reading)

        return !crossed.isEmpty && crossed.allSatisfy { $0.1.resetsAt.map { $0 <= now } ?? false }
    }

    func nextHat(
        after wearing: String?,
        among eligible: [String],
        readings: [String: UsageReading],
        roomSeenAt: [String: Date],
        at now: Date
    ) -> String? {
        let known = getReadingsForChoosing(
            readings,
            roomSeenAt: roomSeenAt,
            wearing: wearing,
            at: now
        )

        return nextHat(
            after: wearing,
            among: eligible,
            readings: known
        )
    }
}

extension AutoSwitchEngine {
    static func getRoomSeenAt(in rows: [HatRowState]) -> [String: Date] {
        Dictionary(
            rows.compactMap { row in row.roomSeenAt.map { (row.id, $0) } },
            uniquingKeysWith: { _, last in last }
        )
    }
}
