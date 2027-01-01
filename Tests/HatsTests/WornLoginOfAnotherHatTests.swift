import XCTest
@testable import Hats

final class WornLoginOfAnotherHatTests: XCTestCase {
    private let trouble = UsageTrouble.wornLoginIsAnothers("b@example.com", isAHat: true)

    private func says(_ id: String) -> ProfileFetch {
        .identity(TokenIdentity(
            email: "\(id)@example.com",
            accountUUID: "number-\(id)",
            organizationUUID: nil,
            organizationName: nil
        ))
    }

    private func createTornRig() -> PollRig {
        let rig = PollRig(["a", "b"])
        for index in rig.accounts.indices {
            let id = rig.accounts[index].id
            rig.accounts[index].identity = CLIIdentity(
                oauthAccount: ["accountUuid": .string("number-\(id)")],
                userID: id
            )
            rig.answers["token-\(id)"] = rig.used(10)
            rig.slots.profiles["token-\(id)"] = says(id)
        }
        rig.store("token-b", of: "a")

        return rig
    }

    private func createRow(isWearing: Bool, usage: UsageReading?) -> HatRowState {
        HatRowState(
            hat: Account(id: "a", email: "a@example.com", browser: nil),
            isWearing: isWearing,
            usage: usage,
            usageTrouble: trouble,
            week: WeekSighting(window: UsageWindow(used: 40, limit: 100, resetsAt: nil), isConfirmed: false)
        )
    }

    private func getTexts(_ row: HatRowState, _ display: UsageDisplay) -> [String] {
        RowDetail.lines(of: row, display: display, handover: nil).compactMap {
            guard case .text(let text, _) = $0 else { return nil }

            return text
        }
    }

    func testTheLineGoesWhenTheHatHasItsOwnLoginBack() {
        let rig = createTornRig()
        rig.poll()
        rig.poll()
        XCTAssertEqual(rig.watch.troubles["a"], trouble, "it stands while the login in use is of another")

        rig.store("token-a", of: "a")
        rig.poll()

        XCTAssertNil(rig.watch.troubles["a"])
    }

    func testTheLineStandsAlsoWhenTheUsageIsNotAnswered() {
        let rig = createTornRig()
        rig.answers["token-b"] = .errored(500)

        rig.poll()

        XCTAssertEqual(rig.watch.troubles["a"], trouble)
        XCTAssertEqual(rig.watch.troubles["b"], .fetchFailed("http 500"))
    }

    func testALoginThatWasNotReadIsNotCalledTheLoginOfAnother() {
        let rig = createTornRig()
        rig.poll()
        rig.slots.silentReads = [FakeSlots.live]

        rig.poll()

        XCTAssertEqual(rig.watch.troubles["a"], .credentialUnanswered)
    }

    func testTheHatStaysReadyAndKeepsItsPlaceInTheAutomaticSwitch() {
        let rig = createTornRig()
        rig.answers["token-b"] = rig.used(20)

        rig.poll()

        XCTAssertEqual(rig.watch.readings["a"]?.session?.percent, 20)
        XCTAssertEqual(rig.snapshot().rows.first?.isSwitchable, true, "a click on it puts its own login back")
        XCTAssertFalse(rig.watch.hatsWithoutALoginOfTheirOwn.contains("a"))
        XCTAssertTrue(rig.watch.hatsWithAnothersLogin.contains("a"), "its week is not saved for the hat")
    }

    func testTheRowShowsTheLineBesideTheNumberAndTheWeekOfTheHat() {
        let reading = UsageReading(session: UsageWindow(used: 40, limit: 100, resetsAt: nil), weekly: nil)
        for display in UsageDisplay.allCases {
            for usage in [reading, nil] {
                let row = createRow(isWearing: true, usage: usage)
                let texts = getTexts(row, display)

                XCTAssertEqual(texts.filter { $0 == trouble.onTheRow }.count, 1, "\(display): \(texts)")
                XCTAssertFalse(texts.contains { $0.contains("check failed") }, "\(display): \(texts)")
                XCTAssertNotNil(row.weekSighting, "the earlier week is of this hat")
            }
        }
        XCTAssertTrue(trouble.onTheRow.contains("b@example.com"))
    }

    func testAHatThatWasTakenOffDoesNotShowTheLineOfTheLoginInUse() {
        XCTAssertNil(createRow(isWearing: false, usage: nil).usageTrouble)
    }
}
