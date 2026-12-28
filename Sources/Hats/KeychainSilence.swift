import Foundation

enum KeychainCall: Equatable {
    case read
    case write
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
        let item = Self.getOwnName(of: item)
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
        let item = Self.getOwnName(of: item)
        episodes[item]?[call] = nil
        answers[item, default: [:]][call] = max(moment, answers[item]?[call] ?? moment)
    }

    func notePersonsRead(of item: String, at moment: Date) {
        for call in [KeychainCall.read, .write] {
            noteAnswer(
                of: item,
                to: call,
                at: moment
            )
        }
    }

    private static func getOwnName(of item: String) -> String {
        let prefix = Keychain.stagingName(for: "")

        return item.hasPrefix(prefix) ? String(item.dropFirst(prefix.count)) : item
    }

    func getEpisodes(of item: String) -> [KeychainCall: Episode] {
        lock.lock()
        defer { lock.unlock() }

        return episodes[item] ?? [:]
    }
}
