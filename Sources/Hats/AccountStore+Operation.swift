import Foundation

extension AccountStore {
    func createOperation(requiring mustStillHold: @escaping () throws -> Void) -> LoginOperation {
        LoginOperation(among: claudeHats, requiring: mustStillHold)
    }

    func takeATurn(
        requiring mustStillHold: @escaping () throws -> Void = { return },
        _ turn: @escaping (LoginOperation, _ done: @escaping () -> Void) -> Void
    ) {
        var earlier: LoginOperation?
        turns.take { [self] done in
            if let earlier { end(earlier) }
            let operation = createOperation(requiring: mustStillHold)
            earlier = operation
            turn(operation, done)
        }
    }

    func ask<Answer>(
        in operation: LoginOperation,
        _ question: @escaping () -> Answer,
        then use: @escaping (Answer) -> Void
    ) {
        let hats = operation.hatsBefore
        turns.ask { [self] in
            (getStoredLogins(of: hats), question())
        } then: { stored, answer in
            operation.noteStoredBeforeTheQuestion(stored)
            use(answer)
        }
    }

    func withOperation<Value>(_ body: () throws -> Value) rethrows -> Value {
        guard operation == nil else { return try body() }
        let started = createOperation { return }
        defer { end(started) }

        return try within(started, body)
    }

    func within<Value>(_ current: LoginOperation, _ body: () throws -> Value) rethrows -> Value {
        let outer = operation
        if outer !== current { current.startOver() }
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
        let result = Result {
            try within(operation) {
                try operation.requireStillWanted()

                return try body()
            }
        }
        guard case .failure(let question as ClaudeQuestion) = result else {
            end(operation)
            return use(result)
        }
        guard operation.canAsk(question) else {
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

    func hasAnAnswer(about credential: Data) -> Bool {
        CredentialPayload(raw: credential).accessToken.map { operation?.hasAnAnswer(about: $0) ?? false } ?? false
    }

    func getAnsweredSessionSlots() throws -> [String]? {
        guard let operation else { throw ClaudeQuestion.sessionSlots }

        return try operation.getSessionSlots()
    }

    func journalOnce(_ operation: String, _ details: [String: String]) {
        guard self.operation?.isNew(operation, details) ?? true else { return }
        journaling(operation, details)
    }
}
