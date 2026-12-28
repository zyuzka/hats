import Foundation

enum LoginOwnership: Equatable {
    case own
    case anothers(String)
    case stranger(String)
    case unanswered(String)

    var isOfAnotherAccount: Bool {
        switch self {
        case .anothers, .stranger: return true
        case .own, .unanswered: return false
        }
    }

    var journalDetails: [String: String]? {
        switch self {
        case .own: return nil
        case .anothers(let owner): return ["verdict": "another hat's", "owner": owner]
        case .stranger(let address): return ["verdict": "no hat has this account", "owner": address]
        case .unanswered(let reason): return ["verdict": "unknown", "reason": reason]
        }
    }
}

struct LoginOwners: Equatable {
    private var said: [String: TokenIdentity] = [:]

    func getIdentity(of login: SeenLogin) -> TokenIdentity? { said[login.fingerprint] }

    mutating func note(_ identity: TokenIdentity, of login: SeenLogin) {
        guard login.hasAToken else { return }
        said[login.fingerprint] = identity
    }

    mutating func forget(_ fingerprint: String) { said.removeValue(forKey: fingerprint) }

    mutating func keep(_ fingerprints: Set<String>) { said = said.kept(for: fingerprints) }

    static func findHat(named said: TokenIdentity, among hats: [Account]) -> Account? {
        let known = hats.filter { getAccountNumber(of: $0) == said.accountUUID }

        return known.first { Account.sameAddress($0.email, said.email) }
            ?? known.first
            ?? hats.first { Account.sameAddress($0.email, said.email) }
    }

    static func getOwnership(
        of hat: Account,
        saidToBe said: TokenIdentity,
        among hats: [Account]
    ) -> LoginOwnership {
        if let owner = findHat(named: said, among: hats) {
            return owner.id == hat.id ? .own : .anothers(owner.display)
        }

        return getAccountNumber(of: hat) == nil ? .stranger(said.email) : .anothers(said.email)
    }

    private static func getAccountNumber(of hat: Account) -> String? {
        guard case .string(let uuid)? = hat.identity?.oauthAccount["accountUuid"] else { return nil }

        return uuid
    }
}

struct RefusedLogin: Equatable {
    let fingerprint: String
    let owner: String
    let number: Int
    var isInForce = true
}

struct LoginMemory {
    var hats: [Account] = []
    var owners = LoginOwners()
    var refused: [String: RefusedLogin] = [:]
    var held = HeldRenewals()

    func getOwnerNamedByTheSwitch(for id: String, holding login: SeenLogin) -> String? {
        guard let refusal = refused[id], refusal.isInForce, refusal.fingerprint == login.fingerprint else { return nil }

        return refusal.owner
    }

    mutating func refuse(_ id: String, holding fingerprint: String, asTheLoginOf owner: String) -> RefusalMark {
        let earlier = refused[id]
        refused[id] = RefusedLogin(
            fingerprint: fingerprint,
            owner: owner,
            number: (earlier?.number ?? 0) + 1
        )
        owners.forget(fingerprint)

        return earlier?.fingerprint == fingerprint ? .markedAgain : .marked
    }

    mutating func take(_ batch: UsagePollBatch) {
        owners = batch.owners
        held = batch.held
        for (id, refusal) in refused {
            if batch.provenOwn.contains(id) {
                refused[id]?.isInForce = false
            } else if batch.refusalsKnown[id] != refusal.number {
                owners.forget(refusal.fingerprint)
            }
        }
    }

    mutating func keepOnly(_ logins: SeenLogins, among ids: Set<String>) -> [String] {
        let fingerprints = logins.fingerprints
        owners.keep(Set(fingerprints.values))
        refused = refused.filter { fingerprints[$0.key] == $0.value.fingerprint }

        return held.keep(Set(ids.map(Slot.parked)))
    }
}
