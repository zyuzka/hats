import Foundation

struct WornLogin: Codable, Equatable {
    let hat: String
    let endsAt: Date?
    private(set) var hasLoggedOut = false
    private let variables: [String: String]
    private let home: String

    init(hat: String, endsAt: Date?, in configuration: CLIConfiguration) {
        self.hat = hat
        self.endsAt = endsAt
        (variables, home) = (configuration.variables, configuration.home)
    }

    func isIn(_ configuration: CLIConfiguration) -> Bool {
        configuration.hasTheSettings(of: CLIConfiguration(variables: variables, source: .liveCLI, home: home))
    }

    fileprivate var loggedOut: WornLogin {
        var login = self
        login.hasLoggedOut = true

        return login
    }
}

struct WornLoginSight {
    let seen: LiveLoginSighting?
    let worn: String?
    let active: String?
    let remembered: WornLogin?

    func findTheEmptied() -> WornLogin? {
        guard let seen, seen.state == .emptied, let remembered, remembered.isIn(seen.configuration),
              remembered.hat == worn ?? active,
              seen.hat == remembered.hat || (seen.hat == nil && worn == nil) else { return nil }

        return remembered
    }

    func findWhatToRemember() -> WornLogin? {
        guard let seen else { return remembered }
        switch seen.state {
        case .unknown:
            return remembered
        case .holding(let endsAt):
            if let hat = seen.hat { return WornLogin(hat: hat, endsAt: endsAt, in: seen.configuration) }
            guard let remembered, remembered.isIn(seen.configuration) else { return remembered }

            return remembered.hasLoggedOut || remembered.endsAt != endsAt ? nil : remembered
        case .emptied:
            guard let emptied = findTheEmptied(), emptied.endsAt.map({ $0 > seen.readAt }) ?? true else {
                return remembered
            }

            return emptied.loggedOut
        }
    }

    func getEnd(of hat: Account) -> Date? {
        guard let remembered, remembered.hat == hat.id else {
            return hat.hasStoredCredentials ? hat.refreshExpiresAt : nil
        }

        return remembered.hasLoggedOut ? nil : remembered.endsAt
    }
}
