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
    private var answers: [String: [KeychainCall: Date]] = [:]

    func noteSilence(
        of item: String,
        during call: KeychainCall,
        startedAt: Date
    ) {
        lock.lock()
        defer { lock.unlock() }
        if let answeredAt = answers[item]?[call], startedAt < answeredAt { return }
        let earlier = episodes[item]?[call]
        episodes[item, default: [:]][call] = Episode(
            startedAt: max(startedAt, earlier?.startedAt ?? startedAt),
            count: (earlier?.count ?? 0) + 1
        )
    }

    func noteAnswer(
        of item: String,
        to call: KeychainCall,
        at moment: Date
    ) {
        lock.lock()
        defer { lock.unlock() }
        for name in call == .read ? Keychain.getBothNames(of: item) : [item] {
            episodes[name]?[call] = nil
            answers[name, default: [:]][call] = max(moment, answers[name]?[call] ?? moment)
        }
    }

    func notePersonsRead(of item: String, at moment: Date) {
        for name in Keychain.getBothNames(of: item) {
            for call in [KeychainCall.read, .write] {
                noteAnswer(
                    of: name,
                    to: call,
                    at: moment
                )
            }
        }
    }

    func getEpisodes(of item: String) -> [KeychainCall: Episode] {
        lock.lock()
        defer { lock.unlock() }

        return episodes[item] ?? [:]
    }
}
