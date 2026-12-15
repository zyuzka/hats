import XCTest
@testable import Hats

final class HandWearCodexTests: XCTestCase {
    private let home = CodexFixture.home()
    private let keychain = FakeKeychain()
    private let server = FakeCodexServer()
    private let work = CodexFixture.ticket("hat-work-0123", CodexFixture.work)
    private let personal = CodexFixture.ticket("hat-personal", CodexFixture.personal)
    private lazy var desk = CodexDesk(world: server.world(home: home, keychain: keychain))
    private var codexActiveID: String?
    private var answer = false
    private var operations: [String] = []

    override func tearDown() {
        try? FileManager.default.removeItem(at: home.url)
    }

    private func createFlow(_ hats: [Account]) -> HandWearFlow {
        HandWearFlow(
            hat: { id in hats.first { $0.id == id } },
            worn: { [unowned self] _ in codexActiveID },
            settle: { $0() },
            confirm: { [unowned self] _ in answer },
            put: { [unowned self] hat, done in
                let target = hat.id == work.id ? work : personal
                desk.wear(target, among: [work, personal]) { [unowned self] result, _ in
                    if case .success(.worn(let id, _, _)) = result { codexActiveID = id }
                    done(HandWear.hasChanged(by: result))
                }
            },
            redraw: {},
            journaling: { [unowned self] operation, _ in operations.append(operation) }
        )
    }

    private func hatOnVacation() -> Account {
        var hat = Account(id: personal.id, email: CodexFixture.personal.email, tool: .codex)
        hat.vacationSince = Date(timeIntervalSince1970: 1_800_000_000)

        return hat
    }

    private func wearingWork() throws -> Data {
        let liveWork = CodexFixture.login(CodexFixture.work, refresh: "work-live")
        try liveWork.write(to: home.auth)
        keychain.contents[Slot.codexParked(personal.id)] = CodexFixture.login(CodexFixture.personal, refresh: "p-1")
        codexActiveID = work.id

        return liveWork
    }

    func testCancelOnACodexHatOnVacationLeavesTheLoginFileAndTheWornHat() throws {
        let before = try wearingWork()
        answer = false

        createFlow([hatOnVacation()]).click(personal.id)

        XCTAssertEqual(try Data(contentsOf: home.auth), before)
        XCTAssertEqual(codexActiveID, work.id)
        XCTAssertEqual(operations, ["wear.declined"])
    }

    func testWearItOnACodexHatOnVacationWritesItsLoginAndOneLine() throws {
        let before = try wearingWork()
        answer = true

        createFlow([hatOnVacation()]).click(personal.id)

        XCTAssertNotEqual(try Data(contentsOf: home.auth), before)
        XCTAssertEqual(CodexFixture.refreshToken(in: try Data(contentsOf: home.auth)), "p-1")
        XCTAssertEqual(codexActiveID, personal.id)
        XCTAssertEqual(operations, ["wear.byHand"])
    }
}
