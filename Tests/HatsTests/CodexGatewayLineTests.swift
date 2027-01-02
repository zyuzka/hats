import NIOCore
import NIOHTTP1
import NIOPosix
import XCTest
@testable import Hats

final class CodexGatewayLineTests: CodexGatewayTestCase {
    private struct EndRefused: Error {}

    private final class EndRefuser: ChannelOutboundHandler, @unchecked Sendable {
        typealias OutboundIn = HTTPServerResponsePart

        func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
            if case .end = unwrapOutboundIn(data) { return promise?.fail(EndRefused()) ?? () }
            context.write(data, promise: promise)
        }
    }

    private func request(_ path: String = "responses", extra: String = "") -> String {
        "POST /\(secret)/codex/\(path) HTTP/1.1\r\nHost: 127.0.0.1\r\n\(extra)Content-Length: 2\r\n\r\n{}"
    }

    private func firstStallsThenOK() {
        let count = Locked(0)
        answers = { _ in
            let index = count.mutate { value -> Int in
                value += 1
                return value
            }
            return index == 1 ? .stalled(seconds: 0.6) : .fixed(status: 200, headers: [:], body: "{}")
        }
    }

    func testATooLargeRequestBehindARunningOneIsRefusedOnlyAfterTheFirstAnswerEnds() throws {
        gateway.maxBodyBytes = 1024
        wear("hat-work", workLogin)
        firstStallsThenOK()
        let client = try RawHTTPClient.Connection(port: port)
        defer { client.hangUp() }
        let tooLarge = "POST /\(secret)/codex/responses HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 1048576\r\n\r\n"

        try client.send(request() + tooLarge)

        waitUntil("the refusal arrives") { client.received.contains("413") }
        let answers = client.received.components(separatedBy: "HTTP/1.1 ")
        XCTAssertEqual(answers.count, 3, client.received)
        XCTAssertTrue(answers[1].hasPrefix("200"), "the refusal was written into the middle of the first answer")
        XCTAssertTrue(answers.last?.hasPrefix("413") ?? false)
    }

    func testAnAnswerThatClosesTheConnectionStartsNothingQueuedBehindIt() throws {
        wear("hat-work", workLogin)
        firstStallsThenOK()
        let client = try RawHTTPClient.Connection(port: port)
        defer { client.hangUp() }

        let upgrade = "GET /\(secret)/codex/responses HTTP/1.1\r\nHost: 127.0.0.1\r\nUpgrade: websocket\r\n\r\n"

        let hush = Locked<CodexHush?>(nil)
        defer { hush.value?.settle() }

        try client.send(request() + upgrade + request())
        waitUntil("the first request is in the air") { gateway.quiet.inFlight == 1 }
        gateway.quiet.hush(.wear) { hush.value = $0 }

        try client.waitUntilTheServerHangsUp()
        XCTAssertTrue(client.received.contains("426"), client.received)
        XCTAssertEqual(gateway.quiet.heldCount, 0, "a request queued behind a closing answer was started")
    }

    func testAClientThatQueuesTooManyRequestsIsHungUpOn() throws {
        wear("hat-work", workLogin)
        firstStallsThenOK()
        let client = try RawHTTPClient.Connection(port: port)
        defer { client.hangUp() }

        try client.send(String(repeating: request(), count: CodexGatewayLine.mostWaiting + 3))

        try client.waitUntilTheServerHangsUp()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertLessThanOrEqual(seen.value.count, 1, "nothing queued was started after the hang-up")
        waitUntil("no flight is left in the air") { gateway.quiet.inFlight == 0 }
    }

    func testAFailedEndWriteClosesTheConnectionInsteadOfLeavingTheQueueStuck() throws {
        wear("hat-work", workLogin)
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        defer { try? group.syncShutdownGracefully() }
        let listener = try ServerBootstrap(group: group)
            .childChannelInitializer { [gateway] channel in
                channel.pipeline.configureHTTPServerPipeline(withPipeliningAssistance: false, withErrorHandling: false).flatMap {
                    channel.pipeline.addHandlers([EndRefuser(), CodexGatewayHandler(server: gateway!)])
                }
            }
            .bind(host: "127.0.0.1", port: 0)
            .wait()
        defer { try? listener.close().wait() }
        let client = try RawHTTPClient.Connection(port: try XCTUnwrap(listener.localAddress?.port))
        defer { client.hangUp() }

        try client.send(request() + request())

        try client.waitUntilTheServerHangsUp(timeout: 5)
        XCTAssertEqual(seen.value.count, 1, "a later request was answered on a broken stream")
    }

    func testABrokenSecondRequestIsNotAnsweredAheadOfTheFirst() throws {
        wear("hat-work", workLogin)
        firstStallsThenOK()
        let client = try RawHTTPClient.Connection(port: port)
        defer { client.hangUp() }

        try client.send(request() + "THIS IS NOT HTTP\r\n\r\n")

        try client.waitUntilTheServerHangsUp()
        let answers = client.received.components(separatedBy: "HTTP/1.1 ")
        XCTAssertEqual(answers.count, 3, client.received)
        XCTAssertTrue(answers[1].hasPrefix("200"), "something was answered ahead of the first: \(client.received)")
        XCTAssertTrue(answers.last?.hasPrefix("400") ?? false, "the unreadable request got no answer: \(client.received)")
    }

    func testAnUnreadableRequestOnAnIdleConnectionIsAnswered400AndClosed() throws {
        let client = try RawHTTPClient.Connection(port: port)
        defer { client.hangUp() }

        try client.send("THIS IS NOT HTTP\r\n\r\n")

        try client.waitUntilTheServerHangsUp()
        XCTAssertTrue(client.received.hasPrefix("HTTP/1.1 400"), "the client got no answer: \(client.received)")
        XCTAssertEqual(seen.value.count, 0)
    }

    func testTooManyQueuedRequestsLetTheRunningAnswerEndWhole() throws {
        wear("hat-work", workLogin)
        firstStallsThenOK()
        let client = try RawHTTPClient.Connection(port: port)
        defer { client.hangUp() }

        try client.send(String(repeating: request(), count: CodexGatewayLine.mostWaiting + 3))

        try client.waitUntilTheServerHangsUp()
        XCTAssertTrue(client.received.hasPrefix("HTTP/1.1 200"), "the running answer was cut: \(client.received)")
        XCTAssertEqual(client.received.components(separatedBy: "HTTP/1.1 ").count, 2, client.received)
    }

    func testASecondErrorBehindARunningAnswerKeepsTheOwed400() throws {
        wear("hat-work", workLogin)
        firstStallsThenOK()
        let client = try RawHTTPClient.Connection(port: port)
        defer { client.hangUp() }
        try client.send(request() + "THIS IS NOT HTTP\r\n\r\n")
        Thread.sleep(forTimeInterval: 0.2)

        try client.send("STILL NOT HTTP\r\n\r\n")

        try client.waitUntilTheServerHangsUp()
        let answers = client.received.components(separatedBy: "HTTP/1.1 ")
        XCTAssertTrue(answers.last?.hasPrefix("400") ?? false, "the second error cleared the owed 400: \(client.received)")
    }
}
