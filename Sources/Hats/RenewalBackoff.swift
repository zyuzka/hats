import Foundation

struct TokenWait: Equatable {
    let fingerprint: String
    let until: Date

    func isHoldingBack(_ login: SeenLogin, at now: Date) -> Bool {
        login.fingerprint == fingerprint && now < until
    }
}

struct RenewalBackoff: Equatable {
    static let longestWaitInPolls = 12
    static let longestWaitOfTheWornHat: TimeInterval = 10 * 60
    static let earlyByAPartOfAPoll = 0.1

    private var consecutiveFailures: [String: Int] = [:]
    private var notBefore: [String: Date] = [:]

    static func pollsToWait(after failures: Int) -> Int {
        guard failures > 0 else { return 0 }
        let doubled = 1 << min(failures - 1, 16)

        return min(doubled, longestWaitInPolls)
    }

    static func pollsToWait(
        after failures: Int,
        pollingEvery interval: TimeInterval,
        isWorn: Bool
    ) -> Int {
        let polls = pollsToWait(after: failures)
        guard isWorn, interval > 0 else { return polls }

        return min(polls, max(1, Int(longestWaitOfTheWornHat / interval)))
    }

    func allows(_ id: String, at now: Date) -> Bool {
        guard let until = notBefore[id] else { return true }

        return until <= now
    }

    func allowing<Ids: Sequence>(_ ids: Ids, at now: Date) -> Set<String> where Ids.Element == String {
        Set(ids.filter { allows($0, at: now) })
    }

    mutating func failed(
        _ id: String,
        at now: Date,
        pollingEvery interval: TimeInterval,
        isWorn: Bool = false
    ) {
        let failures = (consecutiveFailures[id] ?? 0) + 1
        consecutiveFailures[id] = failures
        let polls = Self.pollsToWait(
            after: failures,
            pollingEvery: interval,
            isWorn: isWorn
        )
        notBefore[id] = now.addingTimeInterval(interval * (TimeInterval(polls) - Self.earlyByAPartOfAPoll))
    }

    mutating func succeeded(_ id: String) {
        consecutiveFailures.removeValue(forKey: id)
        notBefore.removeValue(forKey: id)
    }

    mutating func keep(_ ids: Set<String>) {
        consecutiveFailures = consecutiveFailures.filter { ids.contains($0.key) }
        notBefore = notBefore.filter { ids.contains($0.key) }
    }
}
