import Foundation

extension CodexUsagePoll {
    static func perform(
        _ ask: CodexUsageAsk,
        now: () -> Date,
        send: (URLRequest) -> (status: Int, body: Data?)
    ) -> CodexUsageRead {
        switch ask.step {
        case .trouble(let trouble):
            return CodexUsageRead(
                id: ask.id,
                sentAt: ask.askedAt,
                outcome: .failed(trouble),
                isWorn: ask.isWorn
            )
        case .read(let token, let accountID):
            let sentAt = now()
            let reply = send(CodexUsageFetch.request(token: token, accountID: accountID))
            let outcome = CodexUsageFetch.outcome(status: reply.status, body: reply.body)

            return CodexUsageRead(
                id: ask.id,
                sentAt: sentAt,
                outcome: outcome,
                isWorn: ask.isWorn
            )
        }
    }
}
