import Foundation

final class LoginOperation {
    fileprivate var claimed: [String] = []
    fileprivate var answers: [String: ProfileFetch] = [:]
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
        if let known = operation?.answers[accessToken] { return known }
        let answer = fetchingTokenIdentity(accessToken)
        operation?.answers[accessToken] = answer
        operation?.mustRereadTheName = true

        return answer
    }

    func requireStillNamed(_ stated: String?, using configuration: CLIConfiguration) throws {
        guard let operation, operation.mustRereadTheName, let stated else { return }
        operation.mustRereadTheName = false
        guard let now = getLiveIdentity(using: configuration).email, !Account.sameAddress(now, stated) else { return }

        throw SwitchError.liveChangedDuringTheCheck
    }
}
