import Foundation

final class LoginOperation {
    static let mostQuestions = 4
    static let mostRenewalWaits = 3

    var claimed: [String] = []
    var consent: LoginConsent?
    var isConsentUsed = false
    var hatLeft: String?
    let hatsBefore: [String]
    var needed: Set<String> = []
    private var hats: Set<String>
    private let mustStillHold: () throws -> Void
    private var names: [StatedName] = []
    private var profiles: [String: ProfileFetch] = [:]
    private var provenOwners: [String: ProfileFetch] = [:]
    private var used: Set<String> = []
    private var sessionSlots: [String]??
    private var stored: [String: Data?] = [:]
    private var unreadBeforeTheQuestion: Set<String> = []
    private var unreadInThisPass: Set<String> = []
    private var lines: Set<String> = []
    private var asked = 0
    private var renewalWaits: [RenewalWait] = []

    init(among hats: [Account], requiring mustStillHold: @escaping () throws -> Void) {
        hatsBefore = hats.map(\.id)
        self.hats = Set(hatsBefore)
        self.mustStillHold = mustStillHold
    }

    func take(_ answer: ClaudeAnswer) {
        switch answer {
        case .name(let name): names.append(name)
        case .profile(let answer, let accessToken): profiles[accessToken] = answer
        case .sessionSlots(let slots): sessionSlots = .some(slots)
        case .renewal(let wait):
            renewalWaits.append(wait)
            if wait.hasEnded { forgetTheAnswers() }
        }
    }

    private func forgetTheAnswers() {
        names = []
        provenOwners.merge(profiles.filter { $0.value.identity != nil }) { $1 }
        profiles = [:]
        used = []
        sessionSlots = nil
        asked = 0
    }

    func findTimeToWait(within limit: TimeInterval) -> TimeInterval? {
        let left = limit - renewalWaits.reduce(0) { $0 + $1.seconds }

        return left > 0 && renewalWaits.count < Self.mostRenewalWaits ? left : nil
    }

    func noteTheOutgoingIsStored() { consent = nil }

    func canAsk(_ question: ClaudeQuestion) -> Bool {
        if case .renewal = question { return true }
        asked += 1

        return asked <= Self.mostQuestions
    }

    func getName(in configuration: CLIConfiguration) throws -> StatedName {
        guard let name = names.first(where: { $0.configuration == configuration }) else {
            throw ClaudeQuestion.name(configuration)
        }

        return name
    }

    var stateFiles: [URL] { names.compactMap(\.facts.stateFile) }

    func hasAnAnswer(about accessToken: String) -> Bool { findAnswer(about: accessToken) != nil }

    func findAnswer(about accessToken: String) -> ProfileFetch? {
        profiles[accessToken] ?? provenOwners[accessToken]
    }

    func findProfile(of accessToken: String) -> ProfileFetch? {
        used.insert(accessToken)

        return findAnswer(about: accessToken)
    }

    func startOver() { used = [] }

    func requireStillWanted() throws { try mustStillHold() }

    func requireTheSameHats(_ now: [Account]) throws {
        guard Set(now.map(\.id)) == hats else { throw SwitchError.hatsChangedDuringTheCheck }
    }

    func requireEveryAnswerIsUsed() throws {
        guard used.isSuperset(of: profiles.keys) else { throw SwitchError.liveChangedDuringTheCheck }
    }

    func noteAdded(_ hat: Account) { hats.insert(hat.id) }

    func getSessionSlots() throws -> [String]? {
        guard let sessionSlots else { throw ClaudeQuestion.sessionSlots }

        return sessionSlots
    }

    func findStored(in slot: String) -> Data?? { stored[slot] }

    func noteStored(_ login: Data?, in slot: String) { stored[slot] = .some(login) }

    func noteUnread(_ logins: StoredLogins) { unreadInThisPass = Set(logins.failures.keys.map(Slot.parked)) }

    func requireReadInTime(_ slot: String) throws {
        let isLate = unreadInThisPass.contains(slot) || (needed.contains(slot) && unreadBeforeTheQuestion.contains(slot))
        guard !isLate else { throw SwitchError.liveChangedDuringTheCheck }
    }

    func noteStoredBeforeTheQuestion(_ logins: StoredLogins) {
        unreadBeforeTheQuestion.formUnion(logins.failures.keys.map(Slot.parked))
        let unknown = Set(logins.failures.keys).union(logins.skipped)
        for hat in hatsBefore where !unknown.contains(hat) && !needed.contains(Slot.parked(hat)) {
            noteStored(logins.findLogin(of: hat), in: Slot.parked(hat))
        }
    }

    func isNew(_ operation: String, _ details: [String: String]) -> Bool {
        lines.insert(([operation] + details.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" })
            .joined(separator: "\n")).inserted
    }
}
