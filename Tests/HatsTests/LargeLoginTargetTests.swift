import XCTest
@testable import Hats

final class LargeLoginTargetTests: XCTestCase {
    private let size = LiveLoginTooLarge(loginBytes: 4200, commandBytes: 4300)

    private func createRig(_ ids: [String] = ["a", "b", "c"], worn percent: Int = 95) -> PollRig {
        let rig = PollRig(ids)
        for id in ids { rig.answers["token-\(id)"] = rig.used(5) }
        rig.answers["token-a"] = rig.used(percent)

        return rig
    }

    private func storeALargeLogin(of id: String, in rig: PollRig, token: String? = nil) {
        rig.slots.contents[Slot.parked(id)] = credential(
            access: token ?? "token-\(id)",
            expiresAt: nil,
            refresh: String(repeating: "L", count: 4100)
        )
    }

    private func row(_ id: String, in rig: PollRig) throws -> HatRowState {
        try XCTUnwrap(rig.snapshot().rows.first { $0.id == id })
    }

    private func detail(_ row: HatRowState) -> String {
        RowDetail.lines(of: row, display: .percent, handover: nil).map {
            guard case .text(let text, _) = $0 else { return "" }

            return text
        }.joined(separator: "\n")
    }

    func testAHatWhoseLoginDoesNotFitIsPassedOverUntilItFits() throws {
        let rig = createRig()
        rig.poll()
        XCTAssertEqual(rig.outcome().wearsHat, "b")

        storeALargeLogin(of: "b", in: rig)
        rig.poll()

        XCTAssertEqual(rig.outcome().wearsHat, "c")
        XCTAssertEqual(rig.snapshot().nextInLine, "c")
        XCTAssertEqual(rig.lines.filter { $0.operation == "usage.loginTooLarge" }.map { $0.details["hat"] }, ["b"])
        let large = try row("b", in: rig)
        XCTAssertTrue(large.isSwitchable, "a person can still try")
        XCTAssertTrue(detail(large).contains("its login is too large to put on"), detail(large))
        XCTAssertFalse(detail(try row("c", in: rig)).contains("too large"))

        rig.poll()
        XCTAssertEqual(rig.lines.filter { $0.operation == "usage.loginTooLarge" }.count, 1, "the journal is told once")

        rig.store("token-b", of: "b")
        rig.poll()

        XCTAssertEqual(rig.outcome().wearsHat, "b", "the same token in a login that fits")
        XCTAssertFalse(detail(try row("b", in: rig)).contains("too large"))
    }

    func testASwitchWithoutReadingsPassesItOverToo() {
        for isLarge in [false, true] {
            let rig = createRig(worn: 85)
            if isLarge { storeALargeLogin(of: "b", in: rig) }
            rig.poll()
            rig.answers["token-a"] = .unreachable
            for _ in 1...2 { rig.poll() }

            guard case .fireBlind(let id, _) = rig.outcome().decision else {
                return XCTFail("\(rig.outcome().decision)")
            }
            XCTAssertEqual(id, isLarge ? "c" : "b")
        }
    }

    func testASwitchAfterTheEndOfALoginPassesItOverToo() {
        let rig = createRig()
        storeALargeLogin(of: "b", in: rig)
        rig.poll()
        let world = AutoSwitchWorld.of(snapshot: rig.snapshot(), watch: rig.watch, from: .aPollLanded)
            .after(EndedLogin(hat: "a", title: "a", configuration: nil))

        XCTAssertEqual(AutoSwitchEngine.outcome(policy: rig.policy, world: world, now: rig.now).wearsHat, "c")
    }

    func testWithNoOtherHatThePluginHearsThereIsNoneAndTheMenuSaysWhy() throws {
        let rig = createRig(["a", "b"])
        storeALargeLogin(of: "b", in: rig)
        rig.poll()

        var snapshot = rig.snapshot()
        XCTAssertNil(snapshot.nextInLine)
        XCTAssertFalse(HatUsageRecord.create(from: snapshot, watch: rig.watch, stages: []).hasAHatToSwitchTo)
        guard case .nowhereToGo(.atALimit(let limit, let by)) = rig.outcome().decision else {
            return XCTFail("\(rig.outcome().decision)")
        }
        snapshot.autoSwitchWarning = .nowhereToGoAtALimit(limit, by)
        let banner = try XCTUnwrap(snapshot.deadEndBanner(now: rig.now))
        XCTAssertTrue(banner.line.contains("has room but its login is too large to put on"), banner.line)
        XCTAssertNil(banner.signInTo, "a sign-in button does not promise a smaller login")
    }

