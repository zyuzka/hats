import Foundation

struct CodexUsageAsk {
    let id: String
    let step: CodexUsageStep
    let isWorn: Bool
    let askedAt: Date

    var login: SeenLogin? { step.getLogin(isWorn: isWorn) }
}

extension CodexUsageBook {
    func allowsAsking(_ ask: CodexUsageAsk, at now: Date) -> Bool {
        if allowsReading(ask.id, at: now) { return true }
        guard let login = ask.login else { return true }

        return logins.isNew(login, for: ask.id)
    }
}
