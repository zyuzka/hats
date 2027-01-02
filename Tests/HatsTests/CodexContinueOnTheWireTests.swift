import NIOPosix
import XCTest
@testable import Hats

final class CodexContinueOnTheWireTests: XCTestCase {
    private let thread = "01a1f45d-1f8b-70d2-9802-e99966ada0d2"
    private var service: FakeCodexService!
    private var group: MultiThreadedEventLoopGroup!

    override func setUpWithError() throws {
        try super.setUpWithError()
        service = FakeCodexService()
        group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        try service.start()
    }

    override func tearDown() {
        service.stop()
        try? group.syncShutdownGracefully()
        super.tearDown()
    }

    private func answer(compactingWith statuses: [String]) {
        service.onCall = { [thread] call in
            switch call.method {
            case "thread/read":
                return (.result(FakeCodexService.thread(thread, status: "idle")), [])
            case "thread/turns/list":
                return (.result(["data": [["items": [["type": "userMessage"], ["type": "agentMessage"]]]]]), [])
            case "thread/compact/start":
                return (.result([:]), statuses.map { FakeCodexService.status(thread, $0) })
            default:
                return (.result([:]), [])
            }
        }
    }

    private func connect() throws -> CodexServiceSession {
        CodexServiceSession(client: try CodexServiceClient.connect(
            path: service.path,
            group: group,
            within: .seconds(3)
        ))
    }

    private func getKeys(of method: String) -> [[String]] {
        service.received.filter { $0.method == method }.map { $0.params.keys.sorted() }
    }

    func testContinuingAThreadCarriesNoPermissionsModelOrFolderAndResumesNothing() throws {
        answer(compactingWith: ["active", "idle"])
        let session = try connect()
        defer { session.close() }

        let (outcome, _) = CodexContinueSteps.run(thread, on: session) { _ in nil }

        XCTAssertEqual(outcome, .done(compactedBy: .hats))
        XCTAssertEqual(getKeys(of: "turn/start"), [["input", "threadId"]], "the thread keeps its own permissions")
        XCTAssertEqual(getKeys(of: "thread/compact/start"), [["threadId"]])
        let input = service.received.last { $0.method == "turn/start" }?.params["input"] as? [[String: Any]]
        XCTAssertEqual(input?.map { $0.keys.sorted() }, [["text", "type"]])
        XCTAssertEqual(Set(service.received.map(\.method)), [
            "initialize",
            "initialized",
            "thread/read",
            "thread/turns/list",
            "thread/compact/start",
            "turn/start",
        ], "no thread is resumed, forked or started")
    }

    func testACompactionThatEndsInASystemErrorIsNotReportedAsATimeout() throws {
        answer(compactingWith: ["active", "systemError"])
        let session = try connect()
        defer { session.close() }

        let end = try session.compact(thread, within: 3)

        XCTAssertNotEqual(end, .timedOut, "the service said systemError, and Hats waited for idle to the end")
        XCTAssertNotEqual(end, .idle, "a failed compaction must not be followed by a turn")
    }
}
