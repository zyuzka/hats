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

    private func recheck(_ held: CodexServiceAccount, login: Data) throws -> String? {
        try login.write(to: harness.folder.appendingPathComponent("auth.json"))
        harness.link.answer = .success(held)
        harness.makeReread().recheck()
        harness.runTheQueue()

        return harness.stale.account
    }

    func testAServiceRestartedByHandIsNoticedWithoutARefreshOfTheToken() throws {
        try harness.makeTheSocketFile()
        let work = CodexFixture.login(CodexFixture.work, refresh: "w-1")
        var changes = 0
        harness.stale.setAccount("other@example.com")
        harness.stale.onChange = { changes += 1 }

        XCTAssertEqual(try recheck(other, login: work), "other@example.com")
        let nameless = CodexServiceAccount(email: "work@example.com", owner: nil)
        XCTAssertEqual(try recheck(nameless, login: work), "other@example.com", "the workspace is not known")
        XCTAssertEqual(changes, 0)
        XCTAssertNil(try recheck(CodexRereadHarness.work, login: work))

        XCTAssertEqual(changes, 1)
        XCTAssertEqual(harness.link.asked, 0)
        XCTAssertEqual(harness.link.rechecked, 3)
        XCTAssertNil(try recheck(other, login: work), "nothing is asked once the service holds the hat")
        XCTAssertEqual(harness.link.rechecked, 3)
    }

    func testAnUnansweredFirstReadIsCheckedAgainAtTheNextPoll() throws {
        try harness.makeTheSocketFile()
        reread(.success(CodexRereadHarness.work))
        XCTAssertFalse(harness.stale.needsACheck)

        reread(.failure(CodexServiceError.timedOut("account/read")))

        XCTAssertTrue(harness.stale.needsACheck)
        XCTAssertEqual(
            try recheck(other, login: CodexFixture.login(CodexFixture.work, refresh: "w-1")),
            "other@example.com"
        )
    }

    func testTheWorkspaceIsComparedAlsoWithoutAUser() throws {
        try harness.makeTheSocketFile()
        harness.stale.setAccount("other@example.com")
        let work = CodexFixture.login(CodexFixture.work, refresh: "w-1")
        let owner = CodexFixture.work.owner
        let elsewhere = CodexServiceAccount(email: "work@example.com", owner: nil, workspace: "acct-elsewhere")
        let here = CodexServiceAccount(email: "work@example.com", owner: nil, workspace: owner.accountID)

        XCTAssertEqual(try recheck(elsewhere, login: work), "work@example.com in another workspace")
        XCTAssertNil(try recheck(here, login: work))
    }

    func testAServiceThatSignedOutHoldsNoAccount() throws {
        try harness.makeTheSocketFile()
        harness.stale.setAccount("other@example.com")
        harness.link.answer = .success(CodexServiceAccount(email: nil, owner: nil))

        harness.makeReread().recheck()
        harness.runTheQueue()

        XCTAssertNil(harness.stale.account)
    }

    func testTheLoginOfTheFileDecidesAlsoWhenCodexWroteIt() throws {
        try harness.makeTheSocketFile()
        harness.stale.setAccount("somebody@example.com")
        let personal = CodexFixture.login(CodexFixture.personal, refresh: "p-1")

        XCTAssertEqual(try recheck(CodexRereadHarness.work, login: personal), "work@example.com")
        XCTAssertNil(try recheck(other, login: personal))
    }

    func testTheNoteNamesTheAccountTheHarmAndTheCommand() {
        let served = HatsCopy.getCodexServiceNote("other@example.com", isGatewayServing: true)
        let direct = HatsCopy.getCodexServiceNote("other@example.com", isGatewayServing: false)

        for note in [served, direct] {
            XCTAssertTrue(note.contains("still holds other@example.com: /status"))
            XCTAssertTrue(note.contains("codex app-server daemon restart"))
        }
        XCTAssertTrue(served.contains("go from the hat you wear"))
        XCTAssertFalse(direct.contains("hat you wear"))
    }
}
