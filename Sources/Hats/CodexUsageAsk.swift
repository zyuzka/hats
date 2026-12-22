import Foundation

struct CodexUsageAsk {
    let id: String
    let step: CodexUsageStep
    let login: SeenLogin?
}

extension CodexUsageBook {
    func allowsAsking(_ ask: CodexUsageAsk, at now: Date) -> Bool {
        if allowsReading(ask.id, at: now) { return true }
        guard let login = ask.login else { return false }

        return logins.isNew(login, for: ask.id)
    }
}
