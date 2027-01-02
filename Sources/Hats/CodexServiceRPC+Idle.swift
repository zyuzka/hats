import Foundation
import NIOCore

final class CodexServiceIdleWait {
    let thread: String
    let promise: EventLoopPromise<String>
    let isEndedByOtherStatus: Bool
    var hasSeenActive: Bool

    init(
        thread: String,
        promise: EventLoopPromise<String>,
        hasSeenActive: Bool,
        isEndedByOtherStatus: Bool
    ) {
        self.thread = thread
        self.promise = promise
        self.hasSeenActive = hasSeenActive
        self.isEndedByOtherStatus = isEndedByOtherStatus
    }
}

extension CodexServiceRPC {
    func expectIdle(
        of thread: String,
        on channel: Channel,
        within: TimeAmount,
        hasSeenActive: Bool,
        isEndedByOtherStatus: Bool
    ) -> EventLoopFuture<String> {
        let loop = channel.eventLoop
        let promise = loop.makePromise(of: String.self)
        loop.execute {
            guard !self.isClosed else { return promise.fail(CodexServiceError.closed) }
            let wait = CodexServiceIdleWait(
                thread: thread,
                promise: promise,
                hasSeenActive: hasSeenActive,
                isEndedByOtherStatus: isEndedByOtherStatus
            )
            self.waits.append(wait)
            let timeout = loop.scheduleTask(in: within) {
                promise.fail(CodexServiceError.timedOut("idle status"))
            }
            promise.futureResult.whenComplete { _ in
                timeout.cancel()
                self.waits.removeAll { $0.promise.futureResult === promise.futureResult }
            }
        }

        return promise.futureResult
    }

    func noteStatus(_ params: [String: Any]) {
        guard let thread = params["threadId"] as? String,
              let type = (params["status"] as? [String: Any])?["type"] as? String
        else { return }
        for wait in waits where wait.thread == thread {
            if wait.isEndedByOtherStatus, CodexThreadState.isOther(type) {
                wait.promise.succeed(type)
            } else if type != CodexThreadState.idle {
                wait.hasSeenActive = true
            } else if wait.hasSeenActive {
                wait.promise.succeed(type)
            }
        }
    }
}
