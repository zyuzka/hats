import XCTest
@testable import Hats

final class CodexOrganizationPollTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let policy = AutoSwitchPolicy(isOn: true)

    private func hat(_ id: String, in organization: String?) -> Account {
        var hat = Account(id: id, email: "\(id)@example.com", name: id.uppercased(), tool: .codex)
        hat.hasStoredCredentials = true
        hat.codexOwner = CodexOwner(userID: "user-\(id)", accountID: organization ?? "")

        return hat
    }

    private func rows(_ hats: [(id: String, organization: String?, percent: Int?)]) -> [HatRowState] {
        var book = CodexUsageBook()
        for hat in hats {
            guard let percent = hat.percent else { continue }
            let window = CodexUsageWindow(minutes: 300, percent: percent, resetsAt: now.addingTimeInterval(3600))
            let reading = CodexUsageReading(windows: [window], plan: nil)
            book.note(CodexUsageSighting(reading: reading, at: now, source: .wham), for: hat.id)
        }

        return ClaudeDoors.codexRows(hats.map { hat($0.id, in: $0.organization) }, worn: "a", usage: book, now: now)
    }

    private func outcome(_ rows: [HatRowState], _ allowed: CodexAllowedPairs = CodexAllowedPairs()) -> AutoSwitchOutcome {
        outcome(rows, in: .inside(allowed))
    }

    private func outcome(_ rows: [HatRowState], in scope: CodexSwitchScope) -> AutoSwitchOutcome {
        CodexAutoSwitch.outcome(
            policy: policy,
            rows: rows,
            keychain: .answering,
            handWorn: nil,
            allowed: scope,
            at: now
        )
    }

    private func allowing(_ one: (String, String), _ other: (String, String)) -> CodexAllowedPairs {
        .every(among: [one, other].map { CodexMember(hat: $0.0, organization: $0.1) })
    }

    private func strandedBy(_ rows: [HatRowState]) -> AutoSwitchDeadEnd.StrandedBy? {
        guard case .nowhereToGo(.atALimit(.session, let by)) = outcome(rows).decision else { return nil }

        return by
    }

    func testThePollGoesToAHatOfTheSameOrganization() {
        XCTAssertEqual(outcome(rows([("a", "one", 95), ("b", "one", 5)])).wearsHat, "b")
    }

    func testThePollPassesOverAHatOfAnotherOrganization() {
        let shown = rows([("a", "one", 95), ("b", "two", 5), ("c", "one", 5)])

        XCTAssertEqual(outcome(shown).wearsHat, "c")
        XCTAssertEqual(
            CodexAutoSwitch.nextHat(policy: policy, rows: shown, keychain: .answering, allowed: .inside(.init()), at: now),
            "c",
            "the menu agrees"
        )
    }

    func testWithTheGatewayOffThePollGoesToAnyHatAsBeforeAndEveryDoorAgrees() {
        let shown = rows([("a", "one", 95), ("b", "two", 5), ("c", "one", 5)])
        for (isOn, chosen) in [(false, "b"), (true, "c")] {
            let scope = CodexSwitchScope.of(isGatewayOn: isOn, pairs: .init())
            var snapshot = HatsSnapshot()
            snapshot.codexRows = shown
            snapshot.settings.codexAutoSwitch = policy
            snapshot.codexSwitchScope = scope
            let world = CodexAutoSwitch.world(of: shown, keychain: .answering, allowed: scope, at: now)

            XCTAssertEqual(outcome(shown, in: scope).wearsHat, chosen, "the choice, on: \(isOn)")
            XCTAssertEqual(world.notAllowed, isOn ? ["b"] : [], "the hold, on: \(isOn)")
            XCTAssertEqual(
                CodexAutoSwitch.nextHat(policy: policy, rows: shown, keychain: .answering, allowed: scope, at: now),
                chosen,
                "the menu, on: \(isOn)"
            )
        }
    }

    func testThePollStaysWhenOnlyAHatOfAnotherOrganizationHasRoomAndNamesIt() throws {
        let shown = rows([("a", "one", 95), ("b", "two", 5), ("c", "one", 97)])

        XCTAssertNil(outcome(shown).wearsHat)
        let by = try XCTUnwrap(strandedBy(shown))
        XCTAssertEqual(by, .othersAreOfAnotherOrganization([.init(id: "b", title: "B", isKnownToHaveRoom: true)]))
        XCTAssertEqual(by.journalReason, "othersAreOfAnotherOrganization")
        let warning = try XCTUnwrap(CodexAutoSwitch.warning(for: outcome(shown), rows: shown, holding: nil))
        let text = warning.text(hat: "A", now: now)
        XCTAssertEqual(text.0, "Hats did not switch the Codex hat")
        XCTAssertEqual(text.1, "A reached its 5-hour limit. B has room. Its account is of another organization, so "
            + "Hats does not switch to it by itself. To switch, click B in the Hats menu.")
    }

    func testTheSameHatWithRoomIsAnnouncedOnce() throws {
        let known = rows([("a", "one", 95), ("b", "two", 5)])
        let unread = rows([("a", "one", 95), ("b", "two", nil)])
        let first = try XCTUnwrap(CodexAutoSwitch.warning(for: outcome(known), rows: known, holding: nil))
        let second = try XCTUnwrap(CodexAutoSwitch.warning(for: outcome(unread), rows: unread, holding: nil))

        let told = AutoSwitchWarningChange.of(first, held: nil, announced: nil, notifies: true)
        let again = AutoSwitchWarningChange.of(second, held: first, announced: told.remembers, notifies: true)

        XCTAssertTrue(told.announces)
        XCTAssertFalse(again.announces)
    }

    func testThePollAndTheLimitTellAboutTheSameHatOnceInTenMinutes() {
        let b = HatOfAnotherOrganization(id: "b", title: "B", isKnownToHaveRoom: true)
        let d = HatOfAnotherOrganization(id: "d", title: "D", isKnownToHaveRoom: true)
        var notices = CodexRoomNotices()

        XCTAssertTrue(notices.shouldTell(about: [b], at: now))
        XCTAssertFalse(notices.shouldTell(about: [b, d], at: now.addingTimeInterval(599)))
        XCTAssertTrue(notices.shouldTell(about: [b], at: now.addingTimeInterval(600)))
        XCTAssertTrue(notices.shouldTell(about: [d], at: now.addingTimeInterval(601)), "another hat")
        XCTAssertFalse(notices.shouldTell(about: [b], at: now.addingTimeInterval(700)), "D in between changes nothing for B")
        XCTAssertTrue(notices.shouldTell(about: [b], at: now.addingTimeInterval(1200)))
    }

    func testAnAllowedPairIsPutOnByThePoll() {
        let shown = rows([("a", "one", 95), ("b", "two", 5)])

        XCTAssertEqual(outcome(shown, allowing(("a", "one"), ("b", "two"))).wearsHat, "b")
        XCTAssertEqual(outcome(shown, allowing(("b", "two"), ("a", "one"))).wearsHat, "b", "both ways")
        XCTAssertNil(outcome(shown, allowing(("a", "one"), ("b", "before"))).wearsHat, "the organization changed")
    }

    func testAnUnknownOrganizationIsAnotherOne() {
        XCTAssertNil(outcome(rows([("a", "one", 95), ("b", nil, 5)])).wearsHat)
        XCTAssertNil(outcome(rows([("a", nil, 95), ("b", nil, 5)])).wearsHat)
    }

    func testAHatOfAnotherOrganizationThatIsSpentIsNotSaidToHaveRoom() {
        let by = strandedBy(rows([("a", "one", 95), ("b", "two", 100)]))

        XCTAssertEqual(by, .othersAreSpent(freesUpAt: now.addingTimeInterval(3600)))
    }

    func testThePollAndTheGatewaySayTheSameAboutTheRoomOfOneHat() {
        for (session, weekly, hasRoom) in [(97, 5, true), (5, 97, true), (99, 99, true), (5, 100, false), (100, 5, false)] {
            var book = CodexUsageBook()
            for (id, windows) in [("a", [(300, 100)]), ("b", [(300, session), (10_080, weekly)])] {
                let windows = windows.map {
                    CodexUsageWindow(minutes: $0.0, percent: $0.1, resetsAt: now.addingTimeInterval(3600))
                }
                let reading = CodexUsageReading(windows: windows, plan: nil)
                book.note(CodexUsageSighting(reading: reading, at: now, source: .wham), for: id)
            }
            let shown = ClaudeDoors.codexRows([hat("a", in: "one"), hat("b", in: "two")], worn: "a", usage: book, now: now)
            let limit = createLimit(notAllowed: [CodexFixture.ticket("b", CodexFixture.personal)])
            for weeklyThreshold in [95, nil] {
                let poll = CodexAutoSwitch.outcome(
                    policy: AutoSwitchPolicy(isOn: true, weeklyThresholdPercent: weeklyThreshold),
                    rows: shown,
                    keychain: .answering,
                    handWorn: nil,
                    allowed: .inside(.init()),
                    at: now
                )
                guard case .nowhereToGo(.atALimit(_, let by)) = poll.decision else {
                    XCTFail("\(poll.decision)")
                    continue
                }
                let name = "\(session)% and \(weekly)%, the weekly threshold \(weeklyThreshold.map(String.init) ?? "off")"
                XCTAssertEqual(by.hatsOfAnotherOrganization.map(\.id), hasRoom ? ["b"] : [], "the poll: \(name)")
                XCTAssertEqual(limit.findHatsWithRoom(in: shown, at: now).map(\.id), hasRoom ? ["b"] : [], "the gateway: \(name)")
            }
        }
    }

    private func createLimit(
        refusedBy: String = "A",
        worn: String = "A",
        hasMoved: Bool = false,
        passedOver: [HatWithoutLimits] = [],
        notAllowed: [CodexTicket]
    ) -> CodexLimitReached {
        CodexLimitReached(
            refusedBy: refusedBy,
            worn: worn,
            hasMoved: hasMoved,
            passedOver: passedOver,
            notAllowed: notAllowed
        )
    }

    func testAHatThatIsGoneOrOnVacationIsNotOfferedAtALimit() {
        let hats = ["b", "d"].map { CodexFixture.ticket($0, CodexFixture.personal) }
        let limit = createLimit(notAllowed: hats)
        let say = { [self] (shown: [HatRowState]) -> String in
            let limit = limit.withoutGoneHats(in: shown)
            return HatsCopy.getCodexLimit(limit, withRoom: limit.findHatsWithRoom(in: shown, at: now)).1
        }

        XCTAssertTrue(say(rows([("a", "one", 100), ("b", "two", 5), ("d", "two", nil)])).contains("click b"))
        XCTAssertFalse(say(rows([("a", "one", 100), ("d", "two", 5)])).contains("b has room"))
        XCTAssertEqual(say(rows([("a", "one", 100)])), HatsCopy.codexAllAtLimit, "no hat is left to name")
        var resting = hat("b", in: "two")
        resting.vacationSince = now
        XCTAssertEqual(say(ClaudeDoors.codexRows([hat("a", in: "one"), resting], worn: "a", now: now)), HatsCopy.codexAllAtLimit)
    }

    func testAHatWithoutLimitsThatIsGoneIsNotNamedAtALimit() {
        let limit = createLimit(passedOver: [HatWithoutLimits(id: "b", title: "B")], notAllowed: [])
        let say = { (shown: [HatRowState]) in HatsCopy.getCodexLimit(limit.withoutGoneHats(in: shown), withRoom: []).1 }

        XCTAssertNotEqual(say(rows([("a", "one", 100), ("b", "one", nil)])), HatsCopy.codexAllAtLimit)
        XCTAssertEqual(say(rows([("a", "one", 100)])), HatsCopy.codexAllAtLimit)
    }

    func testTheBannerOfAHatThatIsGoneIsNotShown() {
        let shown = rows([("a", "one", 95), ("b", "two", 5)])
        var snapshot = HatsSnapshot()
        snapshot.settings.codexAutoSwitch.isOn = true
        snapshot.codexRows = shown
        snapshot.codexAutoSwitchWarning = CodexAutoSwitch.warning(for: outcome(shown), rows: shown, holding: nil)
        XCTAssertTrue(snapshot.deadEndBanner(on: .codex, now: now)?.line.contains("click B") == true)

        snapshot.codexRows = [shown[0]]

        XCTAssertNil(snapshot.deadEndBanner(on: .codex, now: now))
    }

    func testTheLimitNamesTheHatWithRoomAndNeverSaysThatItRefused() {
        let b = CodexFixture.ticket("b", CodexFixture.personal)
        let limit = createLimit(notAllowed: [b])
        let say = { [self] (percent: Int?) -> (String, String) in
            let shown = rows([("a", "one", 100), ("b", "two", percent)])
            return HatsCopy.getCodexLimit(limit, withRoom: limit.findHatsWithRoom(in: shown, at: now))
        }

        XCTAssertEqual(say(5).0, "Hats did not switch the Codex hat")
        XCTAssertEqual(say(5).1, "Codex was told about the limit of A. b has room. Its account is of another "
            + "organization, so Hats does not switch to it by itself. To switch, click b in the Hats menu.")
        XCTAssertTrue(say(nil).1.contains("b may have room, but Hats has no recent number for it."), say(nil).1)
        XCTAssertEqual(say(100).0, "No other Codex hat has room")
        XCTAssertTrue(say(100).1.hasSuffix("Hats did not try b: another organization, and no room by the last usage numbers."))
    }
}