    func testAKeychainThatDoesNotAnswerKeepsWhatWasMeasured() {
        let rig = createRig()
        storeALargeLogin(of: "b", in: rig)
        rig.poll()
        rig.slots.readFailures = [Slot.parked("b")]
        rig.poll()

        XCTAssertNotNil(rig.watch.largeLogins.findSize(of: "b"))
    }

    func testARefusedSwitchPassesTheHatOverUntilItsLoginChanges() {
        let rig = createRig()
        rig.poll()
        let refusal = HatLoginTooLarge(hat: "b", size: size)

        XCTAssertEqual(rig.watch.setRefusal(of: "b", after: refusal), .marked, "a poll follows, and the next hat")
        XCTAssertEqual(rig.outcome().wearsHat, "c")
        rig.poll()
        XCTAssertEqual(rig.outcome().wearsHat, "c", "the stored login fits, yet the one put on did not")
        XCTAssertEqual(rig.watch.setRefusal(of: "b", after: refusal), .markedAgain)

        rig.store("new-b", of: "b")
        rig.answers["new-b"] = rig.used(5)
        rig.poll()
        XCTAssertEqual(rig.outcome().wearsHat, "b")
    }

    func testARefusedLoginThatShrinksUnderTheSameTokenIsATargetAgain() {
        let rig = createRig()
        storeALargeLogin(of: "b", in: rig)
        rig.poll()
        XCTAssertEqual(rig.watch.setRefusal(of: "b", after: HatLoginTooLarge(hat: "b", size: size)), .markedAgain)
        rig.poll()
        XCTAssertEqual(rig.outcome().wearsHat, "c")

        rig.store("token-b", of: "b")
        rig.poll()

        XCTAssertEqual(rig.outcome().wearsHat, "b")
        XCTAssertEqual(rig.snapshot().nextInLine, "b")
    }

    func testALoginRenewedInAPollIsMeasuredInThatPoll() {
        for grows in [true, false] {
            let rig = createRig()
            let (small, large) = ("refresh-new", String(repeating: "L", count: 4100))
            rig.slots.contents[Slot.parked("b")] = credential(
                access: "old-b",
                expiresAt: milliseconds(rig.now.addingTimeInterval(-60)),
                refresh: grows ? "refresh-b" : large
            )
            rig.slots.answer = .renewed(RenewedLogin(
                accessToken: "new-b",
                refreshToken: grows ? large : small,
                expiresAt: rig.now.addingTimeInterval(8 * 3600),
                refreshExpiresAt: nil,
                scopes: [],
                account: nil
            ))
            rig.answers["new-b"] = rig.used(5)

            rig.poll()

            XCTAssertEqual(rig.slots.renewals.count, 1)
            XCTAssertNotNil(rig.watch.readings["b"], "the renewed login was stored and answered")
            XCTAssertEqual(rig.outcome().wearsHat, grows ? "c" : "b")
            XCTAssertEqual(rig.snapshot().nextInLine, grows ? "c" : "b")

            XCTAssertNotEqual(
                rig.watch.setRefusal(of: "b", after: HatLoginTooLarge(hat: "b", size: size)),
                .notMarked
            )
            rig.poll()
            XCTAssertEqual(rig.outcome().wearsHat, "c", "the refusal holds for the login that was stored")
        }
    }

    func testTheWornHatIsNotMarked() throws {
        let rig = createRig()
        storeALargeLogin(of: "b", in: rig)
        rig.poll()
        rig.putOn("b")
        rig.poll()

        XCTAssertNil(try row("b", in: rig).largeLogin)
        XCTAssertNil(rig.watch.largeLogins.findSize(of: "b"))
    }

    func testTheMenuIsToldTheSizes() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/Hats/AppDelegate+Redraw.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(source.contains("largeLogin: usage.largeLogins.findSize(of: hat.id),"))
    }
}
