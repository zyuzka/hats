import Foundation

struct SeenLogin: Equatable {
    let fingerprint: String
    let isWorn: Bool

    var hasAToken: Bool { fingerprint != GatewayCredential.none }

    init(token: String?, isWorn: Bool) {
        fingerprint = GatewayCredential.fingerprint(token)
        self.isWorn = isWorn
    }
}

struct SeenLogins: Equatable {
    private var held: [String: SeenLogin] = [:]

    var fingerprints: [String: String] { held.mapValues(\.fingerprint) }

    func getLogin(of id: String) -> SeenLogin? { held[id] }

    func isNew(_ login: SeenLogin, for id: String) -> Bool {
        guard let before = held[id] else { return false }
        let wasPutOn = login.isWorn && !before.isWorn

        return wasPutOn || hasANewToken(login, for: id)
    }

    func hasANewToken(_ login: SeenLogin, for id: String) -> Bool {
        held[id].map { $0.fingerprint != login.fingerprint } ?? false
    }

    mutating func note(_ login: SeenLogin, for id: String) { held[id] = login }

    mutating func keep(_ ids: Set<String>) { held = held.kept(for: ids) }
}
