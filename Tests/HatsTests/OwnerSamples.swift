import Foundation
@testable import Hats

enum OwnerSamples {
    static func login(_ token: String, _ account: String? = nil, _ organization: String? = nil) -> Data {
        var oauth: [String: Any] = [
            "accessToken": token,
            "refreshToken": "r-\(token)",
            "expiresAt": 4_000_000_000_000,
        ]
        oauth["accountUuid"] = account
        oauth["organizationUuid"] = organization

        return (try? JSONSerialization.data(withJSONObject: ["claudeAiOauth": oauth], options: .sortedKeys)) ?? Data()
    }

    static func identity(_ hat: Account, _ account: String?, _ organization: String?) -> CLIIdentity {
        var said: [String: AnyCodableValue] = ["emailAddress": .string(hat.email)]
        said["accountUuid"] = account.map { .string($0) }
        said["organizationUuid"] = organization.map { .string($0) }
        said["organizationName"] = organization.map { .string("Name of \($0)") }

        return CLIIdentity(oauthAccount: said, userID: hat.id)
    }

    static func says(_ hat: Account, _ account: String, _ organization: String?) -> TokenIdentity {
        TokenIdentity(
            email: hat.email,
            accountUUID: account,
            organizationUUID: organization,
            organizationName: organization.map { "Name of \($0)" }
        )
    }

    static func found(
        _ stored: (account: String, organization: String?, name: String?),
        _ live: (account: String, organization: String?, name: String?)
    ) -> LoginOfAnotherOwner? {
        guard let old = ClaudeOwner(account: stored.account, organization: stored.organization),
              let new = ClaudeOwner(account: live.account, organization: live.organization) else { return nil }

        return LoginOfAnotherOwner(
            consent: LoginConsent(hat: "a", login: "mark", stored: "old", owners: [old, new]),
            token: GatewayCredential.fingerprint("two"),
            address: "a@b.com",
            stored: NamedOwner(owner: old, organization: stored.name),
            live: NamedOwner(owner: new, organization: live.name)
        )
    }
}
