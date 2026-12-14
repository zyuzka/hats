import XCTest
@testable import Hats

final class CodexWriteLineGateTests: XCTestCase {
    private let quiet = CodexGatewayQuiet()
    private let journaled = Locked<[[String: String]]>([])

    override func setUp() {
        super.setUp()
        quiet.afterTheWrite = 0.4
        quiet.longestWait = 5
        quiet.journaling = { [journaled] operation, line in
            guard operation == "codexGateway.quiet" else { return }
            journaled.mutate { $0.append(line) }
        }
    }

    private func hushed() -> CodexHush? {
        let hush = Locked<CodexHush?>(nil)
        let reached = DispatchSemaphore(value: 0)
        quiet.hush(.wear) { given in
            hush.value = given
            reached.signal()
        }
        _ = reached.wait(timeout: .now() + 2)

        return hush.value
    }

    func testAStreamThatOutlivedOneWaitIsNotWaitedForAgainByTheNextWriter() throws {
        quiet.longestWait = 0.3
        let flight = try XCTUnwrap(quiet.admit {})
        defer { flight.land() }
        hushed()?.settle()

        let started = Date()
        let second = hushed()

        XCTAssertNotNil(second)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.2, "the next writer waited the limit again for the same stream")
        XCTAssertEqual(journaled.value.map { $0["outcome"] }, ["timeout", "quiet"])
        second?.settle()
    }

    func testARequestHeldByTheGateIsCountedInTheSameStepThatOpensIt() throws {
        let hush = try XCTUnwrap(hushed())
        let flight = Locked<CodexGatewayFlight?>(nil)
        quiet.admit { given in { flight.value = given } }
        XCTAssertEqual(quiet.heldCount, 1)

        hush.settle()

        XCTAssertEqual(quiet.inFlight, 1, "the released request was not counted when the gate opened")
        let next = DispatchSemaphore(value: 0)
        quiet.hush(.wear) { $0.settle(); next.signal() }
        XCTAssertFalse(hasHappened(next, within: 0.3), "the next writer closed the gate under the released request")
        flight.value?.land()
        XCTAssertTrue(hasHappened(next, within: 2))
    }

    func testThePauseCountsFromTheLastTouchOfTheDisk() throws {
        let hush = try XCTUnwrap(hushed())
        hush.noteTheDiskTouched()
        Thread.sleep(forTimeInterval: 0.3)
        hush.noteTheDiskTouched()

        hush.settle()

        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertTrue(quiet.isClosed, "the gate opened two seconds after the first write, not the last")
        waitUntil("the gate opens after the pause") { !quiet.isClosed }
    }
}

final class CodexWriteLineDoorTests: XCTestCase {
    private let door = CodexQuietDoor()
    private let quiet = CodexGatewayQuiet()

    override func setUp() {
        super.setUp()
        quiet.afterTheWrite = 0.4
        quiet.journaling = { _, _ in }
        door.serve(quiet)
    }

    func testAGatewayStartedDuringAJobIsShutUntilTheJobEnds() throws {
        let flight = try XCTUnwrap(quiet.admit {})
        let job = Locked<CodexWriteJob?>(nil)
        door.line(.wear) { job.value = $0 }
        let restarted = CodexGatewayQuiet()
        restarted.journaling = { _, _ in }

        door.serve(restarted)
        door.retire(quiet)

        XCTAssertTrue(restarted.isClosed, "the new gateway let requests through while the job waited to write")
        flight.land()
        waitUntil("the job runs") { job.value != nil }
        XCTAssertTrue(restarted.isClosed)
        job.value?.close()
        waitUntil("the new gateway opens with the job's end") { !restarted.isClosed }
    }

    func testTheNextJobStartsOnlyAfterTheGateOpenedFromThePauseOfTheOneBefore() {
        let closedAt = Locked<Date?>(nil)
        let secondAt = Locked<Date?>(nil)
        door.line(.wear) { job in
            job.noteTheDiskTouched()
            closedAt.value = Date()
            job.close()
        }
        door.line(.renew) { job in
            secondAt.value = Date()
            job.close()
        }

        waitUntil("the second job runs") { secondAt.value != nil }
        let gap = (secondAt.value ?? .distantPast).timeIntervalSince(closedAt.value ?? .distantFuture)
        XCTAssertGreaterThanOrEqual(gap, 0.35, "the second job ran inside the pause after the first job's write")
    }
}

final class CodexWriteLineDeskTests: XCTestCase {
    private let home = CodexFixture.home()
    private let keychain = FakeKeychain()
    private let server = FakeCodexServer()
    private let state = CodexGatewayState()
    private let quiet = CodexGatewayQuiet()
    private let door = CodexQuietDoor()
    private let work = CodexFixture.ticket("hat-work", CodexFixture.work)
    private let personal = CodexFixture.ticket("hat-personal", CodexFixture.personal)
    private let sparePerson = CodexFixture.Person(user: "user-spare", account: "acct-spare", email: "spare@example.com")
    private lazy var spare = CodexFixture.ticket("hat-spare", sparePerson)
    private lazy var hats = [work, personal, spare]
    private let dueWork = CodexFixture.login(CodexFixture.work, refresh: "work-1", expiresAt: CodexFixture.now.addingTimeInterval(3600))
    private lazy var desk: CodexDesk = {
        var world = server.world(home: home, keychain: keychain)
        world.quietDoor = door
        return CodexDesk(world: world)
    }()
    private lazy var broker = CodexGatewayDesk(desk: desk, state: state)

