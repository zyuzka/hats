import Foundation

struct OwnerNotTold: LocalizedError {
    let reading: String

    var errorDescription: String? { "the owner of the login is not known: \(reading)" }
}

enum RenewalOutcome: String {
    case kept
    case storedLoginStays
    case hatIsGone
    case ofAnotherOwner
}

struct RenewalToKeep {
    let login: Data
    let hat: String
    let target: String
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
        then done: @escaping (_ outcome: Result<RenewalOutcome, Error>) -> Void
    ) {
        takeATurn(requiring: mustStillHold) { [self] operation, end in
            ask(in: operation) { [self] in
                getFacts(in: renewal.configuration, readingTheLogin: true)
            } then: { [self] facts in
                operation.take(.name(renewal.getName(knowing: facts)))
                perform(operation) { [self] in
                    try keep(renewal)
                } then: {
                    done($0)
                    end()
                }
            }
        }
    }

    private func keep(_ renewal: RenewalToKeep) throws -> RenewalOutcome {
        try requireReadableIndex()
        guard let hat = claudeHats.first(where: { $0.id == renewal.hat }) else { return .hatIsGone }
        let compared = try getComparedLogins(using: renewal.configuration)
        guard compared.live == .holding(renewal.login) else { throw SwitchError.liveChangedDuringTheCheck }
        guard try isProven(renewal, toBeOf: hat) else { return .ofAnotherOwner }
        let login = try store(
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

        return login.isStoredKept ? .storedLoginStays : .kept
    }

    private func isProven(_ renewal: RenewalToKeep, toBeOf hat: Account) throws -> Bool {
        let known = ClaudeOwner.of(hat.identity)
        let isTargetGone = !claudeHats.contains { $0.id == renewal.target }
        let isShared = isTargetGone || claudeHats.contains {
            guard $0.id != hat.id else { return false }
            let match = ClaudeOwner.compare(ClaudeOwner.of($0.identity), known)

            return match == .same || (match == .unknown && $0.id == renewal.target)
        }
        switch ClaudeOwner.compare(CredentialPayload(raw: renewal.login).owner, known) {
        case .same where !isShared: return true
        case .another: return false
        case .same, .unknown: break
        }
        let verdict = try getProfileVerdict(on: renewal.login, expecting: hat.email)
        guard let said = verdict.identity else { throw OwnerNotTold(reading: verdict.reading) }

        return LoginOwners.findHat(named: said, among: claudeHats)?.id == hat.id
            && (!isShared || Account.sameAddress(said.email, hat.email))
            && ClaudeOwner.compare(ClaudeOwner.of(said), known) != .another
    }
}
