import Foundation

struct HeldRenewals: Equatable {
    private struct Answer: Equatable {
        let login: RenewedLogin
        var waiting: Set<String>
        var isStored: Bool
    }

    private var answers: [String: Answer] = [:]

    func findAnswer(to refreshToken: String) -> RenewedLogin? { answers[refreshToken]?.login }

    func findTokenAnswered(in service: String, by accessToken: String?) -> String? {
        answers.first { $0.value.waiting.contains(service) && $0.value.login.accessToken == accessToken }?.key
    }

    mutating func hold(
        _ login: RenewedLogin,
        sentWith refreshToken: String,
        for services: Set<String>,
        isStored: Bool
    ) {
        guard !services.isEmpty else { return }
        answers[refreshToken] = Answer(login: login, waiting: services, isStored: isStored)
    }

    mutating func noteStored(_ refreshToken: String, in service: String) {
        guard var answer = answers[refreshToken] else { return }
        answer.isStored = true
        answer.waiting.remove(service)
        answers[refreshToken] = answer.waiting.isEmpty ? nil : answer
    }

    mutating func release(_ service: String) -> [String] { release(from: [service]) }

    mutating func keep(_ services: Set<String>) -> [String] {
        release(from: answers.values.reduce(into: Set()) { $0.formUnion($1.waiting) }.subtracting(services))
    }

    private mutating func release(from over: Set<String>) -> [String] {
        var lost: [String] = []
        for (token, held) in answers {
            var answer = held
            let released = answer.waiting.intersection(over)
            answer.waiting.subtract(released)
            answers[token] = answer.waiting.isEmpty ? nil : answer
            if answer.waiting.isEmpty, !answer.isStored { lost += released.sorted() }
        }

        return lost
    }
}

extension AutoSwitchWatch {
    enum HeldStep: Equatable {
        case goOn(Data)
        case trouble(UsageTrouble)
    }

    static func hold(
        _ answer: (login: RenewedLogin, sentWith: String),
        for services: Set<String>,
        isStored: Bool,
        in batch: inout Batch,
        world: UsageWorld
    ) {
        guard !services.isEmpty else { return }
        batch.held.hold(answer.login, sentWith: answer.sentWith, for: services, isStored: isStored)
        world.log("renew.held", [
            "login": GatewayCredential.fingerprint(answer.login.accessToken),
            "slots": services.sorted().joined(separator: " "),
            "stored": String(isStored),
        ])
    }

    static func releaseTheHeldRenewals(
        of service: String,
        because reason: String,
        in batch: inout Batch,
        world: UsageWorld
    ) {
        for slot in batch.held.release(service) {
            world.log("renew.heldDropped", ["reason": reason, "slot": slot])
        }
    }

    static func writeTheHeldRenewals(
        over raw: Data,
        in service: String,
        for id: String,
        in batch: inout Batch,
        world: UsageWorld
    ) -> HeldStep {
        var current = raw
        let accessToken = CredentialPayload(raw: raw).accessToken
        if let sent = batch.held.findTokenAnswered(in: service, by: accessToken) {
            batch.renewals[id] = batch.held.findAnswer(to: sent)
            batch.held.noteStored(sent, in: service)
            world.log("renew.heldFoundStored", ["slot": service])
        }
        while let (sent, login) = Self.findHeldAnswer(for: current, among: batch.held) {
            switch Self.stored(login, sentWith: sent, in: service, world: world) {
            case .minted:
                batch.held.noteStored(sent, in: service)
                batch.renewals[id] = login
                guard let merged = CredentialRewrite.merged(current, with: login) else { return .goOn(current) }
                current = merged
            case .notStored(_, let trouble):
                return .trouble(trouble)
            case .slotMoved(_, let trouble), .trouble(let trouble):
                Self.releaseTheHeldRenewals(
                    of: service,
                    because: "the slot cannot take it",
                    in: &batch,
                    world: world
                )
                return .trouble(trouble)
            }
        }
        Self.releaseTheHeldRenewals(
            of: service,
            because: "the slot carries another login",
            in: &batch,
            world: world
        )

        return .goOn(current)
    }

    static func findHeldAnswer(
        for raw: Data,
        among held: HeldRenewals
    ) -> (sentWith: String, login: RenewedLogin)? {
        let payload = CredentialPayload(raw: raw)
        guard let sent = payload.oauth?.refreshToken, !sent.isEmpty,
              let login = held.findAnswer(to: sent), login.accessToken != payload.accessToken
        else { return nil }

        return (sent, login)
    }
}
