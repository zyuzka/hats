import NIOCore
import NIOPosix
import XCTest
@testable import Hats

final class CodexServiceLargeTurnTests: XCTestCase {
    private let thread = "01a1f45d-1f8b-70d2-9802-e99966ada0d2"
    private var service: FakeCodexService!
    private var group: MultiThreadedEventLoopGroup!

    override func setUpWithError() throws {
        try super.setUpWithError()
        service = FakeCodexService()
        group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    }

    override func tearDown() {
        service.stop()
        try? group.syncShutdownGracefully()
        super.tearDown()
    }

    func testATurnOf17MiBWithACompactionAfterTheFinalAnswerIsReadAndCounted() throws {
        try service.start()
        let picture = String(repeating: "A", count: 17 * 1024 * 1024)
        service.onCall = { call in
            guard call.method == "thread/turns/list" else { return (.result([:]), []) }
            let items: [[String: Any]] = [
                [
                    "type": "userMessage",
                    "id": "1",
                    "content": [
                        [
                            "type": "image",
                            "url": "data:image/png;base64,\(picture)",
                        ],
                    ],
                ],
                [
                    "type": "agentMessage",
                    "id": "2",
                    "text": "ok",
                    "phase": "final_answer",
                ],
                [
                    "type": "contextCompaction",
                    "id": "3",
                ],
                [
                    "type": "commandExecution",
                    "id": "4",
                ],
            ]
            return (.result([
                "data": [
                    [
                        "id": "turn",
                        "items": items,
                    ],
                ],
            ]), [])
        }
        let client = try CodexServiceClient.connect(
            path: service.path,
            group: group,
            within: .seconds(3)
        )
        let session = CodexServiceSession(client: client)
        defer { session.close() }

        let items = try session.findLastTurnItems(thread)

        XCTAssertEqual(items, [
            CodexTurnItem(type: "userMessage", phase: nil),
            CodexTurnItem(type: "agentMessage", phase: "final_answer"),
            CodexTurnItem(type: "contextCompaction", phase: nil),
            CodexTurnItem(type: "commandExecution", phase: nil),
        ])
        XCTAssertTrue(CodexContinueSteps.isEndedByCompaction(items))
    }
}
