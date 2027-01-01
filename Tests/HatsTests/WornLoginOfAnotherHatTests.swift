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

    private func createTornRig(_ ids: [String] = ["a", "b"]) -> PollRig {
        let rig = PollRig(ids)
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

    private func createRow(isWearing: Bool) -> HatRowState {
        HatRowState(
            hat: Account(id: "a", email: "a@example.com", browser: nil),
            isWearing: isWearing,
            usage: nil,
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

    func testNoAnswerAboutTheLoginInUseReachesTheWornHat() {
        for (name, answer) in [
            ("above a threshold", createTornRig().used(99)),
            ("with room", createTornRig().used(20)),
            ("refused", .refused(401)),
            ("told to wait", .errored(429)),
            ("failed", .errored(500)),
        ] {
            let rig = createTornRig(["a", "b", "c"])
            rig.answers["token-b"] = answer

            rig.poll()

            XCTAssertNil(rig.watch.readings["a"], name)
            XCTAssertNil(rig.watch.readAt["a"], name)
            XCTAssertEqual(rig.watch.troubles["a"], trouble, name)
            XCTAssertNil(rig.accounts[0].authRefusedAt, name)
            XCTAssertNil(rig.watch.liveCredential, "the gateway asks for no check of it: \(name)")
            XCTAssertEqual(rig.snapshot().rows.first?.click, .wear, "a click puts its own login back: \(name)")
            XCTAssertEqual(rig.outcome(), .hold, name)
            XCTAssertFalse(rig.watch.hatsWithoutALoginOfTheirOwn.contains("a"), name)
        }
    }

    func testAnAnswerToAnotherDoesNotEndTheRefusalOfTheWornHat() {
        let rig = createTornRig()
        let refusedAt = rig.now
        rig.accounts[0].authRefusedAt = refusedAt

        rig.poll()

        XCTAssertEqual(rig.watch.readings["b"]?.session?.percent, 10, "the login in use was answered")
        XCTAssertEqual(rig.accounts[0].authRefusedAt, refusedAt)
        XCTAssertEqual(rig.snapshot().rows.first?.click, .showBlocker)
    }

    func testANumberSeenBeforeTheOwnerWasKnownDoesNotStay() {
        let rig = createTornRig(["a", "b", "c"])
        rig.answers["token-b"] = rig.used(70)
        rig.slots.profiles["token-b"] = .errored(500)
        rig.poll()
        XCTAssertEqual(rig.watch.readings["a"]?.session?.percent, 70, "nobody said whose login it is")

        rig.slots.profiles["token-b"] = says("b")
        rig.poll()

        XCTAssertNil(rig.watch.readings["a"])
        XCTAssertEqual(rig.watch.troubles["a"], trouble)
    }

    func testAWaitOfTheLoginInUseEndsWithItsAnswer() {
        let rig = createTornRig()
        rig.answers["token-b"] = .errored(429)
        rig.poll()
        XCTAssertNotEqual(rig.watch.backoff, RenewalBackoff())

        rig.answers["token-b"] = rig.used(10)
        for _ in 1...3 { rig.poll() }

        XCTAssertEqual(rig.watch.backoff, RenewalBackoff())
    }

    func testAHatPutBackByHandIsKeptOnByItsOwnFirstAnswer() {
        let rig = createTornRig()
        rig.answers["token-b"] = rig.used(20, resets: 3600)
        rig.poll()
        var settings = AppSettings()
        settings.autoSwitch = rig.policy
        let hold = settings.createHold(
            on: rig.accounts[0],
            claude: rig.watch.readings,
            codexRows: [],
            at: rig.now
        )
        rig.store("token-a", of: "a")
        rig.answers["token-a"] = rig.used(95, resets: 4 * 3600)

        rig.poll(after: 1, from: .person)

        let world = AutoSwitchWorld.of(snapshot: rig.snapshot(), watch: rig.watch, from: .aPollLanded)
            .keeping(hold, at: rig.now)
        XCTAssertEqual(rig.watch.readings["a"]?.session?.percent, 95)
        XCTAssertNotNil(world.handWorn, "the choice of the person stays")
        XCTAssertEqual(AutoSwitchEngine.outcome(policy: rig.policy, world: world, now: rig.now), .hold)
        XCTAssertEqual(rig.outcome().wearsHat, "b", "without the choice the switch takes it off")
    }

    func testTheRowShowsTheLineOnceBesideTheWeekOfTheHat() {
        for display in UsageDisplay.allCases {
            let row = createRow(isWearing: true)
            let texts = getTexts(row, display)

            XCTAssertEqual(texts.filter { $0 == trouble.onTheRow }.count, 1, "\(display): \(texts)")
            XCTAssertFalse(texts.contains { $0.contains("check failed") }, "\(display): \(texts)")
            XCTAssertNotNil(row.weekSighting, "the earlier week is of this hat")
        }
        XCTAssertTrue(trouble.onTheRow.contains("b@example.com"))
    }

    func testAHatThatWasTakenOffShowsNothingOfTheLoginInUse() throws {
        let rig = createTornRig(["a", "b", "c"])
        let week = UsageWindow(used: 60, limit: 100, resetsAt: nil)
        rig.answers["token-b"] = .reading(UsageReading(session: week, weekly: week))
        rig.poll()
        XCTAssertEqual(rig.watch.readings["b"]?.weekly, week)

        rig.worn = "c"

        let row = try XCTUnwrap(rig.snapshot().rows.first)
        XCTAssertFalse(row.isWearing)
        XCTAssertNil(row.usage)
        XCTAssertNil(row.usageTrouble)
        XCTAssertNil(WeeklyMemory().findSighting(
            of: "a",
            readings: rig.watch.readings,
            fresh: rig.watch.freshInTheLastPoll
        ))
    }
}
