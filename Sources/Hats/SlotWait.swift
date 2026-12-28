import Foundation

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
        let isLive = Keychain.route(for: slot) == .claudeCodeLive

        return silence.getEpisodes(of: slot).values.contains {
            $0.startedAt >= start && now < getEnd(of: $0, isLive: isLive)
        }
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
        if silence.getEpisodes(of: slot)[.read] != nil { return true }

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
    var hatsWithAnUnstoredLogin: Set<String> = []

    func getReachable(_ eligible: [String], wearing: String?) -> [String] {
        guard !isLiveSlotSilent, !(wearing.map(waitingHats.contains) ?? false) else { return [] }

        return eligible.filter { !waitingHats.contains($0) && !hatsWithAnUnstoredLogin.contains($0) }
    }

    static let answering = KeychainStanding(isLiveSlotSilent: false, waitingHats: [])
}
