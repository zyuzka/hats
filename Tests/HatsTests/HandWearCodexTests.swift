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
    private var keptOn: [String] = []
    private var operations: [String] = []
    private var onConfirm: () throws -> Void = {}
    private var outcome: Result<CodexWorn, Error>?

    override func tearDown() {
        try? FileManager.default.removeItem(at: home.url)
    }

    private func createFlow(_ hats: [Account]) -> HandWearFlow {
        HandWearFlow(
            hat: { id in hats.first { $0.id == id } },
            worn: { [unowned self] _ in codexActiveID },
            shownIn: { nil },
            settle: { $0() },
            confirm: { [unowned self] _ in
                try? onConfirm()
                return answer
            },
            put: { [unowned self] hat, asked, done in
                let target = hat.id == work.id ? work : personal
                let expected = [work, personal].first { $0.id == asked.over }?.owner
                desk.wear(target, among: [work, personal], over: expected) { [unowned self] result, _ in
                    outcome = result
                    if case .success(.worn(let id, _, _)) = result { codexActiveID = id }
                    done(HandWear.hasChanged(by: result))
                }
            },
            redraw: {},
            journaling: { [unowned self] operation, _ in operations.append(operation) },
            keepOn: { [unowned self] in keptOn.append($0.id) }
        )
    }

    private func hatOnVacation() -> Account {
        var hat = Account(id: personal.id, email: CodexFixture.personal.email, tool: .codex)
        hat.hasStoredCredentials = true
        hat.codexOwner = personal.owner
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
        XCTAssertEqual(keptOn, [personal.id])
    }

    func testWearItAfterTheGatewayMovedTheLoginLeavesTheGatewaysChoice() throws {
        _ = try wearingWork()
        let spare = CodexFixture.Person(user: "user-spare", account: "acct-spare", email: "spare@example.com")
        let movedByTheGateway = CodexFixture.login(spare, refresh: "s-1")
        answer = true
        onConfirm = { [unowned self] in try movedByTheGateway.write(to: home.auth) }

        createFlow([hatOnVacation()]).click(personal.id)

        XCTAssertEqual(try Data(contentsOf: home.auth), movedByTheGateway,
                       "the hat the gateway put on while the question was open stays on")
        guard case .failure(CodexError.liveMoved)? = outcome else { return XCTFail("\(String(describing: outcome))") }
        XCTAssertEqual(operations, [])
        XCTAssertEqual(keptOn, [])
    }
}
