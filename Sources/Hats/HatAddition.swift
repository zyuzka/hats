import Foundation

struct HatAddition {
    enum Ending {
        case tookTheLiveLogin(Account)
        case needsALogin(Account)
    }

    let store: AccountStore
    let login: LoginFlow

    func add(_ wanted: NewHat, then done: @escaping (Result<Ending, Error>) -> Void) {
        guard login.canStartALogin() else { return done(.failure(SignInStarting())) }
        login.isStarting = true
        store.turns.take { end in
            let operation = store.createOperation {
                guard !login.isAbandoned else { throw SignInNoLongerWanted() }
            }
            store.turns.ask { store.lookBeforeAWrite() } then: { look in
                if let name = look.name { operation.take(.name(name)) }
                store.perform(operation) {
                    try getEnding(for: wanted, using: look.found.get())
                } then: { result in
                    login.isStarting = false
                    end()
                    done(result)
                    login.resumeAfterTheAbandoned()
                }
            }
        }
    }

    private func getEnding(for wanted: NewHat, using configuration: CLIConfiguration) throws -> Ending {
        try store.requireTheSnapshot(using: configuration, needingTheName: true)
        let live = try store.getAnsweredName(using: configuration).email
        let isLiveNow = live.map { Account.sameAddress($0, wanted.email) } ?? false
        let canStoreIt = try isLiveNow
            && store.canStoreTheLiveLogin(for: wanted.email, using: configuration)
        var hat = try store.add(email: wanted.email, browser: wanted.browser)
        if let name = wanted.name {
            hat.name = name
            try store.update(hat)
        }
        guard canStoreIt else { return .needsALogin(hat) }
        try store.capture(into: hat.id, using: configuration)

        return .tookTheLiveLogin(hat)
    }
}
