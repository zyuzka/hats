import Foundation

final class LoginOperation {
    static let mostQuestions = 4

    fileprivate var claimed: [String] = []
    private var names: [StatedName] = []
    private var profiles: [String: ProfileFetch] = [:]
    private var sessionSlots: [String]??
    private var storedBefore: [String: Data] = [:]
    private var lines: Set<String> = []
    private var asked = 0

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

    func getProfile(of accessToken: String) throws -> ProfileFetch {
        guard let answer = profiles[accessToken] else { throw ClaudeQuestion.profile(accessToken: accessToken) }

        return answer
    }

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

extension AccountStore {
    func withOperation<Value>(_ body: () throws -> Value) rethrows -> Value {
        guard operation == nil else { return try body() }
        let started = LoginOperation()
        defer { end(started) }

        return try within(started, body)
    }

    func within<Value>(_ current: LoginOperation, _ body: () throws -> Value) rethrows -> Value {
        let outer = operation
        operation = current
        defer { operation = outer }

        return try body()
    }

    func end(_ operation: LoginOperation) {
        operation.claimed.forEach(renewals.endTheClaim)
        operation.claimed = []
    }

    func perform<Value>(
        _ operation: LoginOperation,
        _ body: @escaping () throws -> Value,
        then use: @escaping (Result<Value, Error>) -> Void
    ) {
        let result = Result { try within(operation, body) }
        guard case .failure(let question as ClaudeQuestion) = result else {
            end(operation)
            return use(result)
        }
        guard operation.canAskAgain() else {
            end(operation)
            return use(.failure(SwitchError.liveChangedDuringTheCheck))
        }
        let answering = createAnswering()
        turns.ask { answering(question) } then: { [self] answer in
            operation.take(answer)
            perform(
                operation,
                body,
                then: use
            )
        }
    }

    func isClaimed(_ refreshToken: String) -> Bool {
        operation.map { $0.claimed.contains(refreshToken) } ?? true
    }

    func claim(_ refreshToken: String, of hat: Account) throws {
        guard !refreshToken.isEmpty, !isClaimed(refreshToken) else { return }
        guard renewals.hasClaimed(refreshToken) else { throw LoginBeingRenewed(hat: hat.display) }
        operation?.claimed.append(refreshToken)
    }

    func getAnsweredName(using configuration: CLIConfiguration) throws -> LiveIdentity {
        guard let operation else { throw ClaudeQuestion.name(configuration) }

        return try operation.getName(in: configuration).identity
    }

    func getAnswer(about accessToken: String) throws -> ProfileFetch {
        guard let operation else { throw ClaudeQuestion.profile(accessToken: accessToken) }

        return try operation.getProfile(of: accessToken)
    }

    func getAnsweredSessionSlots() throws -> [String]? {
        guard let operation else { throw ClaudeQuestion.sessionSlots }

        return try operation.getSessionSlots()
    }

    func requireTheNameStillTrue(using configuration: CLIConfiguration) throws {
        guard let operation else { throw ClaudeQuestion.name(configuration) }
        guard !hasMoved(since: try operation.getName(in: configuration)) else {
            throw SwitchError.liveChangedDuringTheCheck
        }
    }

    func journalOnce(_ operation: String, _ details: [String: String]) {
        guard self.operation?.isNew(operation, details) ?? true else { return }
        journaling(operation, details)
    }
}
