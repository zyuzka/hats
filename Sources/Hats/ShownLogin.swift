import Foundation

enum ShownLogin: Equatable {
    case unknown
    case read(LiveIdentity, using: CLIConfiguration)

    var identity: LiveIdentity {
        guard case .read(let identity, _) = self else { return .unreadable }

        return identity
    }

    func matches(_ liveSlot: String?) -> Bool {
        guard case .read(let identity, let configuration) = self, identity != .unreadable else { return false }

        return liveSlot == nil || liveSlot == configuration.credentialService
    }
}
