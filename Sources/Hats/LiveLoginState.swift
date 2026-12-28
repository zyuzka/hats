import Foundation

enum LiveLoginState: Equatable {
    case unknown
    case holding(endsAt: Date?)
    case emptied

    static func of(_ raw: Data?) -> LiveLoginState {
        guard let raw else { return .emptied }
        guard let object = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] else { return .unknown }
        let block = object[CredentialRewrite.oauthKey]
        if block == nil || block is NSNull { return .emptied }
        let payload = CredentialPayload(raw: raw)
        guard let oauth = payload.oauth else { return .unknown }

        return payload.hasAToken ? .holding(endsAt: oauth.refreshExpires) : .emptied
    }

    var isHolding: Bool {
        guard case .holding = self else { return false }

        return true
    }
}

struct LiveLoginSighting: Equatable {
    var hat: String?
    let configuration: CLIConfiguration
    let state: LiveLoginState
    let readAt: Date
}
