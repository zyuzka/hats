import Foundation
import NIOCore
import NIOPosix

extension CodexContinueRun {
    static let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)

    static func connectToTheService(
        _ path: String,
        onRequest: @escaping (String) -> Void
    ) throws -> CodexServiceLink {
        let client = try CodexServiceClient.connect(
            path: path,
            group: group,
            onRequest: onRequest
        )

        return CodexServiceSession(client: client)
    }
}
