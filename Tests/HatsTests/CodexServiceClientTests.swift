import NIOCore
import NIOPosix
import XCTest
@testable import Hats

final class CodexServiceClientTests: XCTestCase {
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

    private func connect() throws -> CodexServiceClient {
        try CodexServiceClient.connect(path: service.path, group: group, within: .seconds(3))
    }

    func testConnectingSaysHelloWithoutTheExperimentalApiAndSaysInitialized() throws {
        try service.start()
        let client = try connect()
        defer { client.close() }
        _ = try client.call("thread/loaded/list", [:], within: .seconds(3))
        let methods = service.received.map(\.method)
        XCTAssertEqual(methods, ["initialize", "initialized", "thread/loaded/list"])
        let capabilities = service.received[0].params["capabilities"] as? [String: Any]
        XCTAssertEqual(capabilities?["experimentalApi"] as? Bool, false)
        let info = service.received[0].params["clientInfo"] as? [String: Any]
        XCTAssertEqual(info?["name"] as? String, "hats")
    }

    func testAThreadReadComesBackAsTheThreadState() throws {
        try service.start()
        service.onCall = { [thread] call in
            call.method == "thread/read" ? (.result(FakeCodexService.thread(thread, status: "idle")), []) : (.result([:]), [])
        }
        let session = CodexServiceSession(client: try connect())
        defer { session.close() }
        let state = try session.read(thread)
        XCTAssertEqual(state, CodexThreadState(status: "idle", isEphemeral: false, hasPath: true, isRoot: true))
        XCTAssertEqual(service.received.last?.params["threadId"] as? String, thread)
    }

    func testRereadingTheLoginAsksForARefreshAndReturnsTheAccountEmail() throws {
        try service.start()
        service.onCall = { call in
            guard call.method == "account/read" else { return (.result([:]), []) }
            return (.result([
                "account": ["type": "chatgpt", "email": "work@example.com"],
                "userId": "user-work",
                "workspaceRouting": ["chatgptAccountId": "acct-work"],
            ]), [])
        }
        let session = CodexServiceSession(client: try connect())
        defer { session.close() }
        let account = try session.findAccountAfterRereadingLogin()
        XCTAssertEqual(account.email, "work@example.com")
        XCTAssertEqual(account.owner, CodexOwner(userID: "user-work", accountID: "acct-work"))
        XCTAssertEqual(service.received.last?.method, "account/read")
        XCTAssertEqual(service.received.last?.params["refreshToken"] as? Bool, true)
    }

    func testAnErrorAnswerIsARefusalWithItsCodeAndMessage() throws {
        try service.start()
        service.onCall = { call in
            call.method == "thread/read" ? (.error(code: -32600, message: "thread not found"), []) : (.result([:]), [])
        }
        let client = try connect()
        defer { client.close() }
        XCTAssertThrowsError(try client.call("thread/read", ["threadId": thread], within: .seconds(3))) {
            XCTAssertEqual($0 as? CodexServiceError, .refused(code: -32600, message: "thread not found"))
        }
    }

    func testCompactionWaitsForTheIdleStatusOfItsOwnThread() throws {
        try service.start()
        service.onCall = { [thread] call in
            guard call.method == "thread/compact/start" else { return (.result([:]), []) }
            return (.result([:]), [
                FakeCodexService.status(thread, "active"),
                FakeCodexService.status("another-thread", "idle"),
                FakeCodexService.status(thread, "idle"),
            ])
        }
        let session = CodexServiceSession(client: try connect())
        defer { session.close() }
        XCTAssertEqual(try session.compact(thread, within: 3), .idle)
    }

    func testACompactionEndsOnAnyOtherStatusOfItsOwnThreadOnly() throws {
        try service.start()
        let status = Locked("systemError")
        service.onCall = { [thread] call in
            guard call.method == "thread/compact/start" else { return (.result([:]), []) }
            return (.result([:]), [
                FakeCodexService.status("another-thread", "systemError"),
                FakeCodexService.status(thread, "active"),
                FakeCodexService.status(thread, status.value),
            ])
        }
        let session = CodexServiceSession(client: try connect())
        defer { session.close() }
        for (sent, expected) in [
            ("systemError", CodexCompaction.stopped("systemError")),
            ("notLoaded", .stopped("notLoaded")),
            ("idle", .idle),
        ] {
            status.value = sent
            XCTAssertEqual(try session.compact(thread, within: 3), expected)
        }
    }

    func testCompactionWithoutIdleInTimeIsFalse() throws {
        try service.start()
        service.onCall = { [thread] call in
            call.method == "thread/compact/start"
                ? (.result([:]), [FakeCodexService.status(thread, "active")])
                : (.result([:]), [])
        }
        let session = CodexServiceSession(client: try connect())
        defer { session.close() }
        XCTAssertEqual(try session.compact(thread, within: 1), .timedOut)
    }

