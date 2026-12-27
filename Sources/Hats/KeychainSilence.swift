import Foundation

enum KeychainCall: Equatable {
    case read
    case write
    case cleanUp
}

final class KeychainSilence {
    struct Episode: Equatable {
        let startedAt: Date
        let count: Int
    }

    static let shared = KeychainSilence()

    private let lock = NSLock()
    private var episodes: [String: [KeychainCall: Episode]] = [:]

    func noteSilence(
        of item: String,
        during call: KeychainCall,
        startedAt: Date
    ) {
        lock.lock()
        defer { lock.unlock() }
        let earlier = episodes[item]?[call]
        episodes[item, default: [:]][call] = Episode(
            startedAt: max(startedAt, earlier?.startedAt ?? startedAt),
            count: (earlier?.count ?? 0) + 1
        )
    }

    func noteAnswer(of item: String, to call: KeychainCall) {
        lock.lock()
        defer { lock.unlock() }
        episodes[item]?[call] = nil
    }

    func notePersonsRead(of item: String) {
        for call in [KeychainCall.read, .write] { noteAnswer(of: item, to: call) }
    }

    func getEpisodes(of item: String) -> [KeychainCall: Episode] {
        lock.lock()
        defer { lock.unlock() }

        return episodes[item] ?? [:]
    }
}

struct SlotWait {
    static let usualInterval: TimeInterval = 300
    static let fewestPolls = 2

    let silence: KeychainSilence
    let interval: TimeInterval

    func mustWait(
        _ slot: String,
        at now: Date,
        since start: Date
    ) -> Bool {
        hasToWait(
            slot,
            after: [.read, .write],
            at: now,
            since: start
        )
    }

    func mustWaitToCleanUp(_ slot: String, at now: Date) -> Bool {
        hasToWait(
            slot,
            after: [.read, .write, .cleanUp],
            at: now,
            since: .distantPast
        )
    }

    private func hasToWait(
        _ slot: String,
        after calls: [KeychainCall],
        at now: Date,
        since start: Date
    ) -> Bool {
        let isLive = Keychain.route(for: slot) == .claudeCodeLive
        let episodes = [slot, Keychain.stagingName(for: slot)].flatMap { name in
            let episodes = silence.getEpisodes(of: name)
            return calls.compactMap { episodes[$0] }
        }

        return episodes.contains { $0.startedAt >= start && now < getEnd(of: $0, isLive: isLive) }
    }

    func findWaiting(
        _ ids: [String],
        slot: (String) -> String,
        at now: Date
    ) -> Set<String> {
        Set(ids.filter {
            mustWait(
                slot($0),
                at: now,
                since: .distantPast
            )
        })
    }

    func isSilent(_ slot: String, at now: Date) -> Bool {
        let names = [slot, Keychain.stagingName(for: slot)]
        if names.contains(where: { silence.getEpisodes(of: $0)[.read] != nil }) { return true }

        return mustWait(
            slot,
            at: now,
            since: .distantPast
        )
    }

    private func getEnd(of episode: KeychainSilence.Episode, isLive: Bool) -> Date {
        let polls = max(Self.fewestPolls, RenewalBackoff.pollsToWait(
            after: episode.count,
            pollingEvery: interval,
            isWorn: isLive
        ))

        return episode.startedAt.addingTimeInterval(
            interval * (TimeInterval(polls) - RenewalBackoff.earlyByAPartOfAPoll)
        )
    }
}

struct KeychainStanding: Equatable {
    let isLiveSlotSilent: Bool
    let waitingHats: Set<String>

    func getReachable(_ eligible: [String]) -> [String] {
        isLiveSlotSilent ? [] : eligible.filter { !waitingHats.contains($0) }
    }

    static let answering = KeychainStanding(isLiveSlotSilent: false, waitingHats: [])
}
