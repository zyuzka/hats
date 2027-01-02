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

    private func createWaitedHush() -> CodexHush? {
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
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        defer { flight.land() }
        createWaitedHush()?.settle()

        let started = Date()
        let second = createWaitedHush()

        XCTAssertNotNil(second)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.2, "the next writer waited the limit again for the same stream")
        XCTAssertEqual(journaled.value.map { $0["outcome"] }, [
            "timeout",
            "quiet",
        ])
        second?.settle()
    }

    func testARequestHeldByTheGateIsCountedInTheSameStepThatOpensIt() throws {
        let hush = try XCTUnwrap(createWaitedHush())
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
        let hush = try XCTUnwrap(createWaitedHush())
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
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        let job = Locked<CodexWriteJob?>(nil)
        door.line(.wear, skipping: nil) { job.value = $0 }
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
        door.line(.wear, skipping: nil) { job in
            job.noteTheDiskTouched()
            closedAt.value = Date()
            job.close()
        }
        door.line(.renew, skipping: nil) { job in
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
    private lazy var hats = [
        work,
        personal,
        spare,
    ]
    private let dueWork = CodexFixture.login(CodexFixture.work, refresh: "work-1", expiresAt: CodexFixture.now.addingTimeInterval(3600))
    private lazy var desk: CodexDesk = {
        var world = server.world(home: home, keychain: keychain)
        world.quietDoor = door
        world.waitForCodex = 0.5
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
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        let target = Locked(personal)
        let outcome = Locked<CodexAutoWear?>(nil)
        let pick = { [hats, work] in
            CodexAutoPick(
                target: target.value,
                insteadOf: work.id,
                among: hats
            )
        }
        desk.wear(deciding: pick) {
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
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        let fresh = CodexFixture.login(CodexFixture.work, refresh: "work-fresh")

        desk.relogin(work, with: fresh, isWorn: true, among: hats) { _, _ in }

        XCTAssertEqual(keychain.contents[Slot.codexParked(work.id)], fresh)
        XCTAssertEqual(desk.heldIDs(), [], "a quit now would call a login that is in the keychain lost")
        XCTAssertEqual(liveRefresh, "work-1")
        flight.land()
        waitUntil("the file is written") { liveRefresh == "work-fresh" }
    }

    func testARenewalQueuedBeforeASignInAgainSettlesWithoutRenewingTheOldLogin() throws {
        server.answers = [
            (400, Data(#"{"error":"invalid_grant"}"#.utf8)),
        ]
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        let fresh = CodexFixture.login(CodexFixture.work, refresh: "work-fresh")
        let answered = Locked(false)
        let toldToSignIn = Locked<[String]>([])
        broker.onNeedsSignIn = { id, _ in toldToSignIn.mutate { $0.append(id) } }
        broker.renewTheWorn(work)
        desk.relogin(work, with: fresh, isWorn: true, among: hats) { _, _ in answered.value = true }

        flight.land()

        waitUntil("the sign-in again answers") { answered.value }
        XCTAssertEqual(server.sentRefreshTokens, [], "the renewal spent the old login the sign-in again replaces")
        XCTAssertEqual(toldToSignIn.value, [], "the hat just signed in again was reported as needing a sign-in")
        XCTAssertEqual(liveRefresh, "work-fresh")
        XCTAssertEqual(CodexFixture.refreshToken(in: keychain.contents[Slot.codexParked(work.id)]), "work-fresh")
        waitUntil("the gateway follows the file") { state.login?.accessToken == CodexAuth(data: fresh)?.accessToken }
    }

    func testALimitWithNoHatToGoToDoesNotShutTheGate() throws {
        let refused = try XCTUnwrap(state.login)
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        defer { flight.land() }
        let answered = Locked(false)

        let everyHat: Set = [
            work.id,
            personal.id,
            spare.id,
        ]
        broker.usageLimit(refused, tried: everyHat) { _ in answered.value = true }

        XCTAssertTrue(answered.value, "the limit with nothing to wear waited for the stream in the air")
        XCTAssertFalse(quiet.isClosed)
    }

    func testAWearThatGivesWayLeavesTheGatewayOnTheLoginInTheFile() throws {
        desk.noteWorn(work.id)
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        let outcome = Locked<CodexAutoWear?>(nil)
        let pick = CodexAutoPick(
            target: personal,
            insteadOf: work.id,
            among: hats
        )
        desk.wear(deciding: { pick }) { outcome.value = $0 }
        try CodexFixture.login(sparePerson, refresh: "s-elsewhere").write(to: home.auth)

        flight.land()

        waitUntil("the wear answers") { outcome.value != nil }
        XCTAssertEqual(outcome.value, .moved)
        XCTAssertEqual(state.login?.hatID, spare.id, "the gateway kept the login that is no longer in the file")
    }

    private func createDesk(_ change: (inout CodexWorld) -> Void) -> (CodexDesk, CodexGatewayDesk) {
        var world = server.world(home: home, keychain: keychain)
        world.quietDoor = door
        world.waitForCodex = 0.5
        change(&world)
        let local = CodexDesk(world: world)
        let gateway = CodexGatewayDesk(desk: local, state: state)
        gateway.hats = CodexGatewayHats(all: hats, candidates: hats)

        return (local, gateway)
    }

    private static func isOpening(_ quiet: CodexGatewayQuiet) -> Bool {
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline, quiet.isClosed { Thread.sleep(forTimeInterval: 0.01) }

        return !quiet.isClosed
    }

    func testTheParkedHatsRenewalAfterAWearRunsWithTheGateOpening() {
        server.renewed([
            "access_token": "work-access-2",
            "refresh_token": "work-2",
        ])
        let openedDuringTheRenewal = Locked<Bool?>(nil)
        server.duringSend = { [quiet] in openedDuringTheRenewal.value = Self.isOpening(quiet) }
        let worn = expectation(description: "worn")

        desk.wear(personal, among: hats, over: nil) { _, _ in worn.fulfill() }

        XCTAssertEqual(XCTWaiter.wait(for: [
            worn,
        ], timeout: 5), .completed)
        XCTAssertEqual(server.sentRefreshTokens, [
            "work-1",
        ])
        XCTAssertEqual(openedDuringTheRenewal.value, true, "the gate stayed shut through the renewal of the parked hat")
    }

    func testTheWaitForCodexsOwnWriteAfterA401RunsWithTheGateOpen() throws {
        server.answers = [
            (400, Data(#"{"error":"invalid_grant"}"#.utf8)),
        ]
        let openedWhileWaiting = Locked<Bool?>(nil)
        let (_, gateway) = createDesk { world in
            world.pause = { [quiet] _, next in
                if openedWhileWaiting.value == nil { openedWhileWaiting.value = Self.isOpening(quiet) }
                next()
            }
        }
        let refused = try XCTUnwrap(state.login)
        let recovery = Locked<CodexGatewayRecovery?>(nil)

        gateway.unauthorized(refused) { recovery.value = $0 }

        waitUntil("the 401 is answered") { recovery.value != nil }
        XCTAssertEqual(recovery.value, .needsSignIn)
        XCTAssertEqual(openedWhileWaiting.value, true, "the gate stayed shut while Hats waited for Codex to write")
    }

    func testASecondLimitWithNothingLeftToWearAnswersWithoutWaitingForTheRetriedStream() throws {
        quiet.longestWait = 5
        let refused = try XCTUnwrap(state.login)
        let first = try XCTUnwrap(quiet.findAdmittedFlight())
        let answered = Locked<[String?]>([])
        let tried: Set = [
            work.id,
        ]
        broker.usageLimit(refused, tried: tried) { login in answered.mutate { $0.append(login?.hatID) } }
        broker.usageLimit(refused, tried: tried) { login in answered.mutate { $0.append(login?.hatID) } }
        let retried = Locked<CodexGatewayFlight?>(nil)
        quiet.admit { flight in { retried.value = flight } }

        first.land()

        waitUntil("both limits answer", timeout: 2) { answered.value.count == 2 }
        XCTAssertEqual(answered.value, [
            personal.id,
            personal.id,
        ])
        XCTAssertEqual(liveRefresh, "p-1")
        XCTAssertFalse(retried.value?.hasLanded ?? true, "the retried stream is still in the air")
        retried.value?.land()
    }

    func testAGatewayStartedDuringAWriteWithoutOneStaysShutUntilTheWriteEnds() {
        door.retire(quiet)
        let started = CodexGatewayQuiet()
        started.afterTheWrite = 0.3
        started.journaling = { _, _ in }
        let (local, gateway) = createDesk { [door] world in
            world.home.rename = { from, to in
                door.serve(started)
                try CodexHome.systemRename(from, to)
            }
        }
        defer { withExtendedLifetime(gateway) {} }

        local.wear(personal, among: hats, over: nil) { _, _ in }

        XCTAssertEqual(liveRefresh, "p-1")
        XCTAssertTrue(started.isClosed, "the gateway started during the write let requests through at once")
        waitUntil("the gateway opens after the pause") { !started.isClosed }
    }

    func testA401BehindAPendingSignInAgainIsRetriedOnTheNewLogin() throws {
        let refused = try XCTUnwrap(state.login)
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        let fresh = CodexFixture.login(CodexFixture.work, refresh: "work-fresh")
        let recovery = Locked<CodexGatewayRecovery?>(nil)
        desk.relogin(work, with: fresh, isWorn: true, among: hats) { _, _ in }
        broker.unauthorized(refused) { recovery.value = $0 }

        flight.land()

        waitUntil("the 401 is answered") { recovery.value != nil }
        guard case .retry(let next)? = recovery.value else {
            return XCTFail("expected a retry, got \(String(describing: recovery.value))")
        }
        XCTAssertEqual(next.accessToken, CodexAuth(data: fresh)?.accessToken, "the retry went on the refused login")
        XCTAssertEqual(server.sentRefreshTokens, [])
    }

    func testTheAnswerOfALimitOutsideTheLineNeverWears() throws {
        let refused = try XCTUnwrap(state.login)
        let next = Locked<CodexGatewayLogin?>(nil)
        let tried: Set = [
            work.id,
        ]

        broker.answerTheLimit(refused, tried, seen: state.login, among: broker.hats) { next.value = $0 }

        XCTAssertEqual(liveRefresh, "work-1", "a hat was worn outside the line")
        XCTAssertNil(next.value)
    }

    func testTheWaitForCodexsOwnWriteLeavesTheDeskFreeForOtherWork() throws {
        server.answers = [
            (400, Data(#"{"error":"invalid_grant"}"#.utf8)),
        ]
        let queue = DispatchQueue(label: "test.codex.desk")
        let (local, gateway) = createDesk { world in
            world.run = { queue.async(execute: $0) }
            world.waitForCodex = 1
        }
        let refused = try XCTUnwrap(state.login)
        let recovery = Locked<CodexGatewayRecovery?>(nil)
        gateway.unauthorized(refused) { recovery.value = $0 }
        waitUntil("the renewal was refused") { recovery.value != nil || server.sent.count == 1 }
        let other = DispatchSemaphore(value: 0)

        local.renew([]) { _ in other.signal() }

        XCTAssertTrue(hasHappened(other, within: 0.4), "other desk work waited behind the wait for Codex's own write")
        XCTAssertNil(recovery.value)
        waitUntil("the 401 is answered") { recovery.value != nil }
    }
}
