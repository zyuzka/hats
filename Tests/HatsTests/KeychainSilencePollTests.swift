import XCTest
@testable import Hats

final class KeychainSilencePollTests: XCTestCase {
    private let live = FakeSlots.live
    private let parked = Slot.parked("b")

    private func createRig() -> PollRig {
        let rig = PollRig(["a", "b"])
        rig.answers = ["token-a": rig.used(10), "token-b": rig.used(20)]

        return rig
    }

    private func ticksThatRead(_ slot: String, of rig: PollRig, among ticks: ClosedRange<Int>) -> [Int] {
        ticks.filter { _ in
            let before = rig.slots.reads.filter { $0 == slot }.count
            rig.poll()

            return rig.slots.reads.filter { $0 == slot }.count > before
        }
    }

    func testASilentSlotIsNamedOnItsHatAndTheOthersAreStillRead() {
        for (silent, slot, other) in [("a", live, "b"), ("b", parked, "a")] {
            let rig = createRig()
            rig.poll()
            let earlier = rig.watch.readings[silent]
            let key = rig.watch.liveCredential
            rig.slots.silentReads = [slot]

            rig.poll()

            XCTAssertEqual(rig.watch.troubles[silent], .credentialUnanswered)
            XCTAssertNotNil(earlier)
            XCTAssertEqual(rig.watch.readings[silent], earlier, "the earlier number stays")
            XCTAssertEqual(rig.watch.freshInTheLastPoll, [other])
            XCTAssertNil(rig.accounts.first { $0.id == silent }?.authRefusedAt, "the login is not marked refused")
            XCTAssertTrue(rig.watch.refusedWhileParked.isEmpty)
            XCTAssertTrue(rig.watch.deadWhileParked.isEmpty)
            XCTAssertNotNil(key)
            XCTAssertEqual(rig.watch.liveCredential, key, "headers still name the worn hat")

            rig.poll()
            XCTAssertEqual(rig.watch.freshInTheLastPoll, [other], "the next tick runs")
            XCTAssertEqual(rig.watch.troubles[silent], .credentialUnanswered, "a skipped tick keeps the reason")
            XCTAssertEqual(rig.watch.readings[silent], earlier)
            XCTAssertEqual(rig.watch.liveCredential, key)
        }
    }

    func testTheKeyOfAHatTakenOffIsNotKept() {
        let rig = createRig()
        rig.poll()
        rig.slots.silentReads = [live]
        rig.putOn("b")

        rig.poll()

        XCTAssertNil(rig.watch.liveCredential)
    }

    func testASilentSlotIsNeverAskedAgainAfterFiveMinutes() {
        let worn = createRig()
        worn.slots.silentReads = [live]
        XCTAssertEqual(ticksThatRead(live, of: worn, among: 1...8), [1, 3, 5, 7], "every ten minutes")

        let taken = createRig()
        taken.slots.silentReads = [parked]
        XCTAssertEqual(ticksThatRead(parked, of: taken, among: 1...18), [1, 3, 5, 9, 17], "and longer each time")
    }

    func testAPersonIsAnsweredAtOnceAndAWakeIsNot() {
        let rig = createRig()
        rig.slots.silentReads = [live]
        rig.poll()

        rig.poll(after: 5, from: .wake)
        rig.poll(after: 5, from: .usageHeaders)
        XCTAssertEqual(rig.slots.reads.filter { $0 == live }.count, 1)

        rig.poll(after: 5, from: .outOfBand)
        XCTAssertEqual(rig.slots.reads.filter { $0 == live }.count, 2)
    }

    func testTheWakeOfTheMacDoesNotAskASilentSlot() {
        let rig = createRig()
        rig.slots.silentReads = [live]
        rig.poll()
        rig.watch.wakeDelay = 0
        let landed = expectation(description: "the poll after the wake landed")
        rig.watch.onReadings = { _ in landed.fulfill() }

        rig.wakes.post(name: NSWorkspace.didWakeNotification, object: nil)
        wait(for: [landed], timeout: 1.5)

        XCTAssertEqual(rig.slots.reads.filter { $0 == live }.count, 1)
        XCTAssertEqual(rig.slots.reads.filter { $0 == parked }.count, 2, "the wake did poll")
    }

    func testAPersonsPollQueuedBehindARunningOneIsNotLostToTheTimer() {
        let rig = createRig()
        rig.slots.silentReads = [live]
        rig.poll()
        rig.whenAsked = { [unowned rig] _ in
            rig.whenAsked = { _ in }
            DispatchQueue.main.async {
                rig.watch.poll(rig.hats, from: .outOfBand)
                rig.watch.poll(rig.hats, from: .timer)
            }
        }
        rig.poll()
        let queued = expectation(description: "the queued poll landed")
        rig.watch.onReadings = { _ in queued.fulfill() }
        wait(for: [queued], timeout: 1.5)

        XCTAssertEqual(rig.slots.reads.filter { $0 == live }.count, 2)
    }

