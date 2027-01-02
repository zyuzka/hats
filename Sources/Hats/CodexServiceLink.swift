import Foundation

struct CodexThreadState: Equatable {
    let status: String
    let isEphemeral: Bool
    let hasPath: Bool
    let isRoot: Bool

    static let idle = "idle"
    static let active = "active"

    static func of(_ result: [String: Any]) -> CodexThreadState? {
        guard let thread = result["thread"] as? [String: Any],
              let status = (thread["status"] as? [String: Any])?["type"] as? String
        else { return nil }
        let path = thread["path"] as? String

        return CodexThreadState(
            status: status,
            isEphemeral: thread["ephemeral"] as? Bool ?? true,
            hasPath: !(path ?? "").isEmpty,
            isRoot: thread["parentThreadId"] as? String == nil
        )
    }

    static func isOther(_ status: String) -> Bool {
        status != idle && status != active
    }

    var refusal: String? {
        if status == "notLoaded" { return "notLoaded" }
        if isEphemeral { return "ephemeral" }
        if !hasPath { return "noPath" }
        if !isRoot { return "notRoot" }

        return status == Self.idle ? nil : status
    }
}

protocol CodexServiceLink: AnyObject {
    func read(_ thread: String) throws -> CodexThreadState
    func findIdle(_ thread: String, within: TimeInterval) throws -> CodexIdleWait
    func findLastTurnItems(_ thread: String) throws -> [CodexTurnItem]
    func compact(_ thread: String, within: TimeInterval) throws -> CodexCompaction
    func startTurn(_ thread: String, text: String) throws
    func close()
}

enum CodexIdleWait: Equatable {
    case idle
    case stopped
    case timedOut
    case lost(CodexServiceError)
}

enum CodexCompaction: Equatable {
    case idle
    case stopped(String)
    case timedOut
    case lost(CodexServiceError)
}

enum CodexCompactor: String, Equatable {
    case codex
    case hats
}

enum CodexContinueOutcome: Equatable {
    case done(compactedBy: CodexCompactor, detail: String? = nil)
    case skipped(String, detail: String? = nil)
    case failed(String, detail: String)
}

enum CodexThreadRead {
    case state(CodexThreadState)
    case stop(CodexContinueOutcome)
}
