import Foundation

enum OwnerMatch: Equatable {
    case same
    case another
    case unknown
}

struct ClaudeOwner: Equatable {
    let accountUUID: String
    let organizationUUID: String?

    init?(account: Any?, organization: Any?) {
        guard let account = Self.text(account) else { return nil }
        accountUUID = account
        organizationUUID = Self.text(organization)
    }

    static func of(login block: [String: Any]) -> ClaudeOwner? {
        ClaudeOwner(account: block["accountUuid"], organization: block["organizationUuid"])
    }

    static func of(_ identity: CLIIdentity?) -> ClaudeOwner? {
        ClaudeOwner(
            account: identity?.oauthAccount["accountUuid"]?.text,
            organization: identity?.oauthAccount["organizationUuid"]?.text
        )
    }

    static func of(_ said: TokenIdentity) -> ClaudeOwner? {
        ClaudeOwner(account: said.accountUUID, organization: said.organizationUUID)
    }

    static func compare(_ one: ClaudeOwner?, _ other: ClaudeOwner?) -> OwnerMatch {
        guard let one, let other else { return .unknown }
        guard one.accountUUID == other.accountUUID else { return .another }
        guard let organization = one.organizationUUID,
              let otherOrganization = other.organizationUUID
        else { return .unknown }

        return organization == otherOrganization ? .same : .another
    }

    func completed(by other: ClaudeOwner?) -> ClaudeOwner {
        guard organizationUUID == nil, let other, other.accountUUID == accountUUID else { return self }

        return other
    }

    private static func text(_ value: Any?) -> String? {
        (value as? String).flatMap(Account.storableAddress)
    }
}

struct NamedOwner: Equatable {
    let owner: ClaudeOwner
    let organization: String?

    static func of(_ identity: CLIIdentity?) -> NamedOwner? {
        ClaudeOwner.of(identity).map {
            NamedOwner(owner: $0, organization: Account.storableName(identity?.oauthAccount["organizationName"]?.text))
        }
    }

    func findIdentity(knowing read: CLIIdentity?, of hat: Account) -> CLIIdentity? {
        if let read, ClaudeOwner.compare(.of(read), owner) == .same { return read }
        if ClaudeOwner.compare(.of(hat.identity), owner) == .same { return nil }
        if let read, ClaudeOwner.compare(.of(read), owner) == .unknown { return getCompleted(read) }
        if let kept = hat.identity, ClaudeOwner.compare(.of(kept), owner) == .unknown { return getCompleted(kept) }
        let isTheSameAccount = ClaudeOwner.of(hat.identity)?.accountUUID == owner.accountUUID

        return CLIIdentity(
            oauthAccount: fields.merging(["emailAddress": .string(hat.email)]) { own, _ in own },
            userID: isTheSameAccount ? hat.identity?.userID : nil
        )
    }

    private var fields: [String: AnyCodableValue] {
        var said: [String: AnyCodableValue] = ["accountUuid": .string(owner.accountUUID)]
        said["organizationUuid"] = owner.organizationUUID.map { .string($0) }
        said["organizationName"] = organization.map { .string($0) }

        return said
    }

    private func getCompleted(_ identity: CLIIdentity) -> CLIIdentity {
        CLIIdentity(
            oauthAccount: identity.oauthAccount.merging(fields) { _, own in own },
            userID: identity.userID
        )
    }
}

private extension AnyCodableValue {
    var text: String? {
        guard case .string(let value) = self else { return nil }

        return value
    }
}
