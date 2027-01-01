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
    private var keep: (HandWornHat, Tool) -> Void = { _, _ in }
    private var clicks = HandWornClicks()
    private static let nearlySpent = UsageReading(
        session: UsageWindow(used: 92, limit: 100, resetsAt: CodexFixture.now.addingTimeInterval(3600)),
        weekly: nil
    )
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
            leave: { _, _, asked, go in go(asked) },
            put: { [unowned self] hat, asked, done in
                let target = hat.id == work.id ? work : personal
                let expected = [work, personal].first { $0.id == asked.over }?.owner
                desk.wear(
                    target,
                    among: [work, personal],
                    over: expected,
                    written: { [unowned self] worn in
                        codexActiveID = target.id
                        done(HandWear.hasChanged(by: .success(worn)))
                    },
                    then: { [unowned self] result, _ in
                        outcome = result
                        if case .failure = result { done(false) }
                    }
                )
            },
            redraw: {},
            journaling: { [unowned self] operation, _ in operations.append(operation) },
            noteTheClick: { [unowned self] hat in
                clicks.note(.putOn(
                    hat.id,
                    reading: Self.nearlySpent,
                    policy: AutoSwitchPolicy(),
                    at: CodexFixture.now
                ))
            },
            keepOn: { [unowned self] hat in
                guard let hold = clicks.take(hat.id) else { return XCTFail("nothing was noted at the click") }
                keptOn.append(hold.hat)
                keep(hold, hat.wornTool)
            }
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

    func testTheHatIsKeptBeforeTheHatThatCameOffIsRenewed() throws {
        _ = try wearingWork()
        answer = true
        let file = home.url.appendingPathComponent("settings.json")
        keep = { hold, tool in
            var settings = AppSettings()
            settings.keepOn(hold, on: tool)
            do { try settings.save(to: file) } catch { XCTFail("\(error)") }
        }
        var afterAQuitDuringTheRenewal: [AppSettings] = []
        server.duringSend = { afterAQuitDuringTheRenewal.append(AppSettings.loaded(from: file)) }

        createFlow([hatOnVacation()]).click(personal.id)

        let restored = try XCTUnwrap(afterAQuitDuringTheRenewal.first, "the hat that came off was renewed")
        XCTAssertEqual(restored.codexHandWorn?.hat, personal.id)
        XCTAssertEqual(restored.codexHandWorn?.limits.filter(\.hasCrossed).map(\.limit), [.session])
        XCTAssertEqual(operations, ["wear.byHand"], "the change is told once")
    }

    func testTheRenewalWaitsUntilTheHoldIsRecordedWhileTheMainQueueIsBusy() throws {
        var waitingForMain: [() -> Void] = []
        var world = server.world(home: home, keychain: keychain)
        world.onMain = { waitingForMain.append($0) }
        desk = CodexDesk(world: world)
        _ = try wearingWork()
        answer = true
        var keptAtTheFirstRequest: [String]?
        server.duringSend = { [unowned self] in keptAtTheFirstRequest = keptAtTheFirstRequest ?? keptOn }

        createFlow([hatOnVacation()]).click(personal.id)
        while !waitingForMain.isEmpty { waitingForMain.removeFirst()() }

        XCTAssertEqual(keptAtTheFirstRequest, [personal.id])
        XCTAssertEqual(operations, ["wear.byHand"], "the change is told once")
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
