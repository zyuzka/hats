import Foundation

struct StoredLogin {
    let hatID: String
    let credential: Data
}

enum LiveLoginMatch: Equatable {
    case named
    case hat(String)
    case unclear(String)

    static let heldByNobody = "no stored login matches"
    static let heldByMany = "several hats hold this login"

    static func of(_ live: Data, named: String?, among stored: [StoredLogin]) -> LiveLoginMatch {
        let holders = stored.filter { isSameLogin($0.credential, live) }.map(\.hatID)
        guard let holder = holders.first else { return .unclear(heldByNobody) }
        guard holders.count == 1 else { return .unclear(heldByMany) }

        return holder == named ? .named : .hat(holder)
    }

    static func isSameLogin(_ one: Data, _ other: Data) -> Bool {
        let (first, second) = (CredentialPayload(raw: one).oauth, CredentialPayload(raw: other).oauth)

        return isSameToken(first?.refreshToken, second?.refreshToken)
            || isSameToken(first?.accessToken, second?.accessToken)
    }

    private static func isSameToken(_ one: String?, _ other: String?) -> Bool {
        guard let one, !one.isEmpty else { return false }

        return one == other
    }
}

enum LiveLoginOwner {
    case hat(Account)
    case stranger(String)
    case unproven(statedAs: String)

    var email: String {
        switch self {
        case .hat(let hat): return hat.email
        case .stranger(let email): return email
        case .unproven(let stated): return stated
        }
    }
}
