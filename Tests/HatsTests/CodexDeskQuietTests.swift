import XCTest
@testable import Hats

final class CodexDeskQuietTests: XCTestCase {
    private let home = CodexFixture.home()
    private let keychain = FakeKeychain()
    private let server = FakeCodexServer()
    private let state = CodexGatewayState()
    private let quiet = CodexGatewayQuiet()
    private let door = CodexQuietDoor()
    private let journaled = Locked<[[String: String]]>([])
    private let work = CodexFixture.ticket("hat-work", CodexFixture.work)
    private let personal = CodexFixture.ticket("hat-personal", CodexFixture.personal)
    private let dueWork = CodexFixture.login(
        CodexFixture.work,
        refresh: "work-1",
        expiresAt: CodexFixture.now.addingTimeInterval(3600)
    )
    private lazy var desk: CodexDesk = {
        var world = server.world(home: home, keychain: keychain)
        world.quietDoor = door
        return CodexDesk(world: world)
    }()
    private lazy var broker = CodexGatewayDesk(desk: desk, state: state)
    private lazy var personalInsteadOfWork = CodexAutoPick(
        target: personal,
        insteadOf: work.id,
        among: [
            work,
            personal,
        ]
    )

    override func setUpWithError() throws {
        try super.setUpWithError()
        quiet.afterTheWrite = 0.3
        quiet.journaling = { [journaled] operation, line in
            guard operation == "codexGateway.quiet" else { return }
            journaled.mutate { $0.append(line) }
        }
        door.serve(quiet)
        try dueWork.write(to: home.auth)
        keychain.contents[Slot.codexParked(personal.id)] = CodexFixture.login(CodexFixture.personal, refresh: "p-1")
        broker.hats = CodexGatewayHats(all: [work, personal], candidates: [work, personal])
        broker.noticeTheLiveFile()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: home.url)
        super.tearDown()
    }

    private var liveRefresh: String? { CodexFixture.refreshToken(in: try? Data(contentsOf: home.auth)) }

    private func assertTheWriteWaitsForTheFlight(
        _ writer: String,
        refreshAfter: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        write: () -> Void
    ) throws {
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())

        write()

        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(liveRefresh, "work-1", "the file was written under a stream in the air", file: file, line: line)
        flight.land()
        waitUntil("the file is written") { liveRefresh == refreshAfter }
        XCTAssertTrue(quiet.isClosed, "the pause after the write holds the gate", file: file, line: line)
        waitUntil("the gate opens after the pause") { !quiet.isClosed }
        XCTAssertEqual(journaled.value.map { $0["writer"] }, [writer], file: file, line: line)
        XCTAssertEqual(journaled.value.first?["inFlight"], "1", file: file, line: line)
    }

    func testARenewalByDateWaitsForTheStreamInTheAirLikeAChange() throws {
        server.renewed(["access_token": "work-access-2", "refresh_token": "work-2"])

        try assertTheWriteWaitsForTheFlight("renew", refreshAfter: "work-2") { broker.renewTheWorn(work) }

        XCTAssertEqual(server.sentRefreshTokens, ["work-1"], "the renewal itself is not held, only the write")
        waitUntil("the gateway follows") { state.login?.accessToken == "work-access-2" }
    }

    func testARenewalAfterA401WaitsForTheOtherStreamsToo() throws {
        server.renewed(["access_token": "work-access-2", "refresh_token": "work-2"])
        let refused = try XCTUnwrap(state.login)
        let recovery = Locked<CodexGatewayRecovery?>(nil)

        try assertTheWriteWaitsForTheFlight("renew", refreshAfter: "work-2") {
            broker.unauthorized(refused) { recovery.value = $0 }
        }

        guard case .retry(let next) = recovery.value else { return XCTFail("no retry") }
        XCTAssertEqual(next.accessToken, "work-access-2")
    }

    func testSigningTheWornHatInAgainWaitsForTheStreamInTheAir() throws {
        let fresh = CodexFixture.login(CodexFixture.work, refresh: "work-fresh")

        try assertTheWriteWaitsForTheFlight("relogin", refreshAfter: "work-fresh") {
            desk.relogin(work, with: fresh, isWorn: true, among: [work, personal]) { _, _ in }
            XCTAssertEqual(keychain.contents[Slot.codexParked(work.id)], fresh, "the slot is written at once, before the wait")
        }

        XCTAssertEqual(keychain.contents[Slot.codexParked(work.id)], fresh)
    }

    func testAChangeOfHatWaitsForTheStreamInTheAir() throws {
        try assertTheWriteWaitsForTheFlight("wear", refreshAfter: "p-1") {
            desk.wear(personal, among: [work, personal], over: nil) { _, _ in }
        }

        XCTAssertEqual(state.login?.hatID, personal.id)
    }

    func testAWearThatWritesNothingOpensTheGateAtOnce() {
        quiet.afterTheWrite = 30
        keychain.contents[Slot.codexParked(work.id)] = dueWork
        let worn = expectation(description: "worn")
        let outcome = Locked<CodexWorn?>(nil)

        desk.wear(work, among: [work, personal], over: nil) { result, _ in
            outcome.value = try? result.get()
            worn.fulfill()
        }

        wait(for: [worn], timeout: 5)
        XCTAssertEqual(outcome.value, .alreadyWorn(work.id))
        waitUntil("nothing was written, so nothing is held") { !quiet.isClosed }
        XCTAssertEqual(journaled.value.count, 1)
    }

    func testARenewalThatIsNotDueNeverShutsTheGate() throws {
        let farOff = CodexFixture.login(CodexFixture.work, refresh: "w", expiresAt: CodexFixture.now.addingTimeInterval(5 * 86400))
        try farOff.write(to: home.auth)

        broker.renewTheWorn(work)

        XCTAssertFalse(quiet.isClosed)
        XCTAssertEqual(journaled.value.count, 0, "a renewal with nothing to write did not hold Codex up")
    }

    func testWithoutTheGatewayAWriteGoesAtOnceAsBefore() {
        door.retire(quiet)
        _ = quiet.findAdmittedFlight()

        desk.wear(personal, among: [work, personal], over: nil) { _, _ in }

        XCTAssertEqual(liveRefresh, "p-1", "no gateway, no wait")
        XCTAssertEqual(journaled.value.count, 0)
    }

    func testTheWaitDoesNotHoldTheDesksQueue() throws {
        let queue = DispatchQueue(label: "test.codex.quiet")
        var world = server.world(home: home, keychain: keychain)
        world.run = { queue.async(execute: $0) }
        world.quietDoor = door
        let queued = CodexDesk(world: world)
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        let worn = DispatchSemaphore(value: 0)
        let renewed = DispatchSemaphore(value: 0)

        queued.wear(personal, among: [work, personal], over: nil) { _, _ in worn.signal() }
        queued.renew([personal]) { _ in renewed.signal() }

        XCTAssertTrue(hasHappened(renewed, within: 2), "other work on the desk waited behind the writer")
        XCTAssertFalse(hasHappened(worn, within: 0.1))
        flight.land()
        XCTAssertTrue(hasHappened(worn, within: 5))
    }

    func testTheGatewaysWearAtALimitWaitsForTheStreamInTheAir() throws {
        let refused = try XCTUnwrap(state.login)
        let next = Locked<CodexGatewayLogin?>(nil)

        try assertTheWriteWaitsForTheFlight("wear", refreshAfter: "p-1") {
            broker.usageLimit(refused, tried: [work.id]) { next.value = $0 }
        }

        XCTAssertEqual(next.value?.hatID, personal.id)
    }

    func testTheAutomaticWearWaitsForTheStreamInTheAir() throws {
        desk.noteWorn(work.id)
        let outcome = Locked<CodexAutoWear?>(nil)

        try assertTheWriteWaitsForTheFlight("wear", refreshAfter: "p-1") {
            let pick = personalInsteadOfWork
            desk.wear(deciding: { pick }) { outcome.value = $0 }
        }

        waitUntil("the wear answers") { outcome.value != nil }
        guard case .worn? = outcome.value else { return XCTFail("expected a wear, got \(String(describing: outcome.value))") }
    }

    func testTheAutomaticWearGivesWayWhenTheFileMovedWhileItWaited() throws {
        desk.noteWorn(work.id)
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        let outcome = Locked<CodexAutoWear?>(nil)
        let pick = personalInsteadOfWork
        desk.wear(deciding: { pick }) { outcome.value = $0 }
        let movedBySomeoneElse = CodexFixture.login(CodexFixture.personal, refresh: "p-elsewhere")
        try movedBySomeoneElse.write(to: home.auth)

        flight.land()

        waitUntil("the wear answers") { outcome.value != nil }
        XCTAssertEqual(outcome.value, .moved)
        XCTAssertEqual(try Data(contentsOf: home.auth), movedBySomeoneElse, "the file someone else wrote stays")
        XCTAssertEqual(state.login?.hatID, personal.id, "a held request would leave on the hat that is no longer in the file")
        waitUntil("the gate opens at once") { !quiet.isClosed }
    }

    func testARenewalSendsNoRefreshWhileItWaitsForTheStreamInTheAir() throws {
        server.renewed(["access_token": "work-access-2", "refresh_token": "work-2"])
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())

        broker.renewTheWorn(work)

        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(server.sentRefreshTokens, [], "the refresh token was spent while auth.json still held it")
        flight.land()
        waitUntil("the file is written") { liveRefresh == "work-2" }
        XCTAssertEqual(server.sentRefreshTokens, ["work-1"])
    }

    func testA401WhoseHatWasChangedDuringTheWaitIsRetriedOnTheNewHat() throws {
        let refused = try XCTUnwrap(state.login)
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        let recovery = Locked<CodexGatewayRecovery?>(nil)
        broker.unauthorized(refused) { recovery.value = $0 }
        let personalLive = CodexFixture.login(CodexFixture.personal, refresh: "p-1")
        try personalLive.write(to: home.auth)
        state.wear(hatID: personal.id, auth: personalLive)

        flight.land()

        waitUntil("the 401 is answered") { recovery.value != nil }
        guard case .retry(let next)? = recovery.value else {
            return XCTFail("expected a retry on the new hat, got \(String(describing: recovery.value))")
        }
        XCTAssertEqual(next.hatID, personal.id)
        XCTAssertEqual(server.sentRefreshTokens, [], "nothing of the hat that is no longer worn was renewed")
    }

    func testASignInAgainQueuedBehindAWearKeepsTheNewLoginInTheSlot() throws {
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        let newWork = CodexFixture.login(CodexFixture.work, refresh: "work-new")
        let answered = Locked<Bool>(false)
        desk.wear(personal, among: [work, personal], over: nil) { _, _ in }
        desk.relogin(work, with: newWork, isWorn: true, among: [work, personal]) { _, _ in answered.value = true }

        flight.land()

        waitUntil("the sign-in again answers") { answered.value }
        XCTAssertEqual(liveRefresh, "p-1", "the wear asked first, so the file holds the new hat")
        XCTAssertEqual(CodexFixture.refreshToken(in: keychain.contents[Slot.codexParked(work.id)]), "work-new",
                       "the parked old login of the hat overwrote the new one")
    }

    func testALimitAnsweredWithoutTheGateWearsNothingFromAListThatGrewMeanwhile() throws {
        let refused = try XCTUnwrap(state.login)
        let before = CodexGatewayHats(all: [work, personal], candidates: [work])
        broker.hats = CodexGatewayHats(all: [work, personal], candidates: [work, personal])
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        defer { flight.land() }
        let next = Locked<CodexGatewayLogin?>(nil)

        broker.answerTheLimit(refused, [work.id], seen: state.login, among: before) { next.value = $0 }

        XCTAssertEqual(liveRefresh, "work-1", "a hat was worn without the gate")
        XCTAssertNil(next.value)
    }

    func testA401WhoseFileCodexMovedDuringTheWaitIsRetriedOnTheHatInTheFile() throws {
        let refused = try XCTUnwrap(state.login)
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        let recovery = Locked<CodexGatewayRecovery?>(nil)
        broker.unauthorized(refused) { recovery.value = $0 }
        try CodexFixture.login(CodexFixture.personal, refresh: "p-1").write(to: home.auth)

        flight.land()

        waitUntil("the 401 is answered") { recovery.value != nil }
        guard case .retry(let next)? = recovery.value else {
            return XCTFail("expected a retry on the hat in the file, got \(String(describing: recovery.value))")
        }
        XCTAssertEqual(next.hatID, personal.id)
    }

    func testTheAutomaticWearGivesWayWhenItsTargetIsNoLongerWantedAfterTheWait() throws {
        desk.noteWorn(work.id)
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        let wanted = Locked(true)
        let outcome = Locked<CodexAutoWear?>(nil)
        let pick = personalInsteadOfWork
        desk.wear(deciding: { wanted.value ? pick : nil }) {
            outcome.value = $0
        }
        wanted.value = false

        flight.land()

        waitUntil("the wear answers") { outcome.value != nil }
        XCTAssertEqual(outcome.value, .notWanted)
        XCTAssertEqual(liveRefresh, "work-1", "a hat sent on vacation during the wait was worn")
    }

    private func deskWhoseWriteDoesNotReadBack(failingTheRollback: Bool) -> (CodexDesk, CodexGatewayDesk) {
        var world = server.world(home: home, keychain: keychain)
        world.quietDoor = door
        let renames = Locked(0)
        world.home.rename = { from, to in
            let count = renames.mutate { value -> Int in
                value += 1
                return value
            }
            if count > 1, failingTheRollback { throw CodexError.writeFailed("disk full") }
            try CodexHome.systemRename(from, to)
            if count == 1 { chmod(to.path, 0o644) }
        }
        let rolling = CodexDesk(world: world)
        let gateway = CodexGatewayDesk(desk: rolling, state: state)
        gateway.hats = CodexGatewayHats(all: [work, personal], candidates: [work, personal])

        return (rolling, gateway)
    }

    func testAWriteThatWasRolledBackStillHoldsTheGateForThePause() throws {
        quiet.afterTheWrite = 1
        let (rolling, _) = deskWhoseWriteDoesNotReadBack(failingTheRollback: false)
        let failed = DispatchSemaphore(value: 0)

        rolling.wear(personal, among: [work, personal], over: nil) { _, _ in failed.signal() }

        XCTAssertTrue(hasHappened(failed, within: 5))
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertTrue(quiet.isClosed, "the file was written twice, yet the gate opened at once")
        XCTAssertEqual(liveRefresh, "work-1")
    }

    func testAFailedRollbackLeavesTheGatewayOnTheLoginInTheFile() throws {
        let (rolling, gatewayDesk) = deskWhoseWriteDoesNotReadBack(failingTheRollback: true)
        defer { withExtendedLifetime(gatewayDesk) {} }
        let ended = DispatchSemaphore(value: 0)
        let outcome = Locked<Result<CodexWorn, Error>?>(nil)

        rolling.wear(personal, among: [work, personal], over: nil) { result, _ in
            outcome.value = result
            ended.signal()
        }

        XCTAssertTrue(hasHappened(ended, within: 5))
        guard case .success(.worn(let target, _, _))? = outcome.value else {
            return XCTFail("the new login is in the file, so the hat is on: \(String(describing: outcome.value))")
        }
        XCTAssertEqual(target, personal.id)
        XCTAssertEqual(liveRefresh, "p-1", "the new login stayed on the disk")
        XCTAssertEqual(rolling.world.home.permissions(), 0o600, "nobody else may read it")
        XCTAssertEqual(state.login?.hatID, personal.id, "the gateway still sends with the login that left the file")
    }
}
