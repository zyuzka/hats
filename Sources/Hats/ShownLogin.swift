import Foundation

enum ShownLogin: Equatable {
    enum Standing: Equatable {
        case same
        case nameUnknown
        case elsewhere
    }

    case unknown
    case read(LiveIdentity, using: CLIConfiguration)

    var identity: LiveIdentity {
        guard case .read(let identity, _) = self else { return .unreadable }

        return identity
    }

    var configuration: CLIConfiguration? {
        guard case .read(_, let configuration) = self else { return nil }

        return configuration
    }

    func getStanding(of polled: CLIConfiguration?, holdingAToken: Bool) -> Standing {
        guard case .read(let identity, let configuration) = self else { return .nameUnknown }
        if let polled, !polled.hasTheSettings(of: configuration) { return .elsewhere }

        switch identity {
        case .account: return .same
        case .loggedOut: return holdingAToken ? .nameUnknown : .same
        case .unreadable: return .nameUnknown
        }
    }
}
