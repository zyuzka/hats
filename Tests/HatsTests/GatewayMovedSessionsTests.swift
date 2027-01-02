@testable import Hats
import XCTest

final class GatewayMovedSessionsTests: XCTestCase {
    private let settle: TimeInterval = 30
    private var now = Date(timeIntervalSince1970: 1_788_000_000)

    private func createGateway() -> GatewayRefusal {
        GatewayRefusal(settle: settle, account: "a@x.co", clock: { [unowned self] in now })
    }

    private func isRefused(
        _ gateway: GatewayRefusal,
        _ session: String?,
        _ credential: String,
        path: String = "/v1/messages"
    ) -> Bool {
        gateway.shouldRefuse(path: path, credential: credential, session: session)
    }

    private func change(_ gateway: GatewayRefusal, to account: String, waiting: TimeInterval? = nil) {
        XCTAssertTrue(gateway.hasSwitched(to: account))
        now += waiting ?? settle + 1
    }

    func testASessionThatMovedByItselfIsNotRefused() {
        for waiting in [0, settle + 1] {
            let gateway = createGateway()
            XCTAssertFalse(isRefused(gateway, "S1", "a1"))
            change(gateway, to: "b@x.co", waiting: waiting)

            XCTAssertFalse(isRefused(gateway, "S1", "b1"), "it already carries the new login")
            now += settle + 1
            XCTAssertFalse(isRefused(gateway, "S1", "b1"), "nor later with the same login")
            XCTAssertEqual(gateway.refusals, 0)
            XCTAssertEqual(gateway.snapshot().sessionsMoved, 1)
        }
    }

    func testASessionThatStillCarriesTheOldLoginIsRefusedOnce() {
        let gateway = createGateway()
        XCTAssertFalse(isRefused(gateway, "S1", "a1"))
        change(gateway, to: "b@x.co", waiting: 1)

        XCTAssertFalse(isRefused(gateway, "S1", "a1"), "the pause is not over")
        now += settle
        XCTAssertTrue(isRefused(gateway, "S1", "a1"))
        XCTAssertFalse(isRefused(gateway, "S1", "a1"), "once for a switch")
    }

    func testAnotherSessionWithALoginKnownToBeNewIsNotRefused() {
        let gateway = createGateway()
        XCTAssertFalse(isRefused(gateway, "S1", "a1"))
        change(gateway, to: "b@x.co")
        XCTAssertFalse(isRefused(gateway, "S1", "b1"))

        XCTAssertFalse(isRefused(gateway, "S2", "b1"), "S2 is new to the gateway, its login is not")
        XCTAssertFalse(isRefused(gateway, nil, "b1"))
        XCTAssertTrue(isRefused(gateway, "S3", "a1"), "and this one is known to be old")
    }

    func testALoginOfTheOldAccountSeenInAnotherSessionIsStillOld() {
        let gateway = createGateway()
        XCTAssertFalse(isRefused(gateway, "S1", "a1"))
        XCTAssertFalse(isRefused(gateway, "S2", "a2"))
        change(gateway, to: "b@x.co")

        XCTAssertTrue(isRefused(gateway, "S1", "a2"), "the login changed, the account did not")
    }

    func testThereAndBackWithoutARefusal() {
        let gateway = createGateway()
        XCTAssertFalse(isRefused(gateway, "S1", "a1"))
        XCTAssertFalse(isRefused(gateway, "S2", "a1"))
        change(gateway, to: "b@x.co")
        XCTAssertFalse(isRefused(gateway, "S1", "b1"))
        change(gateway, to: "a@x.co")

        XCTAssertFalse(isRefused(gateway, "S1", "a1"), "the first login is the right one again")
        XCTAssertFalse(isRefused(gateway, "S2", "a1"), "S2 was silent the whole time")
        XCTAssertTrue(isRefused(gateway, "S3", "b1"), "and the login of the hat taken off is old now")
        XCTAssertEqual(gateway.refusals, 1)
    }

    func testAnUnknownLoginOfAnUnknownSessionIsRefusedOnceAsBefore() {
        let gateway = createGateway()
        change(gateway, to: "b@x.co")

        XCTAssertTrue(isRefused(gateway, "S1", "x1"))
        XCTAssertFalse(isRefused(gateway, "S1", "b1"))
        XCTAssertFalse(isRefused(gateway, "S2", "b1"), "the login that came after the refusal is the new one")
    }

    func testALoginThatCameJustBeforeTheSwitchWasNoticedIsTheNewOne() {
        for (early, isOld) in [(1.0, false), (SeenCredentials.noticedWithin + 1, true)] {
            for hasSwitchedBefore in [false, true] {
                let gateway = createGateway()
                if hasSwitchedBefore {
                    change(gateway, to: "c@x.co")
                    change(gateway, to: "a@x.co")
                    XCTAssertTrue(isRefused(gateway, "S1", "a0"))
                }
                XCTAssertFalse(isRefused(gateway, "S1", "a1"))
                now += 60
                XCTAssertFalse(isRefused(gateway, "S1", "b1"))
                now += early
                change(gateway, to: "b@x.co")

                XCTAssertEqual(isRefused(gateway, "S1", "b1"), isOld, "\(early) s, before: \(hasSwitchedBefore)")
                XCTAssertTrue(isRefused(gateway, "S2", "a1"))
            }
        }
    }

    func testRequestsWithoutASessionTeachNothingAboutTheLogin() {
        let gateway = createGateway()
        XCTAssertFalse(isRefused(gateway, nil, "a1"))
        change(gateway, to: "b@x.co")

        XCTAssertTrue(isRefused(gateway, nil, "a2"), "it may be another session of the old account")
        XCTAssertTrue(isRefused(gateway, "S1", "a2"))
    }

    func testAMoveIsSeenOnAPathThatIsNeverRefused() {
        let gateway = createGateway()
        XCTAssertFalse(isRefused(gateway, "S1", "a1"))
        change(gateway, to: "b@x.co")

        XCTAssertFalse(isRefused(gateway, "S1", "b1", path: "/v1/messages/count_tokens"))
        XCTAssertFalse(isRefused(gateway, "S3", "b1"), "the count already showed that this login is new")
        XCTAssertFalse(isRefused(gateway, "S2", "a1", path: "/v1/messages/count_tokens"))
        XCTAssertTrue(isRefused(gateway, "S2", "a1"))
    }

    func testTheMemoryIsBounded() {
        var values = RecentValues(limit: 2)
        values["a"] = "1"
        values["b"] = "1"
        values["a"] = "2"
        values["c"] = "1"

        XCTAssertEqual(values["a"], "2", "the one written last stays")
        XCTAssertNil(values["b"])
        XCTAssertEqual(values["c"], "1")
    }
}
