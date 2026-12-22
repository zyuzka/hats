import Foundation

struct SeenLogin: Equatable {
    let fingerprint: String
    let isWorn: Bool

    init(token: String?, isWorn: Bool) {
        fingerprint = GatewayCredential.fingerprint(token)
        self.isWorn = isWorn
    }
}

struct SeenLogins: Equatable {
    private var held: [String: SeenLogin] = [:]

    func isNew(_ login: SeenLogin, for id: String) -> Bool {
        guard let before = held[id] else { return false }
        let wasPutOn = login.isWorn && !before.isWorn

        return wasPutOn || before.fingerprint != login.fingerprint
    }

    mutating func note(_ login: SeenLogin, for id: String) { held[id] = login }

    mutating func keep(_ ids: Set<String>) { held = held.kept(for: ids) }
}
