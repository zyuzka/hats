import Darwin
import XCTest
@testable import Hats

final class CodexGatewayQuietEndTests: CodexGatewayTestCase {
    private let bodySize = 32 * 1024 * 1024

    private func connectWithoutReading() throws -> Int32 {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(socket, 0)
        var small: Int32 = 4096
        setsockopt(socket, SOL_SOCKET, SO_RCVBUF, &small, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(connected, 0)
        guard PipeSignal.hasTurnedOff(for: socket) else {
            close(socket)
            throw POSIXError(.EPIPE)
        }
        let request = "POST /\(secret)/codex/responses HTTP/1.1\r\nHost: 127.0.0.1\r\n"
            + "Content-Length: 2\r\n\r\n{}"
        let sent = request.utf8CString.withUnsafeBufferPointer { send(socket, $0.baseAddress, $0.count - 1, 0) }
        XCTAssertEqual(sent, request.utf8.count)

        return socket
    }

    private func readEverything(from socket: Int32) {
        DispatchQueue.global().async {
            var buffer = [UInt8](repeating: 0, count: 65536)
            while recv(socket, &buffer, buffer.count, 0) > 0 {}
        }
    }

    func testTheFlightLandsWhenTheEndReachesCodexNotWhenOpenAIIsDone() throws {
        wear("hat-work", workLogin)
        let body = String(repeating: "x", count: bodySize)
        answers = { _ in .fixed(status: 200, headers: [:], body: body) }
        let socket = try connectWithoutReading()
        defer { close(socket) }
        waitUntil("started") { seen.value.count == 1 }

        Thread.sleep(forTimeInterval: 3)

        XCTAssertEqual(gateway.quiet.inFlight, 1, "the answer is still on its way to Codex, so the flight is in the air")
        readEverything(from: socket)
        waitUntil("landed") { gateway.quiet.inFlight == 0 }
    }

    func testAnAnswerCodexNeverReadsLandsAfterTheGraceAndSaysSo() throws {
        gateway.unreadGrace = 1
        wear("hat-work", workLogin)
        let body = String(repeating: "x", count: bodySize)
        answers = { _ in .fixed(status: 200, headers: [:], body: body) }
        let socket = try connectWithoutReading()
        defer { close(socket) }
        waitUntil("started") { seen.value.count == 1 }

        waitUntil("the unread answer leaves the count and says so", timeout: 15) {
            gateway.quiet.inFlight == 0
                && journaled.value.contains { $0.operation == "codexGateway.flightLandedUnread" }
        }

        let line = try XCTUnwrap(journaled.value.first { $0.operation == "codexGateway.flightLandedUnread" }?.line)
        XCTAssertEqual(line["path"], "responses")
        XCTAssertEqual(line["hat"], "hat-work")
    }

    func testASlowReaderIsWaitedForAsLongAsTheAnswerKeepsMoving() throws {
        gateway.unreadGrace = 1.5
        wear("hat-work", workLogin)
        let body = String(repeating: "x", count: 6 * 1024 * 1024)
        answers = { _ in .fixed(status: 200, headers: [:], body: body) }
        let socket = try connectWithoutReading()
        defer { close(socket) }
        waitUntil("started") { seen.value.count == 1 }
        let readAll = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            var buffer = [UInt8](repeating: 0, count: 16 * 1024)
            let portion = body.utf8.count / 12
            var total = 0
            var nextPause = portion
            while total < body.utf8.count, case let got = recv(socket, &buffer, buffer.count, 0), got > 0 {
                total += got
                guard total >= nextPause else { continue }
                nextPause += portion
                Thread.sleep(forTimeInterval: 0.4)
            }
            readAll.signal()
        }

        XCTAssertTrue(hasHappened(readAll, within: 30))
        waitUntil("the answer read to its end leaves the count") { gateway.quiet.inFlight == 0 }

        XCTAssertFalse(journaled.value.contains { $0.operation == "codexGateway.flightLandedUnread" },
                       "a reader that kept reading was cut off by the grace")
    }
}
