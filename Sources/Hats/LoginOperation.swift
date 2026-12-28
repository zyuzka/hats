import Foundation

final class LoginOperation {
    fileprivate var claimed: [String] = []
    fileprivate var mustRereadTheName = false
}

extension AccountStore {
    func withOperation<Value>(_ body: () throws -> Value) rethrows -> Value {
        guard operation == nil else { return try body() }
        let started = LoginOperation()
        operation = started
        defer {
            started.claimed.forEach(renewals.endTheClaim)
            operation = nil
        }

        return try body()
    }

    func isClaimed(_ refreshToken: String) -> Bool {
        operation.map { $0.claimed.contains(refreshToken) } ?? true
    }

    func claim(_ refreshToken: String, of hat: Account) throws {
        guard !refreshToken.isEmpty, !isClaimed(refreshToken) else { return }
        guard renewals.hasClaimed(refreshToken) else { throw LoginBeingRenewed(hat: hat.display) }
        operation?.claimed.append(refreshToken)
    }

    func getAnswer(about accessToken: String) -> ProfileFetch {
        operation?.mustRereadTheName = true

        return fetchingTokenIdentity(accessToken)
    }

    func requireStillNamed(_ stated: String?, using configuration: CLIConfiguration) throws {
        guard let operation, operation.mustRereadTheName, let stated else { return }
        operation.mustRereadTheName = false
        guard let now = getLiveIdentity(using: configuration).email, !Account.sameAddress(now, stated) else { return }

        throw SwitchError.liveChangedDuringTheCheck
    }
}
