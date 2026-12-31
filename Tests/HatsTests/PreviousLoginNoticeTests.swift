import XCTest
@testable import Hats

final class PreviousLoginNoticeTests: XCTestCase {
    private func createError(hat: String = "b") -> PreviousLoginTooLarge {
        PreviousLoginTooLarge(
            hat: hat,
            isHatLive: true,
            owner: "a",
            stateFile: ".claude.json",
            cause: "why",
            size: LiveLoginTooLarge(loginBytes: 4200, commandBytes: 4300)
        )
    }

    private func createOutcome(notifies: Bool = true) -> AutoSwitchOutcome {
        AutoSwitchOutcome(decision: .hold, record: nil, notifies: notifies)
    }

    func testTheErrorIsToldOnceForACase() {
        var notice = PreviousLoginNotice()

        XCTAssertEqual(
            notice.findUntold(createError(), of: createOutcome())?.body,
            createError().localizedDescription
        )
        XCTAssertNil(notice.findUntold(createError(), of: createOutcome()), "the next poll says nothing more")
        XCTAssertNotNil(notice.findUntold(createError(hat: "c"), of: createOutcome()), "another hat is another case")

        notice.forget()
        XCTAssertNotNil(notice.findUntold(createError(hat: "c"), of: createOutcome()), "a hat was put on in between")
    }

    func testAProofReadAfterTheNoticeMakesTheNextFailureANewCase() {
        var notice = PreviousLoginNotice()
        let told = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNotNil(notice.findUntold(createError(), of: createOutcome(), at: told))

        for early in [nil, told.addingTimeInterval(-1), told] {
            notice.forget(whenProvenAt: early)
            XCTAssertNil(notice.findUntold(createError(), of: createOutcome(), at: told), "\(String(describing: early))")
        }

        notice.forget(whenProvenAt: told.addingTimeInterval(1))
        XCTAssertNotNil(notice.findUntold(createError(), of: createOutcome(), at: told.addingTimeInterval(2)))
        notice.forget(whenProvenAt: told.addingTimeInterval(1))
        XCTAssertNil(
            notice.findUntold(createError(), of: createOutcome(), at: told.addingTimeInterval(3)),
            "a proof older than the last notice is not a new one"
        )
    }

    func testOnlyAPollThatFindsTheWornHatsOwnLoginIsAProof() {
        let rig = PollRig(["a", "b"])
        for id in ["a", "b"] {
            rig.answers["token-\(id)"] = rig.used(5)
            rig.slots.profiles["token-\(id)"] = .identity(TokenIdentity(
                email: "\(id)@example.com",
                accountUUID: "number-\(id)",
                organizationUUID: nil,
                organizationName: nil
            ))
        }
        rig.poll()
        let proven = rig.now
        XCTAssertEqual(rig.watch.wornLoginProvenAt, proven)

        let own = rig.slots.contents[FakeSlots.live]
        rig.slots.contents[FakeSlots.live] = nil
        rig.poll()
        XCTAssertEqual(rig.watch.wornLoginProvenAt, proven, "no login is live")

        rig.slots.contents[FakeSlots.live] = rig.slots.contents[Slot.parked("b")]
        rig.poll()
        XCTAssertEqual(rig.watch.wornLoginProvenAt, proven, "the login of b under the name of a")

        rig.slots.contents[FakeSlots.live] = own
        rig.poll()
        XCTAssertEqual(rig.watch.wornLoginProvenAt, rig.now)
    }

    func testOtherErrorsAndSilentNoticesSayNothing() {
        var notice = PreviousLoginNotice()

        XCTAssertNil(notice.findUntold(SwitchError.identityUnknown, of: createOutcome()))
        XCTAssertNil(notice.findUntold(createError(), of: createOutcome(notifies: false)))
        XCTAssertNotNil(notice.findUntold(createError(), of: createOutcome()), "an untold one is not counted as told")
    }

    func testTheAppPostsItAndForgetsItAfterAChange() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats")
        func read(_ name: String) throws -> String {
            try String(contentsOf: sources.appendingPathComponent("\(name).swift"), encoding: .utf8)
        }
        let automatic = try read("AppDelegate+AutoSwitch")

        XCTAssertTrue(automatic.contains("""
            if let notice = previousLoginNotice.findUntold(error, of: outcome) {
                            Notifier.postShownInFront(title: notice.title, body: notice.body)
            """))
        XCTAssertTrue(automatic.contains("case .success(true):\n            previousLoginNotice.forget()"))
        XCTAssertTrue(try read("AppDelegate+HandWear").contains("previousLoginNotice.forget()"))
        let main = try read("main")
        let signIn = try XCTUnwrap(main.range(of: "login.signInSettled = {"))
        let afterASignIn = main[signIn.upperBound...].prefix(200)
        XCTAssertTrue(afterASignIn.contains("previousLoginNotice.forget()"), String(afterASignIn))
        let proof = try XCTUnwrap(
            automatic.range(of: "previousLoginNotice.forget(whenProvenAt: usage.wornLoginProvenAt)")
        )
        let decision = try XCTUnwrap(automatic.range(of: "performAutoSwitch(outcome, from: call)"))
        XCTAssertLessThan(proof.lowerBound, decision.lowerBound, "a new failure is told as a new case")
    }
}
