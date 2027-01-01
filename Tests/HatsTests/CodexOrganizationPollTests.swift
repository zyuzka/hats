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
        CodexAutoSwitch.outcome(
            policy: policy,
            rows: rows,
            keychain: .answering,
            handWorn: nil,
            allowed: allowed,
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
            CodexAutoSwitch.nextHat(policy: policy, rows: shown, keychain: .answering, allowed: CodexAllowedPairs(), at: now),
            "c",
            "the menu agrees"
        )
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
        let by = strandedBy(rows([("a", "one", 95), ("b", "two", 97)]))

        XCTAssertEqual(by, .othersAreSpent(freesUpAt: now.addingTimeInterval(3600)))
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
        let limit = CodexLimitReached(worn: "A", passedOver: [], notAllowed: [b])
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
