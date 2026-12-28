import Foundation

struct HeldRenewal: Equatable {
    let login: RenewedLogin
    let sentWith: String
}

struct HeldRenewals: Equatable {
    private var held: [String: HeldRenewal] = [:]

    func getAnswer(in service: String) -> HeldRenewal? { held[service] }

    func findAnswer(to refreshToken: String, in service: String) -> HeldRenewal? {
        if let own = held[service], own.sentWith == refreshToken { return own }

        return held.values.first { $0.sentWith == refreshToken }
    }

    mutating func hold(
        _ login: RenewedLogin,
        sentWith refreshToken: String,
        in service: String
    ) {
        held[service] = HeldRenewal(login: login, sentWith: refreshToken)
    }

    mutating func forget(_ service: String) { held.removeValue(forKey: service) }

    mutating func keep(_ services: Set<String>) { held = held.kept(for: services) }
}

extension AutoSwitchWatch {
    enum HeldStep: Equatable {
        case goOn(Data)
        case trouble(UsageTrouble)
    }

    static func writeTheHeldRenewal(
        over raw: Data,
        in service: String,
        for id: String,
        in batch: inout Batch,
        world: UsageWorld
    ) -> HeldStep {
        let payload = CredentialPayload(raw: raw)
        Self.forgetTheHeldRenewalThatIsOver(
            payload,
            in: service,
            for: id,
            in: &batch,
            world: world
        )
        guard let refreshToken = payload.oauth?.refreshToken, !refreshToken.isEmpty,
              let answer = batch.held.findAnswer(to: refreshToken, in: service),
              answer.login.accessToken != payload.accessToken
        else { return .goOn(raw) }
        switch Self.stored(answer.login, sentWith: refreshToken, in: service, world: world) {
        case .minted(let login):
            batch.held.forget(service)
            batch.renewals[id] = login

            return .goOn(CredentialRewrite.merged(raw, with: login) ?? raw)
        case .notStored(_, let trouble):
            return .trouble(trouble)
        case .trouble(let trouble):
            batch.held.forget(service)

            return .trouble(trouble)
        }
    }

    private static func forgetTheHeldRenewalThatIsOver(
        _ payload: CredentialPayload,
        in service: String,
        for id: String,
        in batch: inout Batch,
        world: UsageWorld
    ) {
        guard let answer = batch.held.getAnswer(in: service) else { return }
        if payload.accessToken == answer.login.accessToken {
            batch.held.forget(service)
            batch.renewals[id] = answer.login
            world.log("renew.heldFoundStored", ["slot": service])
        } else if payload.oauth?.refreshToken != answer.sentWith {
            batch.held.forget(service)
            world.log("renew.heldDropped", ["reason": "the slot carries another login", "slot": service])
        }
    }
}
