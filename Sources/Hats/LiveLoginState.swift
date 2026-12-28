import Foundation

enum LiveLoginState: Equatable {
    case unknown
    case good(endsAt: Date?)
    case spent(endedAt: Date?)

    static func of(_ raw: Data?, at now: Date) -> LiveLoginState {
        guard let raw else { return .spent(endedAt: nil) }
        guard let object = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] else { return .unknown }
        let block = object[CredentialRewrite.oauthKey]
        if block == nil || block is NSNull { return .spent(endedAt: nil) }
        let payload = CredentialPayload(raw: raw)
        guard let oauth = payload.oauth else { return .unknown }
        if payload.hasAUsableAccessToken(at: now) || payload.refreshTokenStillGoodForARenewal(at: now) != nil {
            return .good(endsAt: oauth.refreshExpires)
        }

        return .spent(endedAt: payload.renewalMark == nil ? nil : oauth.refreshExpires)
    }

    var isSpent: Bool {
        guard case .spent = self else { return false }

        return true
    }

    var isGood: Bool {
        guard case .good = self else { return false }

        return true
    }
}

struct LiveLoginSighting: Equatable {
    var hat: String?
    let slot: String
    let state: LiveLoginState
}
