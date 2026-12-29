import Foundation

extension AutoSwitchPolicy {
    static let lowNumberLastsFor: TimeInterval = 15 * 60

    func getReadingsForChoosing(
        _ readings: [String: UsageReading],
        roomSeenAt: [String: Date],
        at now: Date
    ) -> [String: UsageReading] {
        readings.filter { id, reading in
            guard !reading.isWithoutLimits else { return true }
            guard crossedLimits(in: reading).isEmpty else {
                return !runningLimits(in: reading, at: now).isEmpty
            }

            return isYoung(roomSeenAt[id], at: now)
        }
    }

    func getBlindnessWithoutOldAnswers(
        _ blindness: UsageBlindness,
        roomSeenAt: [String: Date],
        at now: Date
    ) -> UsageBlindness {
        var young = blindness
        young.fresh = blindness.fresh.filter { isYoung(roomSeenAt[$0], at: now) }

        return young
    }

    private func isYoung(_ seenAt: Date?, at now: Date) -> Bool {
        seenAt.map { now.timeIntervalSince($0) <= Self.lowNumberLastsFor } ?? true
    }

    func runningLimits(in reading: UsageReading, at now: Date) -> [(UsageLimit, UsageWindow)] {
        crossedLimits(in: reading).filter { !$0.1.hasReset(by: now) }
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
