import XCTest

extension XCTestCase {
    func waitUntil(
        _ what: String,
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ isTrue: () -> Bool
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !isTrue() {
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertTrue(isTrue(), "timed out waiting: \(what)", file: file, line: line)
    }

    func hasHappened(_ semaphore: DispatchSemaphore, within seconds: TimeInterval) -> Bool {
        semaphore.wait(timeout: .now() + seconds) == .success
    }
}
