import Darwin
import XCTest
@testable import Hats

final class CodexCallbackListenerTests: XCTestCase {
    func testAConnectionResetBeforeItIsTakenDoesNotEndHats() throws {
        let port = LocalSockets.freePorts(1)[0]
        let isTaken = DispatchSemaphore(value: 0)
        let mayAnswer = DispatchSemaphore(value: 0)
        let answered = Locked<[String]>([])
        let listener = try CodexCallbackListener.open(ports: [port]) { target in
            answered.mutate { $0.append(target) }
            if target == "/first" {
                isTaken.signal()
                mayAnswer.wait()
            }

            return CodexSignInRun.successPage
        }
        defer {
            mayAnswer.signal()
            listener.close()
        }
        let first = try send("/first", to: port)
        defer { close(first) }
        XCTAssertEqual(isTaken.wait(timeout: .now() + 10), .success)

        let broken = try send("/broken", to: port)
        var reset = linger(l_onoff: 1, l_linger: 0)
        let isSet = setsockopt(
            broken,
            SOL_SOCKET,
            SO_LINGER,
            &reset,
            socklen_t(MemoryLayout<linger>.size)
        )
        XCTAssertEqual(isSet, 0)
        close(broken)
        mayAnswer.signal()

        XCTAssertTrue(try LocalSockets.get("/last", port: port).hasPrefix("HTTP/1.1 200"))
        let arrived = [
            "/first",
            "/broken",
            "/last",
        ]
        XCTAssertEqual(
            answered.value,
            arrived,
            "a request that arrived is still handled"
        )
    }

    private func send(_ target: String, to port: Int) throws -> Int32 {
        let client = try LocalSockets.connected(to: port)
        let request = "GET \(target) HTTP/1.1\r\n\r\n"
        XCTAssertEqual(request.withCString { write(client, $0, strlen($0)) }, request.utf8.count)

        return client
    }
}
