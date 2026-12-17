import Foundation
import NIOCore

final class CodexServiceIdleWait {
    let thread: String
    let promise: EventLoopPromise<Void>
    var hasSeenActive: Bool

    init(
        thread: String,
        promise: EventLoopPromise<Void>,
        hasSeenActive: Bool
    ) {
        self.thread = thread
        self.promise = promise
        self.hasSeenActive = hasSeenActive
    }
}

extension CodexServiceRPC {
    func expectIdle(
        of thread: String,
        on channel: Channel,
        within: TimeAmount,
        hasSeenActive: Bool
    ) -> EventLoopFuture<Void> {
        let loop = channel.eventLoop
        let promise = loop.makePromise(of: Void.self)
        loop.execute {
            guard !self.isClosed else { return promise.fail(CodexServiceError.closed) }
            let wait = CodexServiceIdleWait(
                thread: thread,
                promise: promise,
                hasSeenActive: hasSeenActive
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
            if type != CodexThreadState.idle {
                wait.hasSeenActive = true
            } else if wait.hasSeenActive {
                wait.promise.succeed(())
            }
        }
    }
}
