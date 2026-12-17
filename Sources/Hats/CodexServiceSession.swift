import Foundation
import NIOCore

final class CodexServiceSession: CodexServiceLink {
    static let callWait: TimeAmount = .seconds(10)

    private let client: CodexServiceClient

    init(client: CodexServiceClient) {
        self.client = client
    }

    func read(_ thread: String) throws -> CodexThreadState {
        let result = try client.call("thread/read", ["threadId": thread], within: Self.callWait)
        guard let state = CodexThreadState.of(result) else { throw CodexServiceError.badAnswer("thread/read") }

        return state
    }

    func findIdle(_ thread: String, within: TimeInterval) throws -> CodexCompaction {
        let idle = client.expectIdle(
            of: thread,
            within: .seconds(Int64(within)),
            hasSeenActive: true
        )
        if try read(thread).status == CodexThreadState.idle { return .idle }

        return findWaitEnd(idle)
    }

    func findLastTurnItems(_ thread: String) throws -> [String] {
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

        return items.map { $0["type"] as? String ?? "" }
    }

    func compact(_ thread: String, within: TimeInterval) throws -> CodexCompaction {
        let idle = client.expectIdle(
            of: thread,
            within: .seconds(Int64(within)),
            hasSeenActive: false
        )
        _ = try client.call("thread/compact/start", ["threadId": thread], within: Self.callWait)

        return findWaitEnd(idle)
    }

    func startTurn(_ thread: String, text: String) throws {
        let input: [[String: Any]] = [["type": "text", "text": text]]
        _ = try client.call("turn/start", ["threadId": thread, "input": input], within: Self.callWait)
    }

    func close() {
        client.close()
    }

    private func findWaitEnd(_ idle: EventLoopFuture<Void>) -> CodexCompaction {
        do {
            try idle.wait()
        } catch CodexServiceError.timedOut {
            return .timedOut
        } catch {
            return .lost(error as? CodexServiceError ?? .badAnswer(String(describing: error)))
        }

        return .idle
    }
}

extension CodexServiceSession: CodexLoginLink {
    func findAccountAfterRereadingLogin() throws -> CodexServiceAccount {
        CodexServiceAccount.of(try client.call("account/read", ["refreshToken": true], within: Self.callWait))
    }
}
