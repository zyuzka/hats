import Foundation

struct CodexRefusedLogin: Equatable {
    let why: String
    let mark: String?
}

final class CodexRefusedLogins {
    struct Refusal {
        let login: CodexRefusedLogin
        var isFinal: Bool

        var isBlocking: Bool { !isFinal || login.mark != nil }
    }

    private let lock = NSLock()
    private var held: [String: [String: Refusal]] = [:]

    func note(_ login: CodexRefusedLogin, sent mark: String, of id: String, isFinal: Bool) {
        lock.lock()
        defer { lock.unlock() }
        held[id, default: [:]][mark] = Refusal(login: login, isFinal: isFinal)
    }

    func find(_ mark: String, of id: String) -> Refusal? {
        lock.lock()
        defer { lock.unlock() }

        return held[id]?[mark]
    }

    func endTheWait(of login: CodexRefusedLogin, sent mark: String, of id: String) {
        lock.lock()
        defer { lock.unlock() }
        guard held[id]?[mark]?.login == login else { return }
        held[id]?[mark]?.isFinal = true
    }

    func forget(_ mark: String?, of id: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let mark else { return }
        held[id]?.removeValue(forKey: mark)
    }

    func findUnfinished() -> [(id: String, login: CodexRefusedLogin)] {
        lock.lock()
        defer { lock.unlock() }

        return held.flatMap { id, refusals in
            refusals.values.filter { !$0.isFinal && $0.login.mark != nil }.map { (id, $0.login) }
        }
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
        if let mark = login.mark { refusals.note(login, sent: mark, of: hat.id, isFinal: isFinal) }

        return login
    }

    func waitForCodex(after sent: CodexAuth, refusedWithoutACode why: String, for hat: CodexTicket) -> CodexWornNext {
        let login = CodexRefusedLogin(why: why, mark: nil)
        if let mark = sent.renewalMark { refusals.note(login, sent: mark, of: hat.id, isFinal: false) }

        return .askCodex(sent, login)
    }

    func pause(_ hat: CodexTicket, afterSending auth: CodexAuth, at now: Date) {
        backoff.failed(hat.id, at: now, pollingEvery: interval)
        pausedFor[hat.id] = auth.renewalMark
    }

    func endThePause(of hat: CodexTicket, madeFor sent: CodexAuth) {
        guard let mark = sent.renewalMark, pausedFor[hat.id] == mark else { return }
        backoff.succeeded(hat.id)
        pausedFor.removeValue(forKey: hat.id)
    }

    func hasAnotherLoginInTheSlot(than sent: CodexAuth, _ hat: CodexTicket) -> Bool {
        guard !mustWaitForTheSlot(of: hat, since: .distantPast),
              let stored = try? world.keychain.read(Slot.codexParked(hat.id)), let auth = CodexAuth(data: stored),
              auth.owner == hat.owner, auth.problem == nil else { return false }

        return auth.renewalMark != sent.renewalMark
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
                  let refusal = findRefusal(of: auth, for: hat),
                  refusal.isBlocking
            else { return nil }

            return { [self] in
                world.run { [self] in renewWorn(hat, refused: refused, then: then) }
            }
        }
    }
}