    func testAnIdleBeforeTheCompactionWentActiveDoesNotEndTheWait() throws {
        try service.start()
        service.onCall = { [thread] call in
            call.method == "thread/compact/start"
                ? (.result([:]), [FakeCodexService.status(thread, "idle")])
                : (.result([:]), [])
        }
        let session = CodexServiceSession(client: try connect())
        defer { session.close() }
        XCTAssertEqual(try session.compact(thread, within: 1), .timedOut)
    }

    func testAConnectionLostDuringTheCompactionIsLostNotRefused() throws {
        try service.start()
        service.onCall = { [thread] call in
            call.method == "thread/compact/start"
                ? (.result([:]), [FakeCodexService.status(thread, "active")])
                : (.result([:]), [])
        }
        let client = try connect()
        let session = CodexServiceSession(client: client)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { client.close() }
        XCTAssertEqual(try session.compact(thread, within: 3), .lost(.closed))
    }

    func testWaitingForQuietOfAnIdleThreadEndsAtOnce() throws {
        try service.start()
        service.onCall = { [thread] call in
            call.method == "thread/read" ? (.result(FakeCodexService.thread(thread, status: "idle")), []) : (.result([:]), [])
        }
        let session = CodexServiceSession(client: try connect())
        defer { session.close() }
        XCTAssertEqual(try session.findIdle(thread, within: 1), .idle)
    }

    func testWaitingForQuietOfABusyThreadEndsOnItsIdleStatusWithoutAnActiveOneFirst() throws {
        try service.start()
        service.onCall = { [thread] call in
            guard call.method == "thread/read" else { return (.result([:]), []) }
            return (.result(FakeCodexService.thread(thread, status: "active")), [
                FakeCodexService.status("another-thread", "idle"),
                FakeCodexService.status(thread, "idle"),
            ])
        }
        let session = CodexServiceSession(client: try connect())
        defer { session.close() }
        XCTAssertEqual(try session.findIdle(thread, within: 3), .idle)
    }

    func testWaitingForQuietOfAThreadThatStaysBusyTimesOut() throws {
        try service.start()
        service.onCall = { [thread] call in
            call.method == "thread/read" ? (.result(FakeCodexService.thread(thread, status: "active")), []) : (.result([:]), [])
        }
        let session = CodexServiceSession(client: try connect())
        defer { session.close() }
        XCTAssertEqual(try session.findIdle(thread, within: 1), .timedOut)
    }

    func testWaitingForQuietOfABusyThreadEndsAtOnceWhenItIsUnloaded() throws {
        try assertWaitForQuietStops(on: "notLoaded")
    }

    func testWaitingForQuietOfABusyThreadEndsAtOnceOnASystemError() throws {
        try assertWaitForQuietStops(on: "systemError")
    }

    func testWaitingForQuietOfABusyThreadStillEndsOnIdleAfterActive() throws {
        try service.start()
        service.onCall = { [thread] call in
            guard call.method == "thread/read" else { return (.result([:]), []) }
            return (.result(FakeCodexService.thread(thread, status: "active")), [
                FakeCodexService.status(thread, "active"),
                FakeCodexService.status(thread, "idle"),
            ])
        }
        let session = CodexServiceSession(client: try connect())
        defer { session.close() }
        XCTAssertEqual(try session.findIdle(thread, within: 3), .idle)
    }

