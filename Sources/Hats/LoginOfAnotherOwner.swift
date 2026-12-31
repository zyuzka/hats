import Foundation

struct LoginConsent: Equatable {
    let hat: String
    let login: String
}

struct LoginOfAnotherOwner: Equatable {
    let consent: LoginConsent
    let token: String
    let address: String
    let stored: NamedOwner
    let live: NamedOwner

    var hat: String { consent.hat }

    var isOfAnotherAccount: Bool { stored.owner.accountUUID != live.owner.accountUUID }

    func getIdentity(knowing read: CLIIdentity?, userID: String?) -> CLIIdentity {
        if let read, let owner = ClaudeOwner.of(read), ClaudeOwner.compare(owner, live.owner) != .another {
            return read
        }
        var said: [String: AnyCodableValue] = [
            "accountUuid": .string(live.owner.accountUUID),
            "emailAddress": .string(address),
        ]
        said["organizationUuid"] = live.owner.organizationUUID.map { .string($0) }
        said["organizationName"] = live.organization.map { .string($0) }

        return CLIIdentity(oauthAccount: said, userID: userID)
    }
}

extension Error {
    var isAboutAnotherOwner: Bool { loginOfAnotherOwner != nil }

    var loginOfAnotherOwner: LoginOfAnotherOwner? {
        guard case .loginOfAnotherOwner(let found)? = self as? SwitchError else { return nil }

        return found
    }
}

struct LoginsOfAnotherOwner {
    private var held: [String: (found: LoginOfAnotherOwner, at: Date)] = [:]

    func find(of hat: String, knowing seen: SeenLogin?, readAt: Date?) -> LoginOfAnotherOwner? {
        guard let (found, at) = held[hat] else { return nil }
        guard let seen, seen.isWorn, let readAt, readAt > at else { return found }

        return seen.fingerprint == found.token ? found : nil
    }

    mutating func isNew(_ found: LoginOfAnotherOwner, at now: Date = Date()) -> Bool {
        let before = held.updateValue((found, now), forKey: found.hat)?.found

        return before?.live.owner != found.live.owner || before?.stored.owner != found.stored.owner
    }

    mutating func clear(_ hat: String) { held.removeValue(forKey: hat) }
}
