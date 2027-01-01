import Foundation

struct OwnerNotTold: LocalizedError {
    let reading: String

    var errorDescription: String? { "the owner of the login is not known: \(reading)" }
}

struct RenewalToKeep {
    let login: Data
    let hat: String
    let identity: LiveIdentity
    let configuration: CLIConfiguration

    func getName(knowing facts: LoginFacts) -> StatedName {
        StatedName(configuration: configuration, identity: identity, facts: facts)
    }
}

extension AccountStore {
    func keepRenewedLogin(
        _ renewal: RenewalToKeep,
        requiring mustStillHold: @escaping () throws -> Void,
        then done: @escaping (_ isKept: Result<Bool, Error>) -> Void
    ) {
        takeATurn(requiring: mustStillHold) { [self] operation, end in
            ask(in: operation) { [self] in
                getFacts(in: renewal.configuration, readingTheLogin: true)
            } then: { [self] facts in
                operation.take(.name(renewal.getName(knowing: facts)))
                perform(operation) { [self] in
                    try hasKept(renewal)
                } then: {
                    done($0)
                    end()
                }
            }
        }
    }

    private func hasKept(_ renewal: RenewalToKeep) throws -> Bool {
        try requireReadableIndex()
        guard let hat = claudeHats.first(where: { $0.id == renewal.hat }) else { return false }
        let compared = try getComparedLogins(using: renewal.configuration)
        guard compared.live == .holding(renewal.login) else { throw SwitchError.liveChangedDuringTheCheck }
        guard try isProven(renewal.login, toBeOf: hat) else { return false }
        try store(
            renewal.login,
            of: hat,
            among: compared.stored,
            using: renewal.configuration
        )
        do {
            try recordCompletedChange("storing the renewed login")
        } catch {
            journaling("signIn.renewalNotRecorded", ["hat": hat.shortNumber, "reason": error.localizedDescription])
        }

        return true
    }

    private func isProven(_ login: Data, toBeOf hat: Account) throws -> Bool {
        let known = ClaudeOwner.of(hat.identity)
        switch ClaudeOwner.compare(CredentialPayload(raw: login).owner, known) {
        case .same: return true
        case .another: return false
        case .unknown: break
        }
        let verdict = try getProfileVerdict(on: login, expecting: hat.email)
        guard let said = verdict.identity else { throw OwnerNotTold(reading: verdict.reading) }

        return LoginOwners.findHat(named: said, among: claudeHats)?.id == hat.id
            && ClaudeOwner.compare(ClaudeOwner.of(said), known) != .another
    }
}
