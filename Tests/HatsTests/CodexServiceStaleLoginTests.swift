import XCTest
@testable import Hats

final class CodexServiceStaleLoginTests: XCTestCase {
    private let harness = CodexRereadHarness()
    private let other = CodexServiceAccount(email: "other@example.com", owner: CodexFixture.personal.owner)

    override func tearDown() {
        try? FileManager.default.removeItem(at: harness.folder)
        super.tearDown()
    }

    private func reread(_ answer: Result<CodexServiceAccount, Error>) {
        harness.link.answer = answer
        harness.makeReread().rereadNow(for: "hat-work-123", expecting: CodexRereadHarness.expectingWork)
    }

    func testTheAccountTheServiceKeptIsRememberedUntilItTakesTheHat() throws {
        try harness.makeTheSocketFile()

        reread(.success(other))
        XCTAssertEqual(harness.stale.account, "other@example.com")

        reread(.failure(CodexServiceError.timedOut("account/read")))
        XCTAssertEqual(harness.stale.account, "other@example.com", "no answer says nothing new")

        reread(.success(CodexRereadHarness.work))
        XCTAssertNil(harness.stale.account)
    }

    func testAServiceThatIsGoneKeepsNoAccount() throws {
        try harness.makeTheSocketFile()
        reread(.success(other))
        harness.connectFails = .noService("connection refused")
        reread(.success(other))
        XCTAssertNil(harness.stale.account)

        harness.connectFails = nil
        reread(.success(other))
        try FileManager.default.removeItem(at: harness.socket)
        reread(.success(other))
        XCTAssertNil(harness.stale.account)
    }

    func testAServiceRestartedByHandIsNoticedWithoutARefreshOfTheToken() throws {
        try harness.makeTheSocketFile()
        let reread = harness.makeReread()
        harness.stale.recheck = { reread.recheck() }
        harness.link.answer = .success(other)
        reread.reread(for: "hat-work-123", login: CodexFixture.login(CodexFixture.work, refresh: "w-1"))
        harness.runTheQueue()

        harness.stale.recheckIfHeld()
        harness.runTheQueue()
        XCTAssertEqual(harness.stale.account, "other@example.com")

        harness.link.answer = .success(CodexRereadHarness.work)
        harness.stale.recheckIfHeld()
        harness.runTheQueue()
        XCTAssertNil(harness.stale.account)
        XCTAssertEqual(harness.link.asked, 1)
        XCTAssertEqual(harness.link.rechecked, 2)

        harness.stale.recheckIfHeld()
        XCTAssertEqual(harness.queued.count, 0, "nothing to check once the service holds the hat")
    }

    func testTheNoteNamesTheAccountTheHarmAndTheCommand() {
        let note = HatsCopy.getCodexServiceNote("other@example.com")

        XCTAssertTrue(note.contains("other@example.com"))
        XCTAssertTrue(note.contains("/status"))
        XCTAssertTrue(note.contains("codex app-server daemon restart"))
    }
}
