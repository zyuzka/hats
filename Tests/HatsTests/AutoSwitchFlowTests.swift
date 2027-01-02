import XCTest
@testable import Hats

final class AutoSwitchFlowTests: OffMainCase {
    private var policy = AutoSwitchPolicy(isOn: true)
    private var world = AutoSwitchWorld(onVacation: [], keychain: .answering)
    private var results: [Result<Bool, Error>] = []
    private var refusals = 0
    private var hasPutOn = 0
    private var flow: AutoSwitchFlow!

    override func setUpWithError() throws {
        try super.setUpWithError()
        policy.order = [b.id, c.id]
        world.wearing = a.id
        world.eligible = [b.id, c.id]
        world.readings = [a.id: used(100), b.id: used(5), c.id: used(5)]
        flow = AutoSwitchFlow(
            desk: desk,
            decide: { [unowned self] _ in decide() },
            switching: { [unowned self] in
                try store.hasSwitched(
                    by: $0,
                    meters: .unavailable,
                    targetMeters: .unavailable,
                    using: $1
                )
            },
            settled: { [unowned self] result, _ in results.append(result) },
            refused: { [unowned self] _, _ in refusals += 1 },
            hasPutOn: { [unowned self] in hasPutOn += 1 },
            decideAgain: { [unowned self] in flow.start(decide(), from: .aPollLanded) }
        )
    }

    private func used(_ percent: Int) -> UsageReading {
        UsageReading(session: UsageWindow(used: percent, limit: 100, resetsAt: nil), weekly: nil)
    }

    private func decide() -> AutoSwitchOutcome {
        AutoSwitchEngine.outcome(policy: policy, world: world, now: Date())
    }

    private func start(_ meanwhile: () -> Void) {
        XCTAssertEqual(decide().wearsHat, b.id)
        claude.hold()
        flow.start(decide(), from: .aPollLanded)
        waitForTheQuestion(claude)
        meanwhile()
        claude.open()
        runTheMainLoop(until: { !results.isEmpty })
        runTheMainLoop(until: { !desk.isSwitching })
    }

    private func assertOvertaken(line: UInt = #line) {
        XCTAssertThrowsError(try results.first?.get(), line: line) {
            XCTAssertTrue($0 is AutoSwitchOvertaken, "\($0)", line: line)
        }
        XCTAssertEqual(refusals, 0, line: line)
    }

    func testAHatThatIsOnButNotSavedCountsAsPutOn() {
        flow = AutoSwitchFlow(
            desk: desk,
            decide: { [unowned self] _ in decide() },
            switching: { _, _ in throw WornButNotSaved(cause: SwitchError.identityUnknown) },
            settled: { [unowned self] result, outcome in results.append(outcome.getSwitch(from: result)) },
            refused: { [unowned self] _, _ in refusals += 1 },
            hasPutOn: { [unowned self] in hasPutOn += 1 },
            decideAgain: { XCTFail("the hat is on") }
        )

        start {}
        runTheMainLoop(until: { hasPutOn == 1 })

        XCTAssertEqual(try? results.first?.get(), true, "the change is noted, so it can be taken back")
        XCTAssertEqual(refusals, 0)
    }

    func testAReasonThatIsGoneStopsTheChange() {
        start { world.readings[a.id] = used(3) }

        assertOvertaken()
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(liveToken, "live-a")
        XCTAssertTrue(keychain.writes.isEmpty)
        XCTAssertEqual(hasPutOn, 0)
    }

    func testAHatThatRanOutMeanwhileGivesWayToTheNextOneAtOnce() {
        start { world.readings[b.id] = used(100) }

        assertOvertaken()
        runTheMainLoop(until: { hasPutOn == 1 })
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(liveToken, "stored-c")
    }

    func testAHatRefusedMeanwhileIsNotPutOn() {
        start { world.eligible = [c.id] }

        assertOvertaken()
        runTheMainLoop(until: { hasPutOn == 1 })
        XCTAssertEqual(liveToken, "stored-c")
    }

    func testAHatRemovedMeanwhileLeadsToANewDecisionAtOnce() {
        start { do { try store.remove(c.id) } catch { XCTFail("\(error)") } }

        assertOvertaken()
        runTheMainLoop(until: { hasPutOn == 1 })
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(liveToken, "stored-\(b.email)")
    }

    func testTurningTheSwitchOffStopsTheChange() {
        start { policy.isOn = false }

        assertOvertaken()
        XCTAssertEqual(liveToken, "live-a")
    }

    func testANoticeSettingDoesNotStopTheChangeAndCountsForIt() {
        let earlier = policy.notifies
        start { policy.notifies = !earlier }

        XCTAssertTrue(try XCTUnwrap(results.first).get())
        XCTAssertEqual(liveToken, "stored-\(b.email)")
    }
}
