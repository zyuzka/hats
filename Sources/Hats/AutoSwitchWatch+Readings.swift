import Foundation

extension AutoSwitchWatch {
    static func readingsAfterAPoll(
        _ existing: [String: UsageReading],
        keeping ids: Set<String>,
        batch: Batch
    ) -> [String: UsageReading] {
        existing.kept(for: ids)
            .filter { batch.troubles[$0.key]?.keepsAnEarlierReading ?? true }
            .merging(batch.readings) { _, new in new }
    }

    static func getWeeklyEverRead(
        _ existing: Set<String>,
        keeping ids: Set<String>,
        batch: Batch
    ) -> Set<String> {
        existing.intersection(ids).union(batch.readings.filter { $0.value.weekly != nil }.keys)
    }

    static func noteOutcomes(into backoff: inout RenewalBackoff,
                             batch: Batch,
                             every interval: TimeInterval,
                             at now: Date) {
        for id in batch.renewals.keys { backoff.succeeded(id) }
        for id in batch.readings.keys where !batch.waiting.contains(id) { backoff.succeeded(id) }
        for (id, trouble) in batch.troubles {
            guard case .renewalFailed = trouble else { continue }
            backoff.failed(id, at: now, pollingEvery: interval)
        }
        for id in batch.waiting {
            backoff.failed(
                id,
                at: now,
                pollingEvery: interval,
                isWorn: batch.logins[id]?.isWorn ?? false
            )
        }
    }

    func noteInTheJournal(_ found: [String: LiveLoginTooLarge]) {
        for (id, size) in found {
            journaling("usage.loginTooLarge", [
                "hat": String(id.prefix(8)),
                "bytes": String(size.loginBytes),
                "commandBytes": String(size.commandBytes),
            ])
        }
    }

    static func shape(_ hats: Hats) -> [String] { hats.map { "\($0.id):\($0.isWearing)" } }
}
