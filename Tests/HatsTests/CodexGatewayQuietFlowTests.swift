import XCTest
@testable import Hats

final class CodexGatewayQuietFlowTests: CodexGatewayTestCase {
    private let spareLogin = CodexFixture.login(
        CodexFixture.Person(user: "user-spare", account: "acct-spare", email: "spare@example.com"),
        refresh: "spare-1"
    )
    private let events = Locked<[String]>([])

    override func setUpWithError() throws {
        try super.setUpWithError()
        gateway.quiet.afterTheWrite = 0.4
        gateway.quiet.longestWait = 10
    }

    private func askLater(_ path: String = "codex/responses") -> (XCTestExpectation, Locked<CodexGatewayReply?>, URLSessionDataTask) {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/\(secret)/\(path)")!)
        request.httpMethod = "POST"
        request.httpBody = Data(#"{"input":[]}"#.utf8)
        let reply = Locked<CodexGatewayReply?>(nil)
        let done = expectation(description: path)
        let task = URLSession.shared.dataTask(with: request) { data, response, _ in
            let http = response as? HTTPURLResponse
            reply.value = CodexGatewayReply(
                status: http?.statusCode ?? 0,
                body: data.map { String(decoding: $0, as: UTF8.self) } ?? "",
                headers: http?.allHeaderFields ?? [:]
            )
            done.fulfill()
        }
        task.resume()

        return (done, reply, task)
    }

    @discardableResult
    private func writeTheFile(_ hat: String, _ login: Data) -> DispatchSemaphore {
        let wrote = DispatchSemaphore(value: 0)
        gateway.quiet.hush(.wear) { [unowned self] hush in
            events.mutate { $0.append("write") }
            wear(hat, login)
            hush.noteTheDiskTouched()
            hush.settle()
            wrote.signal()
        }

        return wrote
    }

    func testAStreamInTheAirEndsBeforeTheWriteAndARequestDuringTheWaitGoesAfterThePauseOnTheNewHat() throws {
        wear("hat-work", workLogin)
        let chunks = (0..<10).map { "data: {\"n\":\($0)}\n\n" }
        answers = { [unowned self] request in
            events.mutate { $0.append("upstream " + (request.headers["authorization"] ?? "-")) }
            guard request.headers["authorization"] == "Bearer " + token(workLogin) else {
                return .fixed(status: 200, headers: [:], body: #"{"on":"next"}"#)
            }
            return .stream(chunks: chunks, gap: 0.1)
        }
        let (streamed, stream, _) = askLater()
        waitUntil("the stream started") { gateway.quiet.inFlight == 1 }

        let wrote = writeTheFile("hat-personal", personalLogin)
        let (asked, next, _) = askLater()

        XCTAssertFalse(hasHappened(wrote, within: 0.3), "the write waits for the stream")
        XCTAssertTrue(hasHappened(wrote, within: 5))
        wait(for: [streamed, asked], timeout: 10)
        XCTAssertEqual(stream.value?.body, chunks.joined(), "the stream reached Codex whole, on the old login")
        XCTAssertEqual(next.value?.body, #"{"on":"next"}"#)
        XCTAssertEqual(events.value, [
            "upstream Bearer " + token(workLogin),
            "write",
            "upstream Bearer " + token(personalLogin),
        ], "nothing went to OpenAI between the start of the wait and the end of the pause")
    }

    func testARequestHeldByTheGateWaitsOutThePauseAfterTheWrite() throws {
        wear("hat-work", workLogin)
        let sent = Locked<[Date]>([])
        answers = { _ in
            sent.mutate { $0.append(Date()) }
            return .fixed(status: 200, headers: [:], body: "{}")
        }
        let wrote = expectation(description: "written")
        let writtenAt = Locked<Date?>(nil)
        gateway.quiet.hush(.wear) { hush in
            writtenAt.value = Date()
            hush.noteTheDiskTouched()
            hush.settle()
            wrote.fulfill()
        }
        wait(for: [wrote], timeout: 2)

        let (asked, _, _) = askLater()

        wait(for: [asked], timeout: 5)
        let gap = try XCTUnwrap(sent.value.first).timeIntervalSince(try XCTUnwrap(writtenAt.value))
        XCTAssertGreaterThanOrEqual(gap, 0.35, "the request left before the pause after the write was over")
    }

    func testAHeldRequestWhoseClientWentAwayIsNeverSent() throws {
        wear("hat-work", workLogin)
        let reached = expectation(description: "the writer goes")
        let hush = Locked<CodexHush?>(nil)
        gateway.quiet.hush(.wear) { given in
            hush.value = given
            reached.fulfill()
        }
        wait(for: [reached], timeout: 2)
        let client = try RawHTTPClient.Connection(port: port)
        try client.send("POST /\(secret)/codex/responses HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 2\r\n\r\n{}")
        waitUntil("the request is held") { gateway.quiet.heldCount == 1 }

        client.hangUp()
        Thread.sleep(forTimeInterval: 0.3)
        hush.value?.settle()
        Thread.sleep(forTimeInterval: 0.5)

        XCTAssertEqual(seen.value.count, 0, "a request whose client is gone is dropped, not sent")
        XCTAssertEqual(gateway.quiet.inFlight, 0)
    }

    func testAnAttemptRefusedWithALimitOrA401LeavesTheCountBeforeTheBrokerIsAsked() {
        wear("hat-work", workLogin)
        let countAtTheBroker = Locked<[Int]>([])
        answers = { request in
            request.path.hasSuffix("responses")
                ? .fixed(status: 429, headers: [:], body: Self.limitBody())
                : .fixed(status: 401, headers: [:], body: "{}")
        }
        broker.onLimit = { [unowned self] _, _ in
            countAtTheBroker.mutate { $0.append(gateway.quiet.inFlight) }
            return nil
        }
        broker.onUnauthorized = { [unowned self] _ in
            countAtTheBroker.mutate { $0.append(gateway.quiet.inFlight) }
            return .needsSignIn
        }

        XCTAssertEqual(ask().status, 429)
        XCTAssertEqual(ask("codex/models", method: "GET").status, 400)

        XCTAssertEqual(countAtTheBroker.value, [0, 0], "the refused attempt still counted, so its own writer would wait for it")
        XCTAssertEqual(gateway.quiet.inFlight, 0)
    }

    func testARetryHeldByTheGateGoesOnTheLoginInTheFileNotTheOneTheBrokerNamed() {
        wear("hat-work", workLogin)
        answers = { [unowned self] request in
            request.headers["authorization"] == "Bearer " + token(workLogin)
                ? .fixed(status: 429, headers: [:], body: Self.limitBody())
                : .fixed(status: 200, headers: [:], body: "{}")
        }
        broker.onLimit = { [unowned self] _, _ in
            let named = wear("hat-personal", personalLogin)
            writeTheFile("hat-spare", spareLogin)
            return named
        }

        XCTAssertEqual(ask().status, 200)

        XCTAssertEqual(seen.value.count, 2)
        XCTAssertEqual(lastSeen?.headers["authorization"], "Bearer " + token(spareLogin),
                       "the retry went on the hat the broker named before the second write")
    }

    func testTheFirstAnswerAfterThePauseIsJournaledWithItsStatus() throws {
        wear("hat-work", workLogin)
        XCTAssertTrue(hasHappened(writeTheFile("hat-personal", personalLogin), within: 2))

        XCTAssertEqual(ask().status, 200)
        XCTAssertEqual(ask().status, 200)

        let lines = journaled.value.filter { $0.operation == "codexGateway.quietReleased" }.map(\.line)
        XCTAssertEqual(lines.count, 1, "only the first request after the pause is journaled")
        XCTAssertEqual(lines.first?["status"], "200")
        XCTAssertEqual(lines.first?["hat"], "hat-pers")
        let quietLine = try XCTUnwrap(journaled.value.first { $0.operation == "codexGateway.quiet" }?.line)
        XCTAssertEqual(quietLine["writer"], "wear")
        XCTAssertEqual(quietLine["outcome"], "quiet")
    }

    func testAFlightLandsWhenCodexHangsUpInTheMiddleOfTheStream() throws {
        wear("hat-work", workLogin)
        answers = { _ in .stallsAfter(chunks: ["data: {\"n\":0}\n\n"]) }
        let client = try RawHTTPClient.Connection(port: port)
        try client.send("POST /\(secret)/codex/responses HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 2\r\n\r\n{}")
        try client.waitUntilTheBodyStarts()
        XCTAssertEqual(gateway.quiet.inFlight, 1)

        client.hangUp()

        waitUntil("the cancelled attempt leaves the count") { gateway.quiet.inFlight == 0 }
    }

    func testAFlightLandsWhenOpenAICutsTheStream() throws {
        wear("hat-work", workLogin)
        answers = { _ in .cutAfter(body: "data: {\"n\":0}\n\n", delay: 1) }
        let client = try RawHTTPClient.Connection(port: port)
        defer { client.hangUp() }
        try client.send("POST /\(secret)/codex/responses HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 2\r\n\r\n{}")
        try client.waitUntilTheBodyStarts()
        XCTAssertEqual(gateway.quiet.inFlight, 1)

        waitUntil("the cut attempt leaves the count") { gateway.quiet.inFlight == 0 }

        try client.waitUntilTheServerHangsUp()
    }

    private func keepAliveRequest(_ path: String) -> String {
        "POST /\(secret)/codex/\(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 2\r\n\r\n{}"
    }

    func testASecondPipelinedRequestWaitsForTheFirstToBeAnswered() throws {
        wear("hat-work", workLogin)
        let stall: TimeInterval = 0.6
        let arrivals = Locked<[Date]>([])
        answers = { _ in
            let index = arrivals.mutate { stamps -> Int in
                stamps.append(Date())
                return stamps.count - 1
            }
            return index == 0 ? .stalled(seconds: stall) : .fixed(status: 200, headers: [:], body: #"{"second":true}"#)
        }
        let client = try RawHTTPClient.Connection(port: port)

        try client.send(keepAliveRequest("responses") + keepAliveRequest("responses"))

        waitUntil("both answers arrive") { client.received.contains(#"{"second":true}"#) }
        let stamps = arrivals.value
        guard stamps.count == 2 else { return XCTFail("expected two requests upstream, got \(stamps.count): \(client.received)") }
        XCTAssertGreaterThan(stamps[1].timeIntervalSince(stamps[0]), stall / 2,
                             "the second request started while the first was still running")
        let answers = client.received.components(separatedBy: "HTTP/1.1 200 OK")
        XCTAssertEqual(answers.count, 3, "two whole answers, one after the other: \(client.received)")
        XCTAssertFalse(answers[1].contains(#"{"second":true}"#), "the second answer is mixed into the first")
        XCTAssertTrue(answers[2].contains(#"{"second":true}"#))
        client.hangUp()
        waitUntil("no flight is left in the air") { gateway.quiet.inFlight == 0 }
    }

    func testAResendHeldByTheGateIsNotSentToAHatThatAlreadyHitItsLimit() {
        wear("hat-work", workLogin)
        answers = { [unowned self] request in
            request.headers["authorization"] == "Bearer " + token(workLogin)
                ? .fixed(status: 429, headers: [:], body: Self.limitBody())
                : .fixed(status: 200, headers: [:], body: "{}")
        }
        broker.onLimit = { [unowned self] _, _ in
            let named = wear("hat-personal", personalLogin)
            writeTheFile("hat-work", workLogin)
            return named
        }

        let reply = ask()

        XCTAssertEqual(seen.value.count, 1, "the resend went to the hat that had just refused it")
        XCTAssertEqual(reply.status, 429)
        XCTAssertEqual(reply.body, Self.limitBody())
    }

    func testAResendAfterA401IsNotSentToAHatThatAlreadyHitItsLimit() {
        wear("hat-work", workLogin)
        answers = { [unowned self] request in
            request.headers["authorization"] == "Bearer " + token(workLogin)
                ? .fixed(status: 429, headers: [:], body: Self.limitBody())
                : .fixed(status: 401, headers: [:], body: "{}")
        }
        broker.onLimit = { [unowned self] _, _ in wear("hat-personal", personalLogin) }
        broker.onUnauthorized = { [unowned self] _ in wear("hat-work", workLogin).map { .retry($0) } ?? .needsSignIn }

        let reply = ask()

        XCTAssertEqual(seen.value.count, 2, "the resend after the 401 went to the hat that had just hit its limit")
        XCTAssertEqual(reply.status, 429)
        XCTAssertEqual(reply.body, Self.limitBody())
    }
}
