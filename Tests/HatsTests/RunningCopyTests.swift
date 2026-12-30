import XCTest
@testable import Hats

final class RunningCopyTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("hats-copy-\(UUID().uuidString.prefix(8))")
    }

    override func tearDown() {
        if folder.path != "/" { try? FileManager.default.removeItem(at: folder) }
    }

    func testTheSecondCopyIsToldAboutTheFirst() {
        let first = claim()

        XCTAssertEqual(first.name, "only")
        XCTAssertEqual(claim().name, "another")
        withExtendedLifetime(first) { _ in return }
    }

    func testTheNextCopyGoesOnOnceTheFirstIsGone() {
        var first: RunningCopy.Answer? = claim()
        XCTAssertEqual(first?.name, "only")
        first = nil

        XCTAssertEqual(claim().name, "only")
    }

    func testACopyWaitsForTheOneThatIsClosing() {
        var first: RunningCopy.Answer? = claim()
        XCTAssertEqual(first?.name, "only")
        let answered = expectation(description: "the second copy has its answer")
        var second: RunningCopy.Answer?
        DispatchQueue.global().async { [folder] in
            second = RunningCopy.claim(folder, waiting: 30)
            answered.fulfill()
        }
        usleep(300_000)
        first = nil
        wait(for: [answered], timeout: 30)

        XCTAssertEqual(second?.name, "only")
    }

    func testAProcessThatHatsStartsDoesNotKeepTheLock() {
        var first: RunningCopy.Answer? = claim()
        XCTAssertEqual(first?.name, "only")
        var child: pid_t = 0
        var arguments: [UnsafeMutablePointer<CChar>?] = [strdup("sleep"), strdup("30"), nil]
        defer { arguments.forEach { free($0) } }
        guard posix_spawn(&child, "/bin/sleep", nil, nil, &arguments, nil) == 0, child > 0 else {
            return XCTFail("sleep did not start")
        }
        defer {
            kill(child, SIGKILL)
            waitpid(child, nil, 0)
        }
        first = nil

        XCTAssertEqual(claim().name, "only")
    }

    func testAFolderThatCannotBeUsedStopsNobody() throws {
        try Data().write(to: folder)

        XCTAssertEqual(claim().name, "unknown")
    }

    func testOtherFoldersDoNotStandInEachOthersWay() {
        let first = claim()
        let other = RunningCopy.claim(folder.appendingPathComponent("other"), waiting: 0)

        XCTAssertEqual([first.name, other.name], ["only", "only"])
    }

    private func claim() -> RunningCopy.Answer { RunningCopy.claim(folder, waiting: 0) }
}

private extension RunningCopy.Answer {
    var name: String {
        switch self {
        case .only: return "only"
        case .another: return "another"
        case .unknown: return "unknown"
        }
    }
}
