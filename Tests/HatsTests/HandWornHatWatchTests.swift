import XCTest
@testable import Hats

final class HandWornHatWatchTests: XCTestCase {
    private func world(of rig: PollRig, keeping hold: HandWornHat) -> AutoSwitchWorld {
        AutoSwitchWorld.of(snapshot: rig.snapshot(), watch: rig.watch, from: .aPollLanded).keeping(hold, at: rig.now)
    }

    private func createRig(_ percent: Int) -> (rig: PollRig, hold: HandWornHat) {
        let rig = PollRig(["a", "b"])
        rig.answers["token-a"] = rig.used(percent)
        rig.answers["token-b"] = rig.used(5)
        rig.poll()
        let hold = HandWornHat.putOn("a", reading: rig.watch.readings["a"], policy: rig.policy, at: rig.now)
        rig.poll(after: 5, from: .person)

        return (rig, hold)
    }

    private func warning(of rig: PollRig, in world: AutoSwitchWorld) -> AutoSwitchWarning? {
        AutoSwitchWarning.of(
            decision: AutoSwitchEngine.outcome(policy: rig.policy, world: world, now: rig.now).decision,
            holding: AutoSwitchEngine.reasonForHolding(policy: rig.policy, world: world, at: rig.now),
            blindness: world.blindness,
            onVacation: world.onVacation
        )
    }

    func testAKeptHatWhoseUsageCannotBeReadStaysOnWithAWarning() throws {
        let (rig, hold) = createRig(92)
        XCTAssertNil(warning(of: rig, in: world(of: rig, keeping: hold)), "it was read")
        rig.answers["token-a"] = .unreachable

        for missed in 1...3 {
            rig.poll()
            let world = world(of: rig, keeping: hold)

            XCTAssertEqual(rig.watch.missed.count, missed)
            XCTAssertNil(AutoSwitchEngine.outcome(policy: rig.policy, world: world, now: rig.now).wearsHat)
            let raised = try XCTUnwrap(warning(of: rig, in: world), "\(missed)")
            XCTAssertEqual(raised, .unreadableAndPutOnByHand)
            XCTAssertTrue(raised.text(hat: "A", now: rig.now).1.contains("so it stays on"))
        }
    }

    func testAKeptLimitThatIsOutOfSightWarnsToo() {
        let (rig, hold) = createRig(92)
        rig.answers["token-a"] = .reading(UsageReading(
            session: nil,
            weekly: UsageWindow(used: 10, limit: 100, resetsAt: nil)
        ))
        rig.poll()
        rig.answers["token-a"] = .unreachable
        rig.poll()

        XCTAssertEqual(warning(of: rig, in: world(of: rig, keeping: hold)), .unreadableAndPutOnByHand)
    }

    func testAnAnswerAfterTheClickIsReadFromTheWatch() {
        let (rig, _) = createRig(89)
        let hold = HandWornHat.putOn("a", reading: rig.watch.readings["a"], policy: rig.policy, at: rig.now)
        rig.answers["token-a"] = rig.used(91)
        rig.poll(after: 1, from: .person)

        let world = world(of: rig, keeping: hold)

        XCTAssertEqual(world.handWorn?.limits.map(\.limit), [.session])
        XCTAssertNil(AutoSwitchEngine.outcome(policy: rig.policy, world: world, now: rig.now).wearsHat)
    }
}
