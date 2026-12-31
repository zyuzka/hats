import Foundation
@testable import Hats

final class FakeSlots {
    static let live = "Claude Code-credentials"
    var contents: [String: Data]
    var readFailures: Set<String> = []
    var failReadsAfter: Int?
    let silence = KeychainSilence()
    var silentReads: Set<String> = []
    var answersBeforeTheSilence: [String: Int] = [:]
    var reads: [String] = []
    var whenSilent: () -> Void = {}
    var writeFailures: Set<String> = []
    var renewals: [(refreshToken: String, scopes: [String])] = []
    var writes: [(service: String, data: Data)] = []
    var usedTokens: [String] = []
    var profiles: [String: ProfileFetch] = [:]
    var questionsAboutTheOwner: [String] = []
    var questionsOnMain = 0
    var answer: Renewal = .failed("no answer staged")
    var movesTo: [String: Data] = [:]
    var swallowsWrites = false
    var sessionSlots: (() -> [String]?)?
    var logged: [(operation: String, details: [String: String])] = []
    private var readCounts: [String: Int] = [:]

    init(_ contents: [String: Data]) { self.contents = contents }

    static func findConfiguration(ofTheItem slot: String) -> CLIConfiguration? {
        [[:], ["CLAUDE_CONFIG_DIR": "/tmp/alt"]]
            .map {
                CLIConfiguration(
                    variables: $0,
                    source: .ourOwn,
                    home: "/fake-home"
                )
            }
            .first { $0.credentialService == slot }
    }

    func world(now: Date, liveSlot: String? = FakeSlots.live) -> UsageWorld {
        UsageWorld(
            configuration: { liveSlot.flatMap(Self.findConfiguration) },
            sessionSlots: { [unowned self] in
                if let sessionSlots { return sessionSlots() }

                return liveSlot.map { [$0] }
            },
            read: { [unowned self] service in
                self.reads.append(service)
                if self.silentReads.contains(service), self.answersBeforeTheSilence[service, default: 0] <= 0 {
                    self.silence.noteSilence(
                        of: service,
                        during: .read,
                        startedAt: now
                    )
                    self.whenSilent()
                    throw KeychainUnanswered(operation: "read \(service)", seconds: 60)
                }
                self.answersBeforeTheSilence[service, default: 0] -= 1
                self.silence.noteAnswer(
                    of: service,
                    to: .read,
                    at: now
                )
                if self.readFailures.contains(service) {
                    throw KeychainError(operation: "read \(service)", detail: "interaction not allowed")
                }
                self.readCounts[service, default: 0] += 1
                if let after = self.failReadsAfter, self.readCounts[service, default: 0] > after {
                    throw KeychainError(operation: "read \(service)", detail: "interaction not allowed")
                }
                if self.readCounts[service] == 2, let moved = self.movesTo[service] { return moved }

                return self.contents[service]
            },
            write: { [unowned self] service, data in
                self.writes.append((service, data))
                if self.writeFailures.contains(service) {
                    throw KeychainError(operation: "write \(service)", detail: "the keychain is locked")
                }
                guard !self.swallowsWrites else { return }
                self.contents[service] = data
                self.silence.noteAnswer(
                    of: service,
                    to: .write,
                    at: now
                )
            },
            renew: { [unowned self] refreshToken, scopes in
                self.renewals.append((refreshToken, scopes))

                return self.answer
            },
            usage: { [unowned self] token in
                self.usedTokens.append(token)

                return .reading(UsageReading(session: UsageWindow(used: 7, limit: 100, resetsAt: nil),
                                             weekly: nil))
            },
            profile: { [unowned self] token in
                self.questionsAboutTheOwner.append(token)
                if Thread.isMainThread { self.questionsOnMain += 1 }

                return self.profiles[token] ?? .unreachable
            },
            now: { now },
            log: { [unowned self] operation, details in self.logged.append((operation, details)) },
            mustWait: { [silence] in
                SlotWait(silence: silence, interval: SlotWait.usualInterval).mustWait(
                    $0,
                    at: now,
                    since: .distantPast
                )
            },
            measure: { Keychain.measure(service: $0, account: "me", login: $1) }
        )
    }
}

func credential(access: String = "a-1",
                expiresAt: Double?,
                refresh: String? = "r-1",
                refreshExpiresAt: Double? = nil) -> Data {
    var oauth: [String: Any] = ["accessToken": access]
    if let expiresAt { oauth["expiresAt"] = expiresAt }
    if let refresh { oauth["refreshToken"] = refresh }
    if let refreshExpiresAt { oauth["refreshTokenExpiresAt"] = refreshExpiresAt }

    return (try? JSONSerialization.data(withJSONObject: ["claudeAiOauth": oauth], options: .sortedKeys)) ?? Data()
}

func milliseconds(_ date: Date) -> Double { date.timeIntervalSince1970 * 1000 }
