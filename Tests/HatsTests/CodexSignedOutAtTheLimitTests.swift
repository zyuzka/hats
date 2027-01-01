import XCTest
@testable import Hats

final class CodexSignedOutAtTheLimitTests: XCTestCase {
    private let home = CodexFixture.home()
    private let keychain = FakeKeychain()
    private let server = FakeCodexServer()
    private let state = CodexGatewayState()
    private let work = CodexFixture.ticket("hat-work", CodexFixture.work)
    private let personal = CodexFixture.ticket("hat-personal", CodexFixture.personal)
    private lazy var broker = CodexGatewayDesk(
        desk: CodexDesk(world: server.world(home: home, keychain: keychain)),
        state: state
    )

    override func tearDown() {
        try? FileManager.default.removeItem(at: home.url)
    }

    func testALimitThatArrivesAfterASignOutDoesNotSignCodexInAgain() throws {
        try CodexFixture.login(CodexFixture.work, refresh: "work-1").write(to: home.auth)
        keychain.contents[Slot.codexParked(personal.id)] = CodexFixture.login(CodexFixture.personal, refresh: "p-1")
        broker.hats = CodexGatewayHats(all: [work, personal], candidates: [work, personal])
        var worn: [String] = []
        broker.onWorn = { hat, _, _ in worn.append(hat) }
        broker.noticeTheLiveFile()
        let refused = try XCTUnwrap(state.login)
        XCTAssertEqual(refused.hatID, work.id)

        try FileManager.default.removeItem(at: home.auth)
        var answer: CodexGatewayLogin?
        broker.usageLimit(refused, tried: [refused.hatID]) { answer = $0 }

        XCTAssertFalse(
            FileManager.default.fileExists(atPath: home.auth.path),
            "the person signed out of Codex, and the limit wrote auth.json again"
        )
        XCTAssertNil(answer, "the request is not repeated under another hat")
        XCTAssertEqual(worn, [], "no hat is put on")
    }
}
