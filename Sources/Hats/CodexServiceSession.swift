import Foundation
import NIOCore

final class CodexServiceSession: CodexServiceLink {
    static let callWait: TimeAmount = .seconds(10)

    private let client: CodexServiceClient

    init(client: CodexServiceClient) {
        self.client = client
    }

    func read(_ thread: String) throws -> CodexThreadState {
        let result = try client.call(
            "thread/read",
            [
                "threadId": thread,
            ],
            within: Self.callWait
        )
        guard let state = CodexThreadState.of(result) else { throw CodexServiceError.badAnswer("thread/read") }

        return state
    }

    func findIdle(_ thread: String, within: TimeInterval) throws -> CodexIdleWait {
        let quiet = client.expectIdle(
            of: thread,
            within: .seconds(Int64(within)),
            hasSeenActive: true,
            isEndedByOtherStatus: true
        )
        let status = try read(thread).status
        if status == CodexThreadState.idle { return .idle }
        if CodexThreadState.isOther(status) { return .stopped }

        return findWaitEnd(timedOut: .timedOut, lost: CodexIdleWait.lost) {
            try quiet.wait() == CodexThreadState.idle ? .idle : .stopped
        }
    }

    func findLastTurnItems(_ thread: String) throws -> [CodexTurnItem] {
        let method = "thread/turns/list"
        let params: [String: Any] = [
            "threadId": thread,
            "limit": 1,
            "sortDirection": "desc",
            "itemsView": "full",
        ]
        let result = try client.call(
            method,
            params,
            within: Self.callWait
        )
        guard let turns = result["data"] as? [[String: Any]] else { throw CodexServiceError.badAnswer(method) }
        guard let last = turns.first else { return [] }
        guard let items = last["items"] as? [[String: Any]] else { throw CodexServiceError.badAnswer(method) }

        return items.map(CodexTurnItem.of)
    }

    func compact(_ thread: String, within: TimeInterval) throws -> CodexCompaction {
        let idle = client.expectIdle(
            of: thread,
            within: .seconds(Int64(within)),
            hasSeenActive: false,
            isEndedByOtherStatus: true
        )
        _ = try client.call(
            "thread/compact/start",
            [
                "threadId": thread,
            ],
            within: Self.callWait
        )

        return findWaitEnd(timedOut: .timedOut, lost: CodexCompaction.lost) {
            let status = try idle.wait()
            return status == CodexThreadState.idle ? .idle : .stopped(status)
        }
    }

    func startTurn(_ thread: String, text: String) throws {
        let input: [[String: Any]] = [
            [
                "type": "text",
                "text": text,
            ],
        ]
        let params: [String: Any] = [
            "threadId": thread,
            "input": input,
        ]
        _ = try client.call(
            "turn/start",
            params,
            within: Self.callWait
        )
    }

    func close() {
        client.close()
    }

    private func findWaitEnd<End>(
        timedOut: End,
        lost: (CodexServiceError) -> End,
        _ wait: () throws -> End
    ) -> End {
        do {
            return try wait()
        } catch CodexServiceError.timedOut {
            return timedOut
        } catch {
            return lost(CodexServiceError.create(from: error))
        }
    }
}

extension CodexServiceSession: CodexLoginLink {
    func findAccountAfterRereadingLogin() throws -> CodexServiceAccount {
        try findAccount(refreshesToken: true)
    }

    func findHeldAccount() throws -> CodexServiceAccount {
        try findAccount(refreshesToken: false)
    }

    private func findAccount(refreshesToken: Bool) throws -> CodexServiceAccount {
        let result = try client.call(
            "account/read",
            [
                "refreshToken": refreshesToken,
            ],
            within: Self.callWait
        )

        return CodexServiceAccount.of(result)
    }
}
