@testable import Hats
import XCTest

final class GatewayLiveCredentialTests: XCTestCase {
    private let account = Locked("work@x.co")
    private let seen = Locked(0)
    private let readLive = Locked<() -> String?>({ nil })
    private let upstream = NIOTestListener()
    private let refusal = GatewayRefusal(settle: 0, account: "work@x.co")
    private var gateway = GatewayServer(port: 0, refusal: nil, usageSink: nil)

    override func setUpWithError() throws {
        try super.setUpWithError()
        upstream.onRequest = { [seen] _ in
            seen.mutate { $0 += 1 }
            return .fixed(status: 200, headers: [:], body: "{}")
        }
        try upstream.start()
        gateway = GatewayServer(
            port: 0,
            refusal: refusal,
            usageSink: nil,
            upstream: try XCTUnwrap(URL(string: "http://127.0.0.1:\(upstream.port)")),
            accountReader: { [account] in account.value },
            liveCredential: GatewayLiveCredential(
                read: { [readLive] in readLive.value() },
                limit: .milliseconds(500)
            )
        )
        gateway.watchInterval = 0.05
        try gateway.start()
    }

    override func tearDown() {
        gateway.stop()
        upstream.stop()
        super.tearDown()
    }

    private func ask(session: String, token: String) -> Int {
        guard let url = URL(string: "http://127.0.0.1:\(gateway.boundPort ?? 0)/v1/messages") else { return 0 }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue(session, forHTTPHeaderField: GatewayPaths.sessionHeader)
        let status = Locked(0)
        let answered = expectation(description: session + token)
        URLSession.shared.dataTask(with: request) { _, response, _ in
            status.value = (response as? HTTPURLResponse)?.statusCode ?? 0
            answered.fulfill()
        }.resume()
        wait(for: [answered], timeout: 15)

        return status.value
    }

    private func changeTheAccount() {
        account.value = "claude@x.co"
        let end = Date().addingTimeInterval(5)
        while refusal.snapshot().switchedTo != "claude@x.co", Date() < end { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertEqual(refusal.snapshot().switchedTo, "claude@x.co")
    }

    func testASessionThatAlreadyCarriesTheLoginInUseIsNotRefused() {
        XCTAssertEqual(ask(session: "S1", token: "old"), 200)
        readLive.value = { GatewayCredential.fingerprint("new") }
        changeTheAccount()

        XCTAssertEqual(ask(session: "S1", token: "new"), 200)
        XCTAssertEqual(ask(session: "S2", token: "new"), 200, "a session the gateway has not seen before too")
        XCTAssertEqual(refusal.refusals, 0)
        XCTAssertEqual(gateway.ledger.requestCount, 3, "each request went out once")
        XCTAssertEqual(seen.value, 3)

        XCTAssertEqual(ask(session: "S3", token: "old"), 401, "this one has to read its login again")
        XCTAssertEqual(ask(session: "S3", token: "new"), 200)
        XCTAssertEqual(refusal.refusals, 1)
    }

    func testALoginThatDoesNotAnswerInTimeRefusesAsBefore() {
        XCTAssertEqual(ask(session: "S1", token: "new"), 200)
        readLive.value = {
            Thread.sleep(forTimeInterval: 2)
            return GatewayCredential.fingerprint("new")
        }
        changeTheAccount()
        let asked = Date()

        XCTAssertEqual(ask(session: "S1", token: "new"), 401)
        XCTAssertLessThan(Date().timeIntervalSince(asked), 1.8, "the request does not wait for a silent Keychain")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(ask(session: "S1", token: "new"), 200, "the late answer changed nothing")
        XCTAssertEqual(seen.value, 2)
    }

    func testASilentKeychainIsNotAskedForEveryWaitingSession() {
        let reads = Locked(0)
        XCTAssertEqual(ask(session: "S0", token: "old"), 200)
        readLive.value = {
            reads.mutate { $0 += 1 }
            Thread.sleep(forTimeInterval: 1.5)
            return nil
        }
        changeTheAccount()
        DispatchQueue.concurrentPerform(iterations: 4) { index in
            _ = connect(sending: "POST /v1/messages HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer old\r\n"
                + "\(GatewayPaths.sessionHeader): W\(index)\r\nContent-Length: 2\r\n\r\n{}")?.availableData
        }
        Thread.sleep(forTimeInterval: 1.5)

        XCTAssertEqual(refusal.refusals, 4, "each of them got its answer in time")
        XCTAssertEqual(reads.value, 1, "the ones that gave up waiting are not read for")
    }

    func testTheLoginInUseIsReadOnlyBeforeARefusal() {
        let reads = Locked(0)
        readLive.value = {
            reads.mutate { $0 += 1 }
            return GatewayCredential.fingerprint("new")
        }
        XCTAssertEqual(ask(session: "S1", token: "old"), 200)
        XCTAssertEqual(reads.value, 0, "no change of account, no question to the Keychain")
        changeTheAccount()
        for _ in 0 ..< 3 { XCTAssertEqual(ask(session: "S1", token: "new"), 200) }

        XCTAssertEqual(reads.value, 1, "once for a session and a switch")
    }

    func testTheFingerprintOfTheStoredLoginIsTheOneOfTheRequest() {
        let login = Data(#"{"claudeAiOauth":{"accessToken":"sk-one","refreshToken":"r"}}"#.utf8)

        XCTAssertEqual(
            GatewayLiveCredential.findFingerprint(in: login),
            GatewayCredential.fingerprint("Bearer sk-one")
        )
        XCTAssertNil(GatewayLiveCredential.findFingerprint(in: Data("{}".utf8)))
    }

    private func connect(sending raw: String) -> FileHandle? {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(gateway.boundPort ?? 0).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let isConnected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard isConnected, (try? handle.write(contentsOf: Data(raw.utf8))) != nil else { return nil }

        return handle
    }
}
