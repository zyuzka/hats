import Foundation

typealias CodexNewTurnCheck = () -> Bool

enum CodexContinueSteps {
    static let text = "Hats: this thread was compacted at the save threshold. Continue the task from your resume note. "
        + "If the note says the task is done, say so in one line and stop."
    static let compactWait: TimeInterval = 60
    static let quietWait: TimeInterval = 60
    static let active = "active"
    static let compaction = "contextCompaction"
    static let answer = "agentMessage"

    static func run(
        _ thread: String,
        on link: CodexServiceLink,
        hasNewTurn: CodexNewTurnCheck = { false }
    ) -> (outcome: CodexContinueOutcome, compacted: Bool) {
        if let stop = findStopBeforeCompaction(thread, on: link, hasNewTurn: hasNewTurn) { return (stop, false) }
        let (isCompactedByCodex, turnsDetail) = findCodexCompaction(thread, on: link)
        if !isCompactedByCodex, let stop = findStopOfHatsCompaction(thread, on: link) { return stop }
        if let stop = check(thread, on: link) { return (stop, true) }
        do {
            try link.startTurn(thread, text: text)
        } catch {
            return (failure("turnRefused", error), true)
        }

        return (.done(compactedBy: isCompactedByCodex ? "codex" : "hats", detail: turnsDetail), true)
    }

    static func isCompactedAfterLastAnswer(_ items: [String]) -> Bool {
        guard let compaction = items.lastIndex(of: Self.compaction) else { return false }
        guard let answer = items.lastIndex(of: Self.answer) else { return true }

        return compaction > answer
    }

    private static func findStopBeforeCompaction(
        _ thread: String,
        on link: CodexServiceLink,
        hasNewTurn: CodexNewTurnCheck
    ) -> CodexContinueOutcome? {
        var idleReads = 0
        var hasWaited = false
        while idleReads < 2 {
            let state: CodexThreadState
            switch findState(thread, on: link) {
            case .stop(let stop): return stop
            case .state(let read): state = read
            }
            guard let refusal = state.refusal else {
                idleReads += 1
                continue
            }
            guard refusal == active, !hasWaited else { return .skipped(refusal) }
            hasWaited = true
            idleReads = 0
            if let stop = findStopAfterWaiting(thread, on: link) { return stop }
            if hasNewTurn() { return .skipped("newTurn") }
        }

        return nil
    }

    private static func findStopAfterWaiting(_ thread: String, on link: CodexServiceLink) -> CodexContinueOutcome? {
        do {
            switch try link.findIdle(thread, within: quietWait) {
            case .idle:
                return nil
            case .timedOut:
                return .skipped(active, detail: "no idle within \(Int(quietWait)) s")
            case .lost(let error):
                return failure("readFailed", error)
            }
        } catch {
            return failure("readFailed", error)
        }
    }

    private static func findCodexCompaction(_ thread: String, on link: CodexServiceLink) -> (Bool, String?) {
        do {
            return (isCompactedAfterLastAnswer(try link.findLastTurnItems(thread)), nil)
        } catch {
            let detail = (error as? CodexServiceError).map { "\($0.reason): \($0.detail)" } ?? String(describing: error)
            return (false, "turnsFailed \(detail)")
        }
    }

    private static func findStopOfHatsCompaction(
        _ thread: String,
        on link: CodexServiceLink
    ) -> (outcome: CodexContinueOutcome, compacted: Bool)? {
        do {
            switch try link.compact(thread, within: compactWait) {
            case .idle:
                return nil
            case .timedOut:
                return (.failed("compactTimeout", detail: "no idle within \(Int(compactWait)) s"), true)
            case .lost(let error):
                return (failure("compactLost", error), true)
            }
        } catch {
            return (failure("compactRefused", error), false)
        }
    }

    private static func check(_ thread: String, on link: CodexServiceLink) -> CodexContinueOutcome? {
        switch findState(thread, on: link) {
        case .stop(let stop): return stop
        case .state(let state): return state.refusal.map { .skipped($0) }
        }
    }

    private static func findState(
        _ thread: String,
        on link: CodexServiceLink
    ) -> CodexThreadRead {
        do {
            return .state(try link.read(thread))
        } catch let error as CodexServiceError where error.reason == "refused" {
            return .stop(.skipped("notLoaded", detail: error.detail))
        } catch {
            return .stop(failure("readFailed", error))
        }
    }

    private static func failure(_ reason: String, _ error: Error) -> CodexContinueOutcome {
        let detail = (error as? CodexServiceError).map { "\($0.reason): \($0.detail)" } ?? String(describing: error)

        return .failed(reason, detail: detail)
    }
}
