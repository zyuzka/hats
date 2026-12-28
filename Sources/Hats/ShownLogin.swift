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

    func getStanding(of polled: CLIConfiguration?) -> Standing {
        guard case .read(let identity, let configuration) = self else { return .nameUnknown }
        if let polled, !polled.hasTheSettings(of: configuration) { return .elsewhere }

        return identity == .unreadable ? .nameUnknown : .same
    }
}