    func testOpeningTheListAsksOnlyWhenTheKeychainWasSilent() throws {
        let rig = createRig()
        rig.poll()
        let before = rig.slots.reads.count
        rig.watch.askTheSilentKeychainAgain(rig.hats)
        rig.poll()
        XCTAssertEqual(rig.slots.reads.count, before + 2, "only the tick read the two slots")

        rig.slots.silentReads = [live]
        rig.poll()
        rig.slots.silentReads = []
        let landed = expectation(description: "the poll landed")
        rig.watch.onReadings = { _ in landed.fulfill() }
        rig.watch.askTheSilentKeychainAgain(rig.hats)
        wait(for: [landed], timeout: 1.5)
        XCTAssertNil(rig.watch.troubles["a"])
        XCTAssertFalse(rig.watch.isLiveSlotSilent)

        let opening = try source("main.swift").components(separatedBy: "popover.willShow = ").last ?? ""
        let body = opening.components(separatedBy: "login.liveLoginMoved").first ?? ""
        XCTAssertTrue(body.contains("usage.askTheSilentKeychainAgain(hatsForUsage())"))
    }

    func testAnAnswerEndsTheReasonAlsoWhenTheServerIsNotAsked() {
        let rig = createRig()
        rig.answers["token-b"] = .errored(429)
        for _ in 1...3 { rig.poll() }
        rig.slots.silentReads = [parked]
        rig.poll(after: 1)
        XCTAssertEqual(rig.watch.troubles["b"], .credentialUnanswered)
        rig.slots.silentReads = []

        rig.poll(after: 1, from: .outOfBand)

        XCTAssertEqual(rig.asks(for: "b"), 2, "the wait for the server goes on")
        XCTAssertNil(rig.watch.troubles["b"])
    }

    func testARenewalDoesNotAskASilentLiveSlotOnceMore() {
        let rig = createRig()
        rig.store("old", of: "b", expired: true)
        rig.slots.silentReads = [live]

        rig.poll()
        rig.poll()

        XCTAssertEqual(rig.slots.reads.filter { $0 == live }.count, 1)
        XCTAssertTrue(rig.slots.renewals.isEmpty, "a login that may be the worn one is not renewed")
    }

    func testARenewedLoginWhoseWriteWasSilentIsReadBack() {
        let rig = createRig()
        rig.store("old", of: "b", expired: true)
        rig.slots.silentWrites = [parked]
        rig.slots.answer = .renewed(RenewedLogin(
            accessToken: "token-b",
            refreshToken: "refresh-b",
            expiresAt: rig.now.addingTimeInterval(8 * 3600),
            refreshExpiresAt: nil,
            scopes: [],
            account: nil
        ))

        rig.poll()

        XCTAssertNil(rig.watch.troubles["b"])
        XCTAssertNotNil(rig.watch.readings["b"], "the write landed, so the login is used")
    }

    func testAutoSwitchWaitsForTheKeychainAndSaysSo() {
        let rig = createRig()
        rig.answers["token-a"] = rig.used(95)
        rig.poll()
        XCTAssertEqual(rig.outcome().wearsHat, "b")
        rig.slots.silentReads = [live]
        rig.poll()

        let world = AutoSwitchWorld.of(snapshot: rig.snapshot(), watch: rig.watch, from: .aPollLanded)
        let holding = AutoSwitchEngine.reasonForHolding(policy: rig.policy, world: world, at: rig.now)

        XCTAssertEqual(rig.outcome().decision, .hold, "a switch would read the silent slot on the main thread")
        XCTAssertEqual(holding, .keychainSilent)
        XCTAssertEqual(AutoSwitchWarning.of(
            decision: .hold,
            holding: holding,
            blindness: world.blindness,
            onVacation: []
        ), .willSwitchWhenItCan)

        rig.slots.silentReads = []
        rig.poll(from: .outOfBand)
        XCTAssertEqual(rig.outcome().wearsHat, "b")
    }

    func testASilentAutomaticSwitchIsNotTriedOnEveryTick() throws {
        let rig = createRig()
        rig.answers["token-a"] = rig.used(95)
        rig.poll()

        rig.watch.noteTheKeychainDidNotAnswer()

        XCTAssertNil(rig.outcome().wearsHat)
        rig.poll()
        XCTAssertNil(rig.outcome().wearsHat)
        rig.poll()
        XCTAssertEqual(rig.outcome().wearsHat, "b", "the slot answered the poll")
        XCTAssertTrue(try source("AppDelegate+AutoSwitch.swift")
            .contains("if error is KeychainUnanswered { usage.noteTheKeychainDidNotAnswer() }"))
    }

    private func source(_ name: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/Hats/\(name)"),
            encoding: .utf8
        )
    }
}
