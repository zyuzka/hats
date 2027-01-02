import XCTest
@testable import Hats

final class HatWithoutLimitsTests: XCTestCase {
    static let paidBody = Data(#"""
    {"five_hour":null,"seven_day":null,"limits":[],"extra_usage":{"is_enabled":true,"utilization":null}}
    """#.utf8)
    static let paid = UsageFetcher.outcome(status: 200, body: paidBody)

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func createRig(_ answers: [String: UsageFetch], worn: String = "a") -> PollRig {
        let ids = ["e", "a", "b", "c"].filter { answers[$0] != nil }
        let rig = PollRig([worn] + ids.filter { $0 != worn })
        rig.worn = worn
        for id in ids { rig.store("token-\(id)", of: id) }
        rig.policy.order = ids
        for (id, answer) in answers { rig.answers["token-\(id)"] = answer }
        rig.poll()

        return rig
    }

    private func used(_ percent: Int) -> UsageFetch {
        .reading(UsageReading(
            session: UsageWindow(used: percent, limit: 100, resetsAt: now.addingTimeInterval(4 * 3600)),
            weekly: nil
        ))
    }

    private func warning(of rig: PollRig) -> AutoSwitchWarning? {
        let world = AutoSwitchWorld.of(snapshot: rig.snapshot(), watch: rig.watch, from: .aPollLanded)

        return AutoSwitchWarning.of(
            decision: AutoSwitchEngine.outcome(policy: rig.policy, world: world, now: rig.now).decision,
            holding: AutoSwitchEngine.reasonForHolding(policy: rig.policy, world: world, at: rig.now),
            blindness: world.blindness,
            onVacation: world.onVacation,
            stranded: AutoSwitchEngine.strandedWhileBlind(policy: rig.policy, world: world, at: rig.now)
        )
    }

    private func lines(of row: HatRowState?) -> [String] {
        guard let row else { return [] }

        return RowDetail.lines(of: row, display: .percent, handover: nil, now: now).map {
            guard case .text(let text, _) = $0 else { return "bar" }

            return text
        }
    }

    func testOnlyAHatWithoutLimitsIsLeftSoNoHatIsPutOnAndTheMessageNamesIt() throws {
        let rig = createRig(["e": Self.paid, "a": used(95), "b": used(97)])

        XCTAssertNil(rig.outcome().wearsHat)
        let text = try XCTUnwrap(warning(of: rig)).text(hat: "a", now: rig.now).1
        XCTAssertTrue(text.contains("no other hat has room"), text)
        XCTAssertTrue(text.contains("e@example.com has no 5-hour or weekly limit"), text)
        XCTAssertTrue(text.contains("may be charged"), text)
    }

    func testAHatWithoutLimitsAsTheOnlyOtherOneIsNamedToo() throws {
        let rig = createRig(["e": Self.paid, "a": used(95)])

        XCTAssertNil(rig.outcome().wearsHat)
        let text = try XCTUnwrap(warning(of: rig)).text(hat: "a", now: rig.now).1
        XCTAssertTrue(text.contains("e@example.com has no 5-hour or weekly limit"), text)
        XCTAssertFalse(text.contains("no other hat"), text)
        guard case .nowhereToGo(let deadEnd) = rig.outcome().decision else { return XCTFail("expected a dead end") }
        XCTAssertEqual(NowhereToGoLine.of(deadEnd).reason, "othersHaveNoLimits")
    }

    func testAnOrdinaryHatGoesOnBeforeAnEarlierHatWithoutLimits() {
        let rig = createRig(["e": Self.paid, "a": used(95), "c": used(10)])

        XCTAssertEqual(rig.outcome().wearsHat, "c")
    }

    func testAHatWhoseUsageWasNotReadStaysACandidateAfterTheFreeOnes() {
        let alone = createRig(["e": Self.paid, "a": used(95), "c": .unreachable])
        let beside = createRig(["a": used(95), "b": .unreachable, "c": used(10)])

        XCTAssertEqual(alone.outcome().wearsHat, "c")
        XCTAssertEqual(beside.outcome().wearsHat, "c")
    }

    func testAnOldAnswerWithoutLimitsStillKeepsTheHatOff() {
        let rig = createRig(["e": Self.paid, "a": used(95), "b": used(97)])
        rig.answers["token-e"] = .unreachable
        for _ in 1...5 { rig.poll() }

        XCTAssertNil(rig.outcome().wearsHat, "after 25 minutes a low number is unknown, a missing limit is not")
    }

    func testAFailedAnswerDoesNotMakeAHatWithoutLimitsAnUnknownOne() throws {
        let rig = createRig(["e": Self.paid, "a": used(95)])
        rig.slots.readFailures.insert(Slot.parked("e"))
        rig.poll()
        XCTAssertNil(rig.watch.readings["e"], "the number is dropped")
        XCTAssertTrue(rig.snapshot().rows.first { $0.id == "e" }?.isSwitchable == true, "and the hat is not blocked")

        XCTAssertNil(rig.outcome().wearsHat)
        XCTAssertNil(rig.snapshot().findNextInLine(at: rig.now))
        let text = try XCTUnwrap(warning(of: rig)).text(hat: "a", now: rig.now).1
        XCTAssertTrue(text.contains("e@example.com has no 5-hour or weekly limit"), text)
    }

    func testAHatWithoutLimitsWhoseLoginWasRefusedIsStillNamed() throws {
        let rig = createRig(["e": Self.paid, "a": used(95)])
        rig.answers["token-e"] = .refused(401)
        rig.poll()

        XCTAssertNil(rig.outcome().wearsHat)
        let text = try XCTUnwrap(warning(of: rig)).text(hat: "a", now: rig.now).1
        XCTAssertTrue(text.contains("e@example.com has no 5-hour or weekly limit"), text)
    }

    func testOnlyAnAnswerWithWindowsMakesTheHatOrdinaryAgain() {
        let rig = createRig(["e": Self.paid, "a": used(95)])
        rig.answers["token-e"] = .unreadable
        rig.poll()
        XCTAssertNil(rig.outcome().wearsHat)

        rig.answers["token-e"] = used(10)
        rig.poll()
        XCTAssertNil(rig.outcome().wearsHat, "nobody says whose answer it is")

        rig.slots.profiles["token-e"] = .identity(TokenIdentity(
            email: "e@example.com",
            accountUUID: "number-e",
            organizationUUID: nil,
            organizationName: nil
        ))
        rig.poll()

        XCTAssertEqual(rig.outcome().wearsHat, "e")
    }

    func testAHatWithoutLimitsThatNeedsSigningInIsNamedWithoutAnOfferToPutItOn() throws {
        let rig = createRig(["e": Self.paid, "a": used(95)])
        rig.accounts[1].authRefusedAt = rig.now
        XCTAssertEqual(rig.accounts[1].id, "e")

        let text = try XCTUnwrap(warning(of: rig)).text(hat: "a", now: rig.now).1

        XCTAssertTrue(text.contains("e@example.com has no 5-hour or weekly limit"), text)
        XCTAssertTrue(text.contains("It also needs signing in"), text)
        XCTAssertFalse(text.contains("You can put it on yourself."), text)
        XCTAssertFalse(text.contains("no other hat has room"), text)
    }

    func testABlindSwitchDoesNotPutOnAHatWithoutLimitsAndNamesIt() throws {
        for others in [["e": Self.paid], ["e": Self.paid, "b": used(97)]] {
            let rig = createRig(others.merging(["a": used(85)]) { $1 })
            rig.policy.sessionThresholdPercent = 90
            rig.answers["token-a"] = .unreachable
            for _ in 1...3 { rig.poll() }

            XCTAssertNil(rig.outcome().wearsHat)
            let text = try XCTUnwrap(warning(of: rig)).text(hat: "a", now: rig.now).1
            XCTAssertTrue(text.contains("e@example.com has no 5-hour or weekly limit"), text)
        }
    }

    func testABlindSwitchWithNoFreshNumberDoesNotCallTheHatWithoutLimitsSpent() {
        let rig = createRig(["e": Self.paid, "a": used(85), "b": used(10)])
        rig.answers["token-a"] = .unreachable
        rig.answers["token-b"] = .unreachable
        for _ in 1...3 { rig.poll() }

        XCTAssertEqual(rig.outcome().decision, .nowhereToGo(.noFreshReading))
    }

    func testAWornHatWithoutLimitsStaysOnWithoutAWarning() {
        let rig = createRig(["e": Self.paid, "a": used(10)], worn: "e")
        for _ in 1...4 { rig.poll() }

        XCTAssertEqual(rig.outcome().decision, .hold)
        XCTAssertEqual(rig.watch.missed.count, 0)
        XCTAssertNil(warning(of: rig))
    }

    func testTheMenuSaysThatAClaudeHatHasNoLimits() {
        let rig = createRig(["e": Self.paid, "a": used(10)])

        let shown = lines(of: rig.snapshot().rows.first { $0.id == "e" })

        XCTAssertEqual(shown, ["no 5-hour or weekly limit — this account may be charged for what it uses"])
    }

    func testAnAnswerThatDoesNotProveItHasNoLimitsStaysUnreadable() {
        let doubtful = [
            #"{}"#,
            #"{"five_hour":null,"seven_day":null}"#,
            #"{"five_hour":null,"extra_usage":{"is_enabled":true}}"#,
            #"{"five_hour":null,"seven_day":null,"extra_usage":{"is_enabled":false}}"#,
            #"{"five_hour":{"utilization":"9"},"seven_day":null,"extra_usage":{"is_enabled":true}}"#,
            #"{"five_hour":null,"seven_day":null,"limits":[{"kind":"session"}],"extra_usage":{"is_enabled":true}}"#,
            #"{"five_hour":null,"seven_day":null,"seven_day_opus":{"utilization":3},"extra_usage":{"is_enabled":true}}"#,
        ]
        for body in doubtful {
            XCTAssertEqual(UsageFetcher.outcome(status: 200, body: Data(body.utf8)), .unreadable, body)
        }
        let rig = createRig(["a": used(10), "b": .unreadable])

        XCTAssertEqual(lines(of: rig.snapshot().rows.first { $0.id == "b" }), ["limits unknown — unreadable"])
    }

    func testTheWeekSeenBeforeIsNotShownForAHatWithoutLimits() {
        let earlier = WeekSighting(window: UsageWindow(used: 40, limit: 100, resetsAt: nil), isConfirmed: false)
        let row = HatRowState(
            hat: Account(id: "e", email: "e@example.com", browser: nil),
            isWearing: false,
            usage: Self.paid.reading,
            usageTrouble: nil,
            week: earlier
        )

        XCTAssertNil(row.week)
        XCTAssertNil(row.weekSighting)
    }

    func testAWarningThatNamesAHatWithoutLimitsGoesAwayWithTheHat() throws {
        let rig = createRig(["e": Self.paid, "a": used(95)])
        let said = try XCTUnwrap(warning(of: rig))
        var snapshot = rig.snapshot()

        XCTAssertTrue(snapshot.hasOnlyHatsThatAreStillHere(said))
        snapshot.rows.removeAll { $0.id == "e" }
        XCTAssertFalse(snapshot.hasOnlyHatsThatAreStillHere(said))
    }

    func testAfterTheEndOfTheWornLoginTheMessageNamesTheHatWithoutLimits() {
        let rig = createRig(["e": Self.paid, "a": used(10), "b": used(97)])
        let login = EndedLogin(hat: "a", title: "A")
        let world = AutoSwitchWorld.of(snapshot: rig.snapshot(), watch: rig.watch, from: .aPollLanded).after(login)

        let decision = AutoSwitchEngine.outcome(policy: rig.policy, world: world, now: rig.now).decision

        guard case .nowhereToGo(let deadEnd) = decision, case .loginEnded(_, let by) = deadEnd else {
            return XCTFail("\(decision)")
        }
        XCTAssertEqual(by.hatsWithoutLimits.map(\.id), ["e"])
        XCTAssertEqual(deadEnd.journalReason, "othersAreSpent,othersHaveNoLimits")
    }

    func testAHatToSignInToIsStillOfferedBesideAHatWithoutLimits() throws {
        let rig = createRig(["e": Self.paid, "a": used(95), "b": used(10)])
        rig.accounts[2].authRefusedAt = rig.now
        XCTAssertEqual(rig.accounts[2].id, "b")
        var snapshot = rig.snapshot()
        snapshot.autoSwitchWarning = warning(of: rig)

        let banner = try XCTUnwrap(snapshot.deadEndBanner(now: rig.now))

        XCTAssertEqual(banner.signInTo?.id, "b")
        XCTAssertTrue(banner.line.contains("b@example.com has room but"), banner.line)
        XCTAssertTrue(banner.line.contains("e@example.com has no 5-hour or weekly limit"), banner.line)
    }

    func testSeveralHatsWithoutLimitsAreNamedTogether() {
        let hats = ["E", "F", "G"].map { HatWithoutLimits(id: $0, title: $0) }

        XCTAssertTrue(HatsCopy.getOthersWithoutLimits(hats).hasPrefix("E, F and G have no 5-hour or weekly limit"))
    }
}

final class CodexHatWithoutLimitsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let policy = AutoSwitchPolicy(isOn: true, order: ["e", "a", "b"])
    private let paid = CodexUsageFetch.outcome(status: 200, body: Data(#"{"rate_limit":null,"credits":{"has_credits":true}}"#.utf8))

    private func hat(_ id: String) -> Account {
        var hat = Account(id: id, email: "\(id)@example.com", tool: .codex)
        hat.hasStoredCredentials = true
        hat.codexOwner = CodexOwner(userID: "user-\(id)", accountID: "acct-\(id)")

        return hat
    }

    private func used(_ percent: Int) -> CodexUsageOutcome {
        .reading(CodexUsageReading(
            windows: [CodexUsageWindow(minutes: 300, percent: percent, resetsAt: now.addingTimeInterval(3600))],
            plan: nil
        ))
    }

    private func createBook(_ answers: [String: CodexUsageOutcome]) -> CodexUsageBook {
        var book = CodexUsageBook()
        for (id, answer) in answers { book.record(answer, for: id, sentAt: now, every: 60) }

        return book
    }

    private func outcome(_ answers: [String: CodexUsageOutcome], worn: String) -> AutoSwitchOutcome {
        CodexAutoSwitch.outcome(
            policy: policy,
            rows: ClaudeDoors.codexRows(answers.keys.sorted().map(hat), worn: worn, usage: createBook(answers), now: now),
            keychain: .answering,
            handWorn: nil,
            at: now
        )
    }

    func testOnlyACodexHatWithoutLimitsIsLeftSoNoHatIsPutOnAndTheReasonNamesIt() {
        let decision = outcome(["a": used(95), "b": used(97), "e": paid], worn: "a").decision

        guard case .nowhereToGo(.atALimit(.session, let by)) = decision else { return XCTFail("\(decision)") }
        XCTAssertEqual(by.hatsWithoutLimits, [HatWithoutLimits(id: "e", title: "e@example.com")])
    }

    func testAnOrdinaryCodexHatGoesOnAndAWornOneWithoutLimitsStays() {
        XCTAssertEqual(outcome(["a": used(95), "b": used(10), "e": paid], worn: "a").wearsHat, "b")
        XCTAssertEqual(outcome(["a": used(10), "e": paid], worn: "e").decision, .hold)
    }

    func testAnAnswerOfCodexThatDoesNotProveItHasNoLimitsIsUnreadable() {
        let doubtful = [
            #"{}"#,
            #"{"plan_type":"plus"}"#,
            #"{"rate_limit":{}}"#,
            #"{"rate_limit":"none"}"#,
            #"{"rate_limit":{"primary_window":{"used_percent":"3"},"secondary_window":null}}"#,
            #"{"rate_limit":null}"#,
            #"{"plan_type":"plus","rate_limit":null}"#,
            #"{"rate_limit":null,"credits":null}"#,
            #"{"rate_limit":null,"credits":{"has_credits":false,"unlimited":false}}"#,
            #"{"rate_limit":null,"credits":{"has_credits":"true"}}"#,
            #"{"rate_limit":null,"credits":{"has_credits":1}}"#,
            #"{"rate_limit":{"primary_window":null,"secondary_window":null}}"#,
            #"{"rate_limit":{"allowed":"false","primary_window":null,"secondary_window":null},"credits":{"has_credits":true}}"#,
            #"{"rate_limit":{"limit_reached":1,"primary_window":null,"secondary_window":null},"credits":{"has_credits":true}}"#,
            #"{"rate_limit":{"limit_reached":true,"primary_window":null,"secondary_window":null},"credits":{"has_credits":true}}"#,
            #"{"rate_limit":{"limit_reached":true,"primary_window":null,"secondary_window":null}}"#,
            #"{"rate_limit":{"allowed":false,"primary_window":null,"secondary_window":null}}"#,
        ]
        for body in doubtful {
            XCTAssertEqual(CodexUsageFetch.outcome(status: 200, body: Data(body.utf8)), .failed(.unreadable), body)
        }
    }

    func testAnAnswerOfCodexWithoutWindowsAndWithCreditsHasNoLimits() {
        for body in [
            #"{"rate_limit":null,"credits":{"has_credits":true,"unlimited":false}}"#,
            #"{"rate_limit":null,"credits":{"has_credits":false,"unlimited":true}}"#,
            #"{"rate_limit":{"allowed":true,"limit_reached":false,"primary_window":null,"secondary_window":null},"credits":{"has_credits":true}}"#,
        ] {
            let outcome = CodexUsageFetch.outcome(status: 200, body: Data(body.utf8))
            XCTAssertEqual(outcome.reading?.shown, .withoutLimits, body)
        }
    }

    func testARefusedLoginDoesNotMakeACodexHatWithoutLimitsAnUnknownOne() {
        for trouble in [CodexUsageTrouble.loginRefused, .unreadable, .serverError(500)] {
            var book = createBook(["a": used(95), "e": paid])
            book.record(.failed(trouble), for: "e", sentAt: now.addingTimeInterval(1), every: 60)
            let rows = ClaudeDoors.codexRows(["e", "a"].map(hat), worn: "a", usage: book, now: now)
            let decide = {
                CodexAutoSwitch.outcome(policy: self.policy, rows: rows, keychain: .answering, handWorn: nil, at: self.now)
            }

            XCTAssertNil(decide().wearsHat, "\(trouble)")
            XCTAssertNil(CodexAutoSwitch.nextHat(policy: policy, rows: rows, keychain: .answering, at: now), "\(trouble)")
        }
    }

    func testAnOlderAnswerWithoutLimitsDoesNotReplaceANewerNumber() {
        var book = createBook(["e": used(40)])

        book.record(paid, for: "e", sentAt: now.addingTimeInterval(-60), every: 60)

        XCTAssertEqual(book.sightings["e"]?.reading.shown?.session?.percent, 40)
    }

    func testTheGatewayDoesNotTakeAHatWithoutLimitsButKeepsTheWornOne() {
        let book = createBook(["a": used(95), "b": used(10), "e": paid])
        let find = { (worn: String) -> CodexGatewayHats in
            let candidates = CodexGatewayHats.findCandidates(
                in: ["e", "a", "b"].map(self.hat),
                worn: worn,
                usage: book,
                ticket: { CodexTicket(id: $0.id, owner: $0.codexOwner!, title: $0.title, needsSignIn: false, refusedRenewal: nil) }
            )

            return CodexGatewayHats(
                all: candidates,
                candidates: candidates,
                withoutLimits: CodexGatewayHats.findWithoutLimits(among: candidates, usage: book)
            )
        }

        XCTAssertEqual(find("a").next(after: "b", skipping: []).map(\.id), ["a"])
        XCTAssertEqual(find("e").next(after: "e", skipping: []).map(\.id), ["a", "b"], "the order begins at the worn hat")
        XCTAssertEqual(find("e").next(after: "a", skipping: []).map(\.id), ["b"])
    }
}
