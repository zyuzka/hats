import Foundation

struct HeldLogin: Equatable {
    let login: RenewedLogin
    let sentWith: String
}

final class HeldRenewals {
    static let shared = HeldRenewals()

    private struct Answer {
        let login: RenewedLogin
        var waiting: Set<String>
        var unwritten: Set<String>
        var isStored: Bool
    }

    private let lock = NSLock()
    private var answers: [String: Answer] = [:]
    private var claimed: Set<String> = []
    private var exchanged: [String: [String]] = [:]

    var isEmpty: Bool { withLock { answers.isEmpty && claimed.isEmpty } }

    func hasClaimed(_ refreshToken: String) -> Bool { withLock { claimed.insert(refreshToken).inserted } }

    func endTheClaim(of refreshToken: String) { withLock { _ = claimed.remove(refreshToken) } }

    func noteExchanged(_ refreshToken: String, in service: String) {
        withLock { exchanged[service, default: []].append(refreshToken) }
    }

    func hasExchanged(_ refreshToken: String, in service: String) -> Bool {
        withLock { exchanged[service]?.contains(refreshToken) == true }
    }

    func takeExchanged() -> [String: [String]] {
        withLock {
            defer { exchanged = [:] }

            return exchanged
        }
    }

    func findAnswer(for payload: CredentialPayload) -> HeldLogin? {
        guard let sent = payload.oauth?.refreshToken, !sent.isEmpty else { return nil }

        return withLock {
            guard let login = answers[sent]?.login, login.accessToken != payload.accessToken else { return nil }

            return HeldLogin(login: login, sentWith: sent)
        }
    }

    func findAnswer(storedIn service: String, with accessToken: String?) -> HeldLogin? {
        withLock {
            answers.first { $0.value.waiting.contains(service) && $0.value.login.accessToken == accessToken }
                .map { HeldLogin(login: $0.value.login, sentWith: $0.key) }
        }
    }

    func findUnwrittenSlots() -> Set<String> {
        withLock { answers.values.reduce(into: Set()) { $0.formUnion($1.unwritten) } }
    }

    func findSlotsLostAtTheQuit() -> [String] {
        withLock {
            answers.values.reduce(into: Set()) { lost, answer in
                lost.formUnion(answer.isStored || !answer.unwritten.isEmpty ? answer.unwritten : answer.waiting)
            }.sorted()
        }
    }

    func hold(
        _ held: HeldLogin,
        waiting: Set<String>,
        unwritten: Set<String>,
        isStored: Bool
    ) {
        let waiting = waiting.union(unwritten)
        guard !waiting.isEmpty else { return }
        withLock {
            answers[held.sentWith] = Answer(
                login: held.login,
                waiting: waiting,
                unwritten: unwritten,
                isStored: isStored
            )
        }
    }

    func noteUnwritten(_ held: HeldLogin, in service: String) {
        withLock {
            answers[held.sentWith]?.waiting.insert(service)
            answers[held.sentWith]?.unwritten.insert(service)
        }
    }

    func noteStoredByASwitch(_ held: HeldLogin, in service: String) {
        withLock {
            answers[held.sentWith]?.isStored = true
            answers[held.sentWith]?.unwritten.remove(service)
        }
    }

    func noteStoredByAPoll(_ held: HeldLogin, in service: String) {
        withLock {
            guard var answer = answers[held.sentWith] else { return }
            answer.isStored = true
            answer.unwritten.remove(service)
            answer.waiting.remove(service)
            answers[held.sentWith] = answer.waiting.isEmpty ? nil : answer
        }
    }

    func setReleased(_ service: String) -> [String] { withLock { setReleased([service]) } }

    func setKept(only services: Set<String>) -> [String] {
        withLock {
            setReleased(answers.values.reduce(into: Set()) { $0.formUnion($1.waiting) }.subtracting(services))
        }
    }

    private func setReleased(_ over: Set<String>) -> [String] {
        var lost: [String] = []
        for (token, held) in answers {
            var answer = held
            let released = answer.waiting.intersection(over)
            answer.waiting.subtract(released)
            answer.unwritten.subtract(released)
            answers[token] = answer.waiting.isEmpty ? nil : answer
            if answer.waiting.isEmpty, !answer.isStored { lost += released.sorted() }
        }

        return lost
    }

    private func withLock<Result>(_ body: () -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }

        return body()
    }
}