    override func setUpWithError() throws {
        try super.setUpWithError()
        quiet.afterTheWrite = 0.2
        quiet.journaling = { _, _ in }
        door.serve(quiet)
        try dueWork.write(to: home.auth)
        keychain.contents[Slot.codexParked(personal.id)] = CodexFixture.login(CodexFixture.personal, refresh: "p-1")
        keychain.contents[Slot.codexParked(spare.id)] = CodexFixture.login(sparePerson, refresh: "s-1")
        broker.hats = CodexGatewayHats(all: hats, candidates: hats)
        broker.noticeTheLiveFile()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: home.url)
        super.tearDown()
    }

    private var liveRefresh: String? { CodexFixture.refreshToken(in: try? Data(contentsOf: home.auth)) }

    func testTheAutomaticWearWearsWhatItDecidesAfterTheWaitNotBefore() throws {
        desk.noteWorn(work.id)
        let flight = try XCTUnwrap(quiet.admit {})
        let target = Locked(personal)
        let outcome = Locked<CodexAutoWear?>(nil)
        desk.wear(deciding: { [hats, work] in CodexAutoPick(target: target.value, insteadOf: work.id, among: hats) }) {
            outcome.value = $0
        }
        target.value = spare

        flight.land()

        waitUntil("the wear answers") { outcome.value != nil }
        guard case .worn(let worn, _)? = outcome.value else { return XCTFail("expected a wear, got \(String(describing: outcome.value))") }
        XCTAssertEqual(worn, .worn(target: spare.id, outgoing: work.id, parked: dueWork))
        XCTAssertEqual(liveRefresh, "s-1", "the hat decided before the wait was worn")
    }

    func testASignInAgainIsInTheSlotAndNotLostAtQuitWhileItWaits() throws {
        let flight = try XCTUnwrap(quiet.admit {})
        let fresh = CodexFixture.login(CodexFixture.work, refresh: "work-fresh")

        desk.relogin(work, with: fresh, isWorn: true, among: hats) { _, _ in }

        XCTAssertEqual(keychain.contents[Slot.codexParked(work.id)], fresh)
        XCTAssertEqual(desk.heldIDs(), [], "a quit now would call a login that is in the keychain lost")
        XCTAssertEqual(liveRefresh, "work-1")
        flight.land()
        waitUntil("the file is written") { liveRefresh == "work-fresh" }
    }

    func testARenewalQueuedBeforeASignInAgainDoesNotTakeTheNewLoginForItsRenewal() throws {
        server.renewed(["access_token": "work-access-2", "refresh_token": "work-2"])
        let flight = try XCTUnwrap(quiet.admit {})
        let fresh = CodexFixture.login(CodexFixture.work, refresh: "work-fresh")
        let answered = Locked(false)
        broker.renewTheWorn(work)
        desk.relogin(work, with: fresh, isWorn: true, among: hats) { _, _ in answered.value = true }

        flight.land()

        waitUntil("the sign-in again answers") { answered.value }
        XCTAssertEqual(server.sentRefreshTokens, ["work-1"], "the renewal wrote the new login as if it had renewed it")
        XCTAssertEqual(liveRefresh, "work-fresh")
        XCTAssertEqual(CodexFixture.refreshToken(in: keychain.contents[Slot.codexParked(work.id)]), "work-fresh")
        waitUntil("the gateway follows the file") { state.login?.accessToken == CodexAuth(data: fresh)?.accessToken }
    }

    func testALimitWithNoHatToGoToDoesNotShutTheGate() throws {
        let refused = try XCTUnwrap(state.login)
        let flight = try XCTUnwrap(quiet.admit {})
        defer { flight.land() }
        let answered = Locked(false)

        broker.usageLimit(refused, tried: [work.id, personal.id, spare.id]) { _ in answered.value = true }

        XCTAssertTrue(answered.value, "the limit with nothing to wear waited for the stream in the air")
        XCTAssertFalse(quiet.isClosed)
    }

    func testAWearThatGivesWayLeavesTheGatewayOnTheLoginInTheFile() throws {
        desk.noteWorn(work.id)
        let flight = try XCTUnwrap(quiet.admit {})
        let outcome = Locked<CodexAutoWear?>(nil)
        desk.wear(personal, insteadOf: work.id, among: hats, isStillWanted: { true }) { outcome.value = $0 }
        try CodexFixture.login(sparePerson, refresh: "s-elsewhere").write(to: home.auth)

        flight.land()

        waitUntil("the wear answers") { outcome.value != nil }
        XCTAssertEqual(outcome.value, .moved)
        XCTAssertEqual(state.login?.hatID, spare.id, "the gateway kept the login that is no longer in the file")
    }
}
