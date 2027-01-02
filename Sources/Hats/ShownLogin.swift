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

    func getStanding(of polled: CLIConfiguration?, live: LiveLoginState?) -> Standing {
        guard case .read(let identity, let configuration) = self else { return .nameUnknown }
        if let polled, !polled.hasTheSettings(of: configuration) { return .elsewhere }

        switch identity {
        case .account: return .same
        case .loggedOut: return live == .emptied ? .same : .nameUnknown
        case .unreadable: return .nameUnknown
        }
    }
}