    private func assertWaitForQuietStops(on status: String) throws {
        try service.start()
        service.onCall = { [thread] call in
            guard call.method == "thread/read" else { return (.result([:]), []) }
            return (.result(FakeCodexService.thread(thread, status: "active")), [
                FakeCodexService.status(thread, status),
            ])
        }
        let session = CodexServiceSession(client: try connect())
        defer { session.close() }
        let started = Date()
        XCTAssertEqual(try session.findIdle(thread, within: 5), .stopped)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testTheLastTurnIsAskedNewestFirstWithItsItemsAndComesBackAsItemTypes() throws {
        try service.start()
        service.onCall = { call in
            guard call.method == "thread/turns/list" else { return (.result([:]), []) }
            let items: [[String: Any]] = [
                [
                    "type": "userMessage",
                    "id": "1",
                ],
                [
                    "type": "agentMessage",
                    "id": "2",
                    "text": "ok",
                ],
                [
                    "type": "contextCompaction",
                    "id": "3",
                ],
            ]
            return (.result([
                "data": [
                    [
                        "id": "turn",
                        "items": items,
                        "itemsView": "full",
                    ],
                ],
            ]), [])
        }
        let session = CodexServiceSession(client: try connect())
        defer { session.close() }
        XCTAssertEqual(try session.findLastTurnItems(thread), [
            "userMessage",
            "agentMessage",
            "contextCompaction",
        ])
        let call = try XCTUnwrap(service.received.last)
        XCTAssertEqual(call.method, "thread/turns/list")
        XCTAssertEqual(call.params["threadId"] as? String, thread)
        XCTAssertEqual(call.params["limit"] as? Int, 1)
        XCTAssertEqual(call.params["sortDirection"] as? String, "desc")
        XCTAssertEqual(call.params["itemsView"] as? String, "full")
    }

    func testAThreadWithoutTurnsHasNoItemsAndAnAnswerWithoutTurnsIsBad() throws {
        try service.start()
        let answers = Locked<[[String: Any]]>([
            [
                "data": [],
            ],
            [:],
            [
                "data": [
                    [
                        "id": "turn",
                    ],
                ],
            ],
        ])
        service.onCall = { call in
            guard call.method == "thread/turns/list" else { return (.result([:]), []) }
            var next: [String: Any] = [:]
            answers.mutate { next = $0.removeFirst() }
            return (.result(next), [])
        }
        let session = CodexServiceSession(client: try connect())
        defer { session.close() }
        XCTAssertEqual(try session.findLastTurnItems(thread), [])
        for _ in 0..<2 {
            XCTAssertThrowsError(try session.findLastTurnItems(thread)) {
                XCTAssertEqual($0 as? CodexServiceError, .badAnswer("thread/turns/list"))
            }
        }
    }

    func testARequestFromTheServiceIsReportedAndNotAnswered() throws {
        try service.start()
        let methods = Locked<[String]>([])
        service.onCall = { call in
            call.method == "thread/loaded/list"
                ? (.result([:]), [["id": 900, "method": "item/commandExecution/requestApproval", "params": [:]]])
                : (.result([:]), [])
        }
        let client = try CodexServiceClient.connect(path: service.path, group: group, within: .seconds(3)) { method in
            methods.mutate { $0.append(method) }
        }
        defer { client.close() }
        _ = try client.call("thread/loaded/list", [:], within: .seconds(3))
        let deadline = Date().addingTimeInterval(2)
        while methods.value.isEmpty, Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertEqual(methods.value, ["item/commandExecution/requestApproval"])
        XCTAssertEqual(service.received.map(\.method), ["initialize", "initialized", "thread/loaded/list"])
    }

    func testAnAnswerInTwoFramesIsPutTogether() throws {
        try service.start()
        service.onCall = { [thread] call in
            call.method == "thread/read" ? (.fragmented(FakeCodexService.thread(thread, status: "active")), []) : (.result([:]), [])
        }
        let session = CodexServiceSession(client: try connect())
        defer { session.close() }
        XCTAssertEqual(try session.read(thread).status, "active")
    }

    func testAPingIsAnsweredWithAPong() throws {
        try service.start()
        let client = try connect()
        defer { client.close() }
        service.ping("are you there")
        let deadline = Date().addingTimeInterval(2)
        while service.pongsReceived.isEmpty, Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertEqual(service.pongsReceived, ["are you there"])
    }

    func testATurnCarriesTheTextAsOneTextInput() throws {
        try service.start()
        let session = CodexServiceSession(client: try connect())
        defer { session.close() }
        try session.startTurn(thread, text: CodexContinueSteps.text)
        let call = try XCTUnwrap(service.received.last)
        XCTAssertEqual(call.method, "turn/start")
        XCTAssertEqual(call.params["threadId"] as? String, thread)
        let input = call.params["input"] as? [[String: Any]]
        XCTAssertEqual(input?.count, 1)
        XCTAssertEqual(input?.first?["type"] as? String, "text")
        XCTAssertEqual(input?.first?["text"] as? String, CodexContinueSteps.text)
    }

    func testAnUnansweredCallTimesOut() throws {
        try service.start()
        service.onCall = { call in call.method == "thread/read" ? (.silence, []) : (.result([:]), []) }
        let client = try connect()
        defer { client.close() }
        XCTAssertThrowsError(try client.call("thread/read", [:], within: .milliseconds(300))) {
            XCTAssertEqual($0 as? CodexServiceError, .timedOut("thread/read"))
        }
    }

    func testNoSocketIsNoService() {
        XCTAssertThrowsError(try connect()) {
            XCTAssertEqual(($0 as? CodexServiceError)?.reason, "noService")
        }
    }

    func testARefusedUpgradeIsAHandshakeFailure() throws {
        try service.start(upgrades: false)
        XCTAssertThrowsError(try connect()) {
            XCTAssertEqual($0 as? CodexServiceError, .handshake("status 403"))
        }
    }
}
