import XCTest
@testable import Hats

final class SessionSettingsRenewalTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let slot = Slot.parked("personal")
    private let hats: AutoSwitchWatch.Hats = [("personal", false)]

    private func createSlots(first: String = "r-8", second: String = "r-9") -> FakeSlots {
        let slots = FakeSlots([
            slot: credential(expiresAt: milliseconds(now.addingTimeInterval(-60))),
            "first": credential(expiresAt: nil, refresh: first),
            "second": credential(expiresAt: nil, refresh: second),
        ])
        slots.sessionSlots = { ["first", "second"] }
        slots.answer = .renewed(RenewedLogin(
            accessToken: "a-2",
            refreshToken: "r-2",
            expiresAt: now.addingTimeInterval(28800),
            refreshExpiresAt: nil,
            scopes: [],
            account: nil
        ))

        return slots
    }

    private func getBatch(_ slots: FakeSlots) -> AutoSwitchWatch.Batch {
        AutoSwitchWatch.fetched(hats, world: slots.world(now: now, liveSlot: nil))
    }

    func testALoginAnySessionUsesIsNotRenewed() {
        for slots in [createSlots(first: "r-1"), createSlots(second: "r-1")] {
            let batch = getBatch(slots)

            XCTAssertTrue(slots.renewals.isEmpty, "the token is not spent")
            XCTAssertTrue(slots.writes.isEmpty)
            XCTAssertEqual(slots.logged.map(\.operation), ["renew.notAttempted"])
            XCTAssertEqual(
                batch.troubles["personal"],
                .renewalSkipped("the hat is worn, so the CLI renews this login itself")
            )
        }
    }

    func testALoginNoSessionUsesIsRenewedWhenTheyDisagree() {
        let slots = createSlots()

        XCTAssertNotNil(getBatch(slots).readings["personal"])
        XCTAssertEqual(slots.renewals.map(\.refreshToken), ["r-1"])
        XCTAssertEqual(slots.logged.map(\.operation), ["renew.done"])
    }

    func testAnItemOfOneSessionThatCannotBeReadStopsTheRenewal() {
        let locked = createSlots()
        locked.readFailures = ["second"]
        let silent = createSlots()
        silent.silentReads = ["second"]

        XCTAssertEqual(getBatch(locked).troubles["personal"], .renewalSkipped("the worn login could not be checked"))
        XCTAssertEqual(getBatch(silent).troubles["personal"], .credentialUnanswered)
        XCTAssertTrue(locked.renewals.isEmpty)
        XCTAssertTrue(silent.renewals.isEmpty)
    }

    func testOneAnswerOfSeveralItemsOutranksTheOthers() {
        let rows: [(first: String, second: String, expected: AutoSwitchWatch.LiveSlotStanding)] = [
            ("silent", "carries", .carriesIt),
            ("carries", "silent", .carriesIt),
            ("locked", "carries", .carriesIt),
            ("carries", "locked", .carriesIt),
            ("silent", "locked", .cannotBeRead),
            ("locked", "silent", .cannotBeRead),
            ("silent", "free", .silent),
            ("free", "free", .doesNotCarryIt),
        ]
        for row in rows {
            let slots = FakeSlots([
                "carries": credential(expiresAt: nil, refresh: "r-1"),
                "free": credential(expiresAt: nil, refresh: "r-9"),
            ])
            slots.silentReads = ["silent"]
            slots.readFailures = ["locked"]
            slots.sessionSlots = { [row.first, row.second] }

            XCTAssertEqual(
                AutoSwitchWatch.standingOfTheLiveSlot("r-1", world: slots.world(now: now)),
                row.expected,
                "\(row.first) + \(row.second)"
            )
        }
    }

    func testWithoutTheListOfSessionsNothingIsSpentAndTheNextPollAsksAgain() {
        let slots = createSlots()
        slots.sessionSlots = { nil }

        let batch = getBatch(slots)

        XCTAssertTrue(slots.renewals.isEmpty)
        XCTAssertEqual(slots.logged.map(\.operation), ["renew.notAttempted"])
        XCTAssertEqual(batch.troubles["personal"], .sessionsUnread)
        XCTAssertEqual(UsageTrouble.sessionsUnread.keepsAnEarlierReading, true)
        XCTAssertEqual(UsageTrouble.sessionsUnread.provesADeadLogin, false)
        var backoff = RenewalBackoff()
        for _ in 1...3 {
            AutoSwitchWatch.noteOutcomes(
                into: &backoff,
                batch: batch,
                every: 300,
                at: now
            )
        }
        XCTAssertTrue(backoff.allows("personal", at: now), "nothing was asked of the server, so no poll is skipped")

        slots.sessionSlots = { ["first", "second"] }
        XCTAssertNotNil(getBatch(slots).readings["personal"])
    }

    func testAListLostAfterTheTokenWasSpentDoesNotLoseTheNewLogin() throws {
        let slots = createSlots()
        slots.sessionSlots = { [unowned slots] in slots.renewals.isEmpty ? ["first", "second"] : nil }

        XCTAssertNotNil(getBatch(slots).readings["personal"])

        XCTAssertEqual(CredentialPayload(raw: try XCTUnwrap(slots.contents[slot])).accessToken, "a-2")
        XCTAssertEqual(slots.logged.map(\.operation), ["renew.storedUnchecked", "renew.done"])
    }

    func testASessionThatTookTheLoginDuringTheRenewalStopsTheWrite() {
        let slots = createSlots()
        slots.movesTo["second"] = credential(expiresAt: nil, refresh: "r-1")

        let batch = getBatch(slots)

        XCTAssertEqual(slots.renewals.count, 1)
        XCTAssertTrue(slots.writes.isEmpty)
        XCTAssertEqual(
            batch.troubles["personal"],
            .renewalFailed("the hat was worn while its login was being renewed")
        )
    }
}
