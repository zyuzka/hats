import Foundation

final class LoginOperation {
    static let mostQuestions = 4

    var claimed: [String] = []
    private var hats: Set<String>
    private let mustStillHold: () throws -> Void
    private var names: [StatedName] = []
    private var profiles: [String: ProfileFetch] = [:]
    private var used: Set<String> = []
    private var sessionSlots: [String]??
    private var storedBefore: [String: Data] = [:]
    private var lines: Set<String> = []
    private var asked = 0

    init(among hats: [Account], requiring mustStillHold: @escaping () throws -> Void) {
        self.hats = Set(hats.map(\.id))
        self.mustStillHold = mustStillHold
    }

    func take(_ answer: ClaudeAnswer) {
        switch answer {
        case .name(let name): names.append(name)
        case .profile(let answer, let accessToken): profiles[accessToken] = answer
        case .sessionSlots(let slots): sessionSlots = .some(slots)
        }
    }

    func canAskAgain() -> Bool {
        asked += 1

        return asked <= Self.mostQuestions
    }

    func getName(in configuration: CLIConfiguration) throws -> StatedName {
        guard let name = names.first(where: { $0.configuration == configuration }) else {
            throw ClaudeQuestion.name(configuration)
        }

        return name
    }

    func hasAnAnswer(about accessToken: String) -> Bool { profiles[accessToken] != nil }

    func findProfile(of accessToken: String) -> ProfileFetch? {
        used.insert(accessToken)

        return profiles[accessToken]
    }

    func startOver() { used = [] }

    func requireStillWanted() throws { try mustStillHold() }

    func requireNothingMissed(among now: [Account]) throws {
        guard Set(now.map(\.id)) == hats else { throw SwitchError.hatsChangedDuringTheCheck }
        guard used.isSuperset(of: profiles.keys) else { throw SwitchError.liveChangedDuringTheCheck }
    }

    func noteAdded(_ hat: Account) { hats.insert(hat.id) }

    func getSessionSlots() throws -> [String]? {
        guard let sessionSlots else { throw ClaudeQuestion.sessionSlots }

        return sessionSlots
    }

    func requireStored(_ login: Data, in slot: String) throws {
        guard storedBefore[slot] ?? login == login else { throw SwitchError.liveChangedDuringTheCheck }
    }

    func noteStored(_ login: Data, in slot: String) { storedBefore[slot] = login }

    func isNew(_ operation: String, _ details: [String: String]) -> Bool {
        lines.insert(([operation] + details.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" })
            .joined(separator: "\n")).inserted
    }
}
