import Foundation

enum CredentialRewrite {
    static let oauthKey = "claudeAiOauth"
    static let servicesKey = "mcpOAuth"

    static func millisecondsSinceEpoch(_ date: Date) -> Int? {
        Int(exactly: (date.timeIntervalSince1970 * 1000).rounded())
    }

    static func matches(_ refreshToken: String, in raw: Data) -> Bool {
        guard let stored = CredentialPayload(raw: raw).oauth?.refreshToken, !stored.isEmpty else {
            return false
        }
        return stored == refreshToken
    }

    static func hasServices(_ raw: Data) -> Bool {
        let object = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]
        guard let services = object?[servicesKey], !(services is NSNull) else { return false }

        return (services as? [String: Any])?.isEmpty != true
    }

    static func hasMoreThanALogin(_ raw: Data) -> Bool {
        let object = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] ?? [:]

        return hasServices(raw) || object.contains { key, value in
            key != oauthKey && key != servicesKey && !(value is NSNull)
        }
    }

    static func withTheRest(of live: Data, in stored: Data) -> Data? {
        guard let kept = (try? JSONSerialization.jsonObject(with: stored)) as? [String: Any],
              let rest = (try? JSONSerialization.jsonObject(with: live)) as? [String: Any]
        else { return nil }
        let object = kept.merging(rest.filter { $0.key != oauthKey }) { stored, live in
            guard let stored = stored as? [String: Any] else { return live }
            guard let live = live as? [String: Any] else { return live is NSNull ? stored : live }

            return stored.merging(live) { _, live in live }
        }
        guard !NSDictionary(dictionary: object).isEqual(to: kept) else { return stored }

        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    static func merged(_ stored: Data, besideTheRestOf live: Data) -> Data? {
        guard let kept = (try? JSONSerialization.jsonObject(with: stored)) as? [String: Any],
              let login = kept[oauthKey] as? [String: Any],
              var object = (try? JSONSerialization.jsonObject(with: live)) as? [String: Any]
        else { return nil }
        object[oauthKey] = login
        if object[servicesKey] == nil { object[servicesKey] = kept[servicesKey] }
        guard !NSDictionary(dictionary: object).isEqual(to: kept) else { return stored }

        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    static func merged(_ raw: Data, with renewed: RenewedLogin) -> Data? {
        guard var object = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]
        else { return nil }
        guard let expiresAt = millisecondsSinceEpoch(renewed.expiresAt) else { return nil }
        var oauth = object[oauthKey] as? [String: Any] ?? [:]
        oauth["accessToken"] = renewed.accessToken
        oauth["refreshToken"] = renewed.refreshToken
        oauth["expiresAt"] = expiresAt
        if let refreshExpiresAt = renewed.refreshExpiresAt {
            guard let stamp = millisecondsSinceEpoch(refreshExpiresAt) else { return nil }
            oauth["refreshTokenExpiresAt"] = stamp
        }
        if !renewed.scopes.isEmpty { oauth["scopes"] = renewed.scopes }
        object[oauthKey] = oauth

        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }
}
