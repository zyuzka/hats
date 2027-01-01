import Foundation

struct CodexRefusedLogin: Equatable {
    let why: String
    let mark: String?
}

final class CodexRefusedLogins {
    struct Refusal {
        let login: CodexRefusedLogin
        let isFinal: Bool
    }

    private let lock = NSLock()
    private var held: [String: Refusal] = [:]

    func note(_ login: CodexRefusedLogin, of id: String, isFinal: Bool) {
        lock.lock()
        defer { lock.unlock() }
        held[id] = Refusal(login: login, isFinal: isFinal)
    }

    func find(_ mark: String, of id: String) -> Refusal? {
        lock.lock()
        defer { lock.unlock() }
        guard let refusal = held[id], refusal.login.mark == mark else { return nil }

        return refusal
    }
}

extension CodexAuth {
    var renewalMark: String? { refreshToken.map(CredentialPayload.getRenewalMark) }
}

extension CodexDesk {
    static let refusedBefore = "the server refused to renew this login before"

    func findRefusal(of auth: CodexAuth, for hat: CodexTicket) -> CodexRefusedLogins.Refusal? {
        guard let mark = auth.renewalMark else { return nil }
        if let seen = refusals.find(mark, of: hat.id) { return seen }
        guard hat.refusedRenewal == mark else { return nil }

        return CodexRefusedLogins.Refusal(
            login: CodexRefusedLogin(why: Self.refusedBefore, mark: mark),
            isFinal: true
        )
    }

    func noteRefused(_ auth: CodexAuth, of hat: CodexTicket, because why: String, isFinal: Bool) -> CodexRefusedLogin {
        let login = CodexRefusedLogin(why: why, mark: auth.renewalMark)
        refusals.note(login, of: hat.id, isFinal: isFinal)

        return login
    }

    func createSkipOfARefused(
        _ hat: CodexTicket,
        refused: String?,
        then: @escaping (CodexWornRenewal) -> Void
    ) -> CodexLineSkip {
        CodexLineSkip { [self] in
            guard let live = try? world.home.readLiveChecked(),
                  let auth = CodexAuth(data: live),
                  auth.owner == hat.owner,
                  findRefusal(of: auth, for: hat) != nil
            else { return nil }

            return { [self] in
                world.run { [self] in renewWorn(hat, refused: refused, then: then) }
            }
        }
    }
}
