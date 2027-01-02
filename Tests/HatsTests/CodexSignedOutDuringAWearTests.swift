import XCTest
@testable import Hats

final class CodexSignedOutDuringAWearTests: XCTestCase {
    private let home = CodexFixture.home()
    private let keychain = FakeKeychain()
    private let server = FakeCodexServer()
    private let state = CodexGatewayState()
    private let work = CodexFixture.ticket("hat-work", CodexFixture.work)
    private let personal = CodexFixture.ticket("hat-personal", CodexFixture.personal)
    private let spare = CodexFixture.ticket(
        "hat-spare",
        CodexFixture.Person(user: "user-spare", account: "acct-spare", email: "spare@example.com")
    )
    private let personalLogin = CodexFixture.login(CodexFixture.personal, refresh: "p-1")
    private lazy var desk = CodexDesk(world: server.world(home: home, keychain: keychain))
    private var hasAFile: Bool { FileManager.default.fileExists(atPath: home.auth.path) }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try CodexFixture.login(CodexFixture.work, refresh: "work-1").write(to: home.auth)
        keychain.contents[Slot.codexParked(personal.id)] = personalLogin
        keychain.contents[Slot.codexParked(spare.id)] = CodexFixture.login(
            CodexFixture.Person(user: "user-spare", account: "acct-spare", email: "spare@example.com"),
            refresh: "s-1"
        )
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: home.url)
        super.tearDown()
    }

    private func signOut(whenTheSlotOf hat: CodexTicket) {
        keychain.whenRead = { [home] in
            guard $0 == Slot.codexParked(hat.id) else { return }
            try? FileManager.default.removeItem(at: home.auth)
        }
    }

    func testAnAutomaticSwitchDoesNotSignInAfterASignOutInItsMiddle() {
        desk.noteWorn(work.id)
        signOut(whenTheSlotOf: personal)
        let pick = CodexAutoPick(target: personal, insteadOf: work.id, among: [work, personal])

        var outcome: CodexAutoWear?
        desk.wear(deciding: { pick }) { outcome = $0 }

        XCTAssertEqual(outcome, .moved)
        XCTAssertFalse(hasAFile)
        XCTAssertEqual(keychain.writes.map(\.service), [])
    }

    func testALimitTriesNoOtherHatAfterASignOut() throws {
        let broker = CodexGatewayDesk(desk: desk, state: state)
        broker.hats = CodexGatewayHats(all: [work, personal, spare], candidates: [work, personal, spare])
        broker.noticeTheLiveFile()
        let refused = try XCTUnwrap(state.login)
        keychain.reads = []
        signOut(whenTheSlotOf: personal)

        var answers: [CodexGatewayLogin?] = []
        broker.usageLimit(refused, tried: [work.id]) { answers.append($0) }

        XCTAssertEqual(answers, [nil], "one answer, and it names no hat")
        XCTAssertFalse(hasAFile)
        XCTAssertFalse(keychain.reads.contains(Slot.codexParked(spare.id)), "the sign-out ends the search")
    }

    func testAPersonStillPutsAHatOnWithoutALiveLogin() throws {
        try FileManager.default.removeItem(at: home.auth)

        var worn: Result<CodexWorn, Error>?
        desk.wear(personal, among: [work, personal], over: work.owner) { result, _ in worn = result }

        XCTAssertEqual(try XCTUnwrap(worn).get(), .worn(target: personal.id, outgoing: nil, parked: nil))
        XCTAssertEqual(try Data(contentsOf: home.auth), personalLogin)
    }

    func testTheReasonSaysThatCodexWasSignedOut() {
        XCTAssertEqual(
            CodexError.liveMoved(nil).errorDescription,
            "Codex was signed out meanwhile, so Hats did not sign it in again"
        )
        XCTAssertEqual(CodexError.liveMoved("acct-x").errorDescription?.contains("(acct-x)"), true)
    }
}
