import Foundation

struct StoredLogin {
    let hatID: String
    let credential: Data
}

struct LiveLoginMatch: Equatable {
    static let heldByNobody = "no stored login matches"
    static let heldByMany = "several hats hold this login"
    static let heldByAnother = "another hat holds this login"
    static let notAllRead = "a stored login could not be read"

    let named: String?
    let holders: [String]
    let unreadable: [String]

    var onlyHolder: String? { holders.count == 1 ? holders.first : nil }

    var doubt: String? {
        guard !holders.isEmpty else { return Self.heldByNobody }
        guard let onlyHolder else { return Self.heldByMany }
        guard onlyHolder == named else { return Self.heldByAnother }

        return unreadable.isEmpty ? nil : Self.notAllRead
    }

    static func find(
        _ login: Data,
        named: String?,
        among stored: [StoredLogin],
        unreadable: [String]
    ) -> LiveLoginMatch {
        LiveLoginMatch(
            named: named,
            holders: stored.filter { isSameLogin($0.credential, login) }.map(\.hatID),
            unreadable: unreadable
        )
    }

    static func isSameLogin(_ one: Data, _ other: Data) -> Bool {
        if !one.isEmpty, one == other { return true }
        let (first, second) = (CredentialPayload(raw: one).oauth, CredentialPayload(raw: other).oauth)

        return isSameToken(first?.refreshToken, second?.refreshToken)
            || isSameToken(first?.accessToken, second?.accessToken)
    }

    private static func isSameToken(_ one: String?, _ other: String?) -> Bool {
        guard let one, !one.isEmpty else { return false }

        return one == other
    }
}

struct LiveLoginOwner {
    enum Source: String {
        case slots
        case profile
        case name
    }

    let email: String
    let display: String
    let source: Source
    let hat: String?

    init(_ hat: Account, by source: Source) {
        (email, display, self.source, self.hat) = (hat.email, hat.display, source, hat.shortNumber)
    }

    init(address: String, by source: Source) {
        (email, display, self.source, hat) = (address, address, source, nil)
    }
}
