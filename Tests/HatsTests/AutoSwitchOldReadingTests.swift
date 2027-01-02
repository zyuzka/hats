import XCTest
@testable import Hats

final class AutoSwitchOldReadingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func reading(_ percent: Int, resets: TimeInterval = 3600) -> UsageReading {
        UsageReading(
            session: UsageWindow(used: percent, limit: 100, resetsAt: now.addingTimeInterval(resets)),
            weekly: nil
        )
    }

    private func room(_ reading: UsageReading, age: TimeInterval) -> HatRoom {
        let policy = AutoSwitchPolicy(isOn: true)
        let known = policy.getReadingsForChoosing(
            ["b": reading],
            roomSeenAt: ["b": now.addingTimeInterval(-age)],
            at: now
        )

        return policy.room(for: "b", readings: known)
    }

    private func createRig(_ percents: [String: Int], resets: TimeInterval = 5 * 3600) -> PollRig {
        let rig = PollRig(percents.keys.sorted())
        for (id, percent) in percents { rig.answers["token-\(id)"] = rig.used(percent, resets: resets) }
        rig.poll()

        return rig
    }

    private func assertEveryoneNames(_ id: String?, _ rig: PollRig, line: UInt = #line) {
        let shown = rig.snapshot()
        XCTAssertEqual(rig.outcome().wearsHat, id, "the decision", line: line)
        XCTAssertEqual(shown.findNextInLine(at: rig.now), id, "the menu", line: line)
    }

    func testTheLineIsFifteenMinutes() {
        XCTAssertEqual(room(reading(12), age: 15 * 60), .free)
        XCTAssertEqual(room(reading(12), age: 15 * 60 + 1), .unknown)
    }

    func testAHighNumberStaysSpentUntilItsWindowResets() {
        XCTAssertEqual(room(reading(97), age: 3 * 3600), .spent)
        XCTAssertEqual(room(reading(97, resets: -1), age: 3 * 3600), .unknown)
        XCTAssertEqual(room(reading(97, resets: -1), age: 60), .unknown)
        let weekStillSpent = UsageReading(
            session: reading(97, resets: -1).session,
            weekly: reading(99).session
        )
        XCTAssertEqual(room(weekStillSpent, age: 60), .spent)
    }

    func testAFreshHatIsChosenOverAnOldLowNumber() {
        let rig = createRig(["a": 10, "b": 12, "c": 20])
        rig.answers["token-b"] = .unreachable
        for _ in 1...35 { rig.poll() }
        rig.answers["token-a"] = rig.used(95)
        rig.poll()

        XCTAssertEqual(rig.watch.readings["b"]?.session?.percent, 12, "the old number stays for the menu")
        assertEveryoneNames("c", rig)
    }

    func testWhenEveryNumberIsOldTheFirstInOrderGoesOn() {
        let rig = createRig(["a": 95, "b": 12, "c": 20])
        rig.answers = [:]
        for _ in 1...5 { rig.poll() }

        assertEveryoneNames("b", rig)
    }

    func testAnOldSpentHatIsNotATargetAndAResetOneIs() {
        let rig = createRig(["a": 10, "b": 97])
        rig.answers["token-b"] = .unreachable
        for _ in 1...5 { rig.poll() }
        rig.answers["token-a"] = rig.used(95, resets: 24 * 3600)
        rig.poll()
        assertEveryoneNames(nil, rig)

        for _ in 1...60 { rig.poll() }
        assertEveryoneNames("b", rig)
    }

    func testTwoSpentHatsDoNotSwapWhileNothingAnswers() {
        for resets: TimeInterval in [5 * 3600, 3600] {
            let rig = createRig(["a": 97, "b": 97], resets: resets)
            rig.answers = [:]
            var switches = 0

            for _ in 1...30 {
                rig.poll()
                guard let next = rig.outcome().wearsHat else { continue }
                rig.putOn(next)
                switches += 1
            }

            XCTAssertLessThanOrEqual(switches, 1, "resets in \(resets) s")
        }
    }

    func testAWornNumberWhoseWindowResetIsNoLimitSoThreeHatsChangeOnce() {
        let rig = PollRig(["a", "b", "c"])
        rig.answers = ["token-a": rig.used(10), "token-b": rig.used(97, resets: 3600)]
        rig.poll()
        rig.now = rig.now.addingTimeInterval(3600)
        rig.answers = ["token-a": rig.used(97)]
        rig.poll()
        rig.answers = [:]
        var worn: [String] = []

        for _ in 1...30 {
            rig.poll()
            guard let next = rig.outcome().wearsHat else { continue }
            rig.putOn(next)
            worn.append(next)
        }

        XCTAssertEqual(worn, ["b"])
        XCTAssertNotNil(
            AutoSwitchEngine.reasonForHolding(
                policy: rig.policy,
                world: .of(snapshot: rig.snapshot(), watch: rig.watch, from: .aPollLanded),
                at: rig.now
            ),
            "and the hold has a reason"
        )
    }

    func testALimitThatStillRunsCountsBesideOneThatReset() {
        let worn = UsageReading(session: reading(97, resets: -1).session, weekly: reading(99).session)
        let world = AutoSwitchWorld(
            readings: ["a": worn],
            wearing: "a",
            eligible: ["a", "b"],
            onVacation: [],
            keychain: .answering
        )

        XCTAssertEqual(
            AutoSwitchEngine.outcome(policy: AutoSwitchPolicy(isOn: true), world: world, now: now).decision,
            .fire(to: "b", limit: .weekly, resetsAt: now.addingTimeInterval(3600))
        )
    }

    func testEachAnswerKeepsItsOwnTimeWhenTheMacSleptInTheMiddleOfAPoll() {
        let rig = PollRig(["a", "b", "c"])
        rig.answers = ["token-a": rig.used(95), "token-b": rig.used(5), "token-c": rig.used(20)]
        rig.whenAsked = { [unowned rig] token in
            if token == "token-c" { rig.now = rig.now.addingTimeInterval(20 * 60) }
        }

        rig.poll()

        XCTAssertEqual(rig.watch.readAt["b"], rig.now.addingTimeInterval(-20 * 60))
        XCTAssertEqual(rig.watch.readAt["c"], rig.now)
        XCTAssertEqual(rig.watch.aliveAt, rig.now.addingTimeInterval(-20 * 60), "the worn hat answered before the sleep")
        assertEveryoneNames("c", rig)
    }

    func testTheSwitchStillHappensWhileNothingAnswersAndThenStaysPut() {
        let rig = createRig(["a": 97, "b": 12])
        rig.answers = [:]
        var worn: [String] = []

        for _ in 1...30 {
            rig.poll()
            guard let next = rig.outcome().wearsHat else { continue }
            rig.putOn(next)
            worn.append(next)
        }

        XCTAssertEqual(worn, ["b"])
    }

    func testTheOldNumberOfTheWornHatStillDrivesTheBlindSwitch() {
        let rig = createRig(["a": 89, "b": 10])
        rig.answers["token-a"] = .unreachable
        rig.poll()
        XCTAssertNil(rig.outcome().wearsHat)

        for _ in 1...4 { rig.poll() }

        XCTAssertEqual(
            rig.outcome().decision,
            .fireBlind(to: "b", lastSeen: LastLiveWindow(limit: .session, percent: 89))
        )
    }

    func testABlindSwitchDoesNotTakeAHatReadBeforeTheMacSleptInTheMiddleOfAPoll() {
        let rig = createRig(["a": 89, "b": 10, "c": 97])
        rig.answers["token-a"] = .unreachable
        rig.answers["token-c"] = .unreachable
        rig.poll()
        rig.poll()
        XCTAssertEqual(rig.outcome().wearsHat, "b", "a young answer is a target")
        rig.whenAsked = { [unowned rig] token in
            if token == "token-c" { rig.now = rig.now.addingTimeInterval(20 * 60) }
        }

        rig.poll(from: .outOfBand)

        XCTAssertEqual(rig.outcome().decision, .nowhereToGo(.noFreshReading))
    }

    func testAHoldBesideAnOldAnswerStillNamesItsReason() {
        let policy = AutoSwitchPolicy(isOn: true)
        let world = AutoSwitchWorld(
            readings: ["a": reading(89), "b": reading(10), "c": reading(97)],
            wearing: "a",
            eligible: ["a", "b", "c"],
            onVacation: [],
            blindness: UsageBlindness(
                missedPolls: 2,
                hasReadTheWornHatSinceItWentOn: true,
                fresh: ["b", "c"],
                landedAPoll: true
            ),
            roomSeenAt: ["b": now.addingTimeInterval(-20 * 60), "c": now],
            keychain: .answering
        )

        XCTAssertEqual(AutoSwitchEngine.outcome(policy: policy, world: world, now: now).decision, .hold)
        XCTAssertEqual(AutoSwitchEngine.reasonForHolding(policy: policy, world: world, at: now), .blindTargetSpent)
    }

    func testAParkedHatRefused401IsUnknownAtOnceAndNotBlocked() {
        let rig = createRig(["a": 95, "b": 5, "c": 20])
        rig.answers["token-b"] = .refused(401)
        rig.poll()

        assertEveryoneNames("c", rig)
        XCTAssertEqual(rig.snapshot().rows[1].isSwitchable, true)

        rig.answers["token-b"] = .unreachable
        rig.poll()
        assertEveryoneNames("c", rig)

        rig.accounts.removeAll { $0.id == "c" }
        rig.poll()
        assertEveryoneNames("b", rig)
    }

    func testAGoodReadAfterA401MakesTheHatFreeAgain() {
        let rig = createRig(["a": 95, "b": 5, "c": 20])
        rig.answers["token-b"] = .refused(401)
        rig.poll()
        assertEveryoneNames("c", rig)

        rig.answers["token-b"] = rig.used(5)
        rig.poll()

        assertEveryoneNames("b", rig)
    }

    func testANewTokenEndsTheMarkOfA401() {
        let rig = createRig(["a": 95, "b": 5, "c": 20])
        rig.answers["token-b"] = .refused(401)
        rig.poll()

        rig.store("token-new", of: "b")
        rig.poll()

        XCTAssertEqual(rig.watch.troubles["b"], .fetchFailed("unreachable"))
        assertEveryoneNames("b", rig)
    }

    func testABlockedHatWhoseSpentWindowResetIsTheReasonForTheDeadEnd() {
        let shutOut = ShutOutHat(id: "b", title: "B", blocker: "login refused", loginAction: "Log in")
        let policy = AutoSwitchPolicy(isOn: true)
        let expected = AutoSwitchDeadEnd.StrandedBy.othersNeedSigningIn(shutOut, alsoShutOut: [])
        func world(_ worn: Int, _ blindness: UsageBlindness) -> AutoSwitchWorld {
            AutoSwitchWorld(
                readings: ["a": reading(worn), "b": reading(97, resets: -1)],
                wearing: "a",
                eligible: ["a"],
                blocked: [shutOut],
                onVacation: [],
                blindness: blindness,
                keychain: .answering
            )
        }
        let blind = UsageBlindness(missedPolls: 2, hasReadTheWornHatSinceItWentOn: true, landedAPoll: true)

        XCTAssertEqual(
            AutoSwitchEngine.outcome(policy: policy, world: world(95, UsageBlindness()), now: now).decision,
            .nowhereToGo(.atALimit(.session, expected))
        )
        XCTAssertEqual(
            AutoSwitchEngine.outcome(policy: policy, world: world(89, blind), now: now).decision,
            .nowhereToGo(.unreadableAndStranded(expected))
        )
        XCTAssertEqual(AutoSwitchEngine.strandedWhileBlind(policy: policy, world: world(89, blind), at: now), expected)
    }

    func testTheRowsAreBuiltWithTheTimeTheRoomWasSeen() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats/AppDelegate+Redraw.swift")

        XCTAssertTrue(try String(contentsOf: source, encoding: .utf8)
            .contains("roomSeenAt: usage.getRoomSeenAt(hat.id)"),
                      "without it the menu names another hat than the switch puts on")
    }
}

final class AutoSwitchDeadLoginTests: XCTestCase {
    private func createRig(_ kill: (PollRig) -> Void) -> PollRig {
        let rig = PollRig(["a", "b", "c"])
        rig.answers = ["token-a": rig.used(95)]
        kill(rig)
        rig.poll()

        return rig
    }

    private let kills: [(String, (PollRig) -> Void)] = [
        ("invalid_grant", { $0.store("old", of: "b", expired: true); $0.slots.answer = .needsLogin }),
        ("no token", { $0.slots.contents[Slot.parked("b")] = Data("{}".utf8) }),
        ("nothing stored", { $0.slots.contents[Slot.parked("b")] = nil }),
    ]

    func testAHatWithADeadLoginIsPassedOverAndShownAsBlocked() {
        for (name, kill) in kills {
            let rig = createRig(kill)
            let shown = rig.snapshot()

            XCTAssertEqual(rig.outcome().wearsHat, "c", name)
            XCTAssertEqual(shown.findNextInLine(at: rig.now), "c", name)
            XCTAssertFalse(shown.rows[1].isSwitchable, "a click on it wears nothing — \(name)")
            XCTAssertEqual(shown.rows[1].blocker, "login refused — needs logging in again", name)
            XCTAssertEqual(shown.markState, .attention, name)
        }
    }

    func testWithOnlyDeadLoginsLeftTheHatStaysAndTheReasonIsTheLogin() {
        for (name, kill) in kills {
            let rig = createRig(kill)
            rig.accounts.removeAll { $0.id == "c" }
            let shown = rig.snapshot()
            let covers = SwitchCovers.create(from: shown)

            guard case .nowhereToGo(let deadEnd) = rig.outcome().decision else { return XCTFail(name) }
            XCTAssertEqual(NowhereToGoLine.of(deadEnd).reason, "othersNeedSigningIn", name)
            XCTAssertNil(shown.findNextInLine(at: rig.now), name)
            XCTAssertFalse(covers.fiveHour, name)
        }
    }

    func testASuccessfulReadBringsTheHatBack() {
        for (name, kill) in kills {
            let rig = createRig(kill)
            rig.store("token-b", of: "b")
            rig.answers["token-b"] = rig.used(5)

            rig.poll()

            XCTAssertEqual(rig.outcome().wearsHat, "b", name)
        }
    }

    private func createRigWhoseDeadLoginIsRenewed(then answer: UsageFetch, said account: String? = nil) -> PollRig {
        let rig = createRig(kills[0].1)
        XCTAssertFalse(rig.snapshot().rows[1].isSwitchable)
        rig.slots.answer = .renewed(RenewedLogin(
            accessToken: "token-b",
            refreshToken: "refresh-b",
            expiresAt: rig.now.addingTimeInterval(8 * 3600),
            refreshExpiresAt: nil,
            scopes: [],
            account: account
        ))
        rig.answers["token-b"] = answer

        return rig
    }

    func testARenewalBringsTheHatBackEvenWhenItsUsageDoesNotRead() {
        for answer: UsageFetch in [.errored(429), .refused(403), .unreachable] {
            let rig = createRigWhoseDeadLoginIsRenewed(then: answer)
            rig.poll()
            XCTAssertTrue(rig.snapshot().rows[1].isSwitchable, "\(answer)")
        }
        let refused = createRigWhoseDeadLoginIsRenewed(then: .refused(401))
        refused.poll()
        XCTAssertFalse(refused.snapshot().rows[1].isSwitchable, "the renewed token was refused at once")
    }

    func testARenewalOfAnotherAccountDoesNotBringTheHatBack() {
        let own = createRigWhoseDeadLoginIsRenewed(then: .unreachable, said: "b@example.com")
        own.poll()
        XCTAssertTrue(own.snapshot().rows[1].isSwitchable)

        let other = createRigWhoseDeadLoginIsRenewed(then: .unreachable, said: "else@example.com")
        other.poll()
        XCTAssertFalse(other.snapshot().rows[1].isSwitchable)
    }

    func testATroubleOfTheWornHatDoesNotMarkItOnceItIsTakenOff() {
        let rig = PollRig(["a", "b"])
        rig.answers = ["token-a": .errored(429)]
        rig.poll()
        rig.poll()
        rig.slots.contents[FakeSlots.live] = nil
        rig.poll(after: 30)
        XCTAssertEqual(rig.watch.troubles["a"], .nothingStored)
        rig.putOn("b")
        rig.store("token-a", of: "a")

        rig.poll(after: 30)

        XCTAssertEqual(
            rig.asks(for: "a"),
            2,
            "its request was skipped"
        )
        XCTAssertNil(rig.accounts[0].authRefusedAt, "and its stored login is good")
    }

    func testARenewalInADiscardedPollBringsTheHatBackToo() {
        let rig = createRigWhoseDeadLoginIsRenewed(then: .errored(429))
        rig.whenAsked = { [unowned rig] token in
            guard token == "token-b" else { return }
            rig.whenAsked = { _ in }
            rig.putOn("c")
        }

        rig.poll()

        XCTAssertTrue(rig.snapshot().rows[1].isSwitchable)
    }

    func testAMarkHiddenByAnOlderVersionsSignInComesBackWhileTheRenewalWaits() {
        let rig = createRig(kills[0].1)
        rig.poll()
        rig.accounts[1].lastLoginAt = rig.now.addingTimeInterval(1)

        rig.poll()

        XCTAssertEqual(rig.slots.renewals.count, 2, "this poll skipped the renewal")
        XCTAssertFalse(rig.snapshot().rows[1].isSwitchable)
    }

    func testTheWornHatGetsNoDeadLoginMark() {
        for live in [nil, Data("{}".utf8)] {
            let rig = createRig { $0.slots.contents[FakeSlots.live] = live }

            XCTAssertEqual(rig.watch.troubles["a"], live == nil ? .nothingStored : .noTokenStored)
            XCTAssertNil(rig.accounts[0].authRefusedAt)
        }
    }

    func testALockedKeychainIsNotADeadLogin() {
        let rig = createRig { $0.slots.readFailures = [Slot.parked("b")] }

        XCTAssertEqual(rig.outcome().wearsHat, "b")
    }

    func testAMarkHiddenByAnOlderVersionsSignInComesBackOnTheNextPoll() {
        let rig = createRig(kills[1].1)
        rig.accounts[1].lastLoginAt = rig.now.addingTimeInterval(1)

        rig.poll()

        XCTAssertFalse(rig.snapshot().rows[1].isSwitchable)
    }

    func testAHatNeverSignedInIsNotCalledRefused() {
        let rig = createRig {
            $0.slots.contents[Slot.parked("b")] = nil
            $0.accounts[1].hasStoredCredentials = false
        }

        XCTAssertNil(rig.accounts[1].authRefusedAt)
        XCTAssertFalse(rig.snapshot().rows[1].isSwitchable)
    }
}

final class CodexOldReadingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let policy = AutoSwitchPolicy(isOn: true)
    private var book = CodexUsageBook()

    private func hat(_ id: String) -> Account {
        var hat = Account(id: id, email: "\(id)@example.com")
        hat.tool = .codex
        hat.hasStoredCredentials = true
        hat.codexOwner = CodexOwner(userID: "user-\(id)", accountID: "acct-\(id)")

        return hat
    }

    private func see(_ id: String, _ percent: Int, age: TimeInterval = 0, resets: TimeInterval = 3600) {
        let window = CodexUsageWindow(minutes: 300, percent: percent, resetsAt: now.addingTimeInterval(resets))
        let reading = CodexUsageReading(windows: [window], plan: nil)
        book.note(CodexUsageSighting(reading: reading, at: now.addingTimeInterval(-age), source: .wham), for: id)
    }

    private func fail(_ id: String, _ trouble: CodexUsageTrouble, age: TimeInterval = 0) {
        book.record(.failed(trouble), for: id, sentAt: now.addingTimeInterval(-age), every: 60)
    }

    private func rows(_ ids: [String], lastLogin: [String: Date] = [:]) -> [HatRowState] {
        let hats = ids.map { id in
            var hat = hat(id)
            hat.lastLoginAt = lastLogin[id]
            return hat
        }

        return ClaudeDoors.codexRows(hats, worn: "a", usage: book, now: now)
    }

    private func getChoice(_ rows: [HatRowState]) -> String? {
        let chosen = CodexAutoSwitch.outcome(policy: policy, rows: rows, keychain: .answering, handWorn: nil, at: now).wearsHat
        XCTAssertEqual(CodexAutoSwitch.nextHat(policy: policy, rows: rows, keychain: .answering, at: now), chosen, "the menu agrees")

        return chosen
    }

    func testAFreshCodexHatIsChosenOverAnOldLowNumber() {
        see("a", 95)
        see("b", 12, age: 3 * 3600)
        see("c", 20)

        XCTAssertEqual(getChoice(rows(["a", "b", "c"])), "c")
        XCTAssertEqual(getChoice(rows(["a", "b"])), "b", "and an unknown hat is still the last resort")
    }

    func testACodexWindowThatResetIsFreeOnlyWhileItsNumberIsYoung() {
        see("a", 95)
        see("c", 20)
        see("b", 97, age: 15 * 60, resets: -1)
        XCTAssertEqual(getChoice(rows(["a", "b", "c"])), "b")

        book = CodexUsageBook()
        see("a", 95)
        see("c", 20)
        see("b", 97, age: 15 * 60 + 1, resets: -1)
        XCTAssertEqual(getChoice(rows(["a", "b", "c"])), "c")
    }

    func testAnOldSpentCodexHatIsNotATarget() {
        see("a", 95)
        see("b", 97, age: 3 * 3600)

        XCTAssertNil(getChoice(rows(["a", "b"])))
    }

    func testADeadCodexLoginIsPassedOverAndShownAsBlocked() {
        for trouble: CodexUsageTrouble in [.needsLogin, .loginIncomplete, .notStored] {
            book = CodexUsageBook()
            see("a", 95)
            fail("b", trouble)
            let alone = rows(["a", "b"])

            XCTAssertEqual(getChoice(rows(["a", "b", "c"])), "c", "\(trouble)")
            XCTAssertEqual(alone[1].blocker, "login refused — needs logging in again")
            guard case .nowhereToGo(let deadEnd) = CodexAutoSwitch.outcome(policy: policy, rows: alone, keychain: .answering, handWorn: nil, at: now)
                .decision else { return XCTFail("\(trouble)") }
            XCTAssertEqual(NowhereToGoLine.of(deadEnd).reason, "othersNeedSigningIn")

            fail("b", .loginUnreadable)
            XCTAssertNil(getChoice(rows(["a", "b"])), "a locked keychain does not revive it")
        }
    }

    func testACodexReadOrASignInBringsTheHatBack() {
        see("a", 95)
        fail("b", .notStored, age: 60)
        XCTAssertEqual(getChoice(rows(["a", "b"], lastLogin: ["b": now.addingTimeInterval(-30)])), "b")

        see("b", 5)
        XCTAssertEqual(getChoice(rows(["a", "b"])), "b")
    }

    func testARefusedCodexLoginIsUnknownAndStaysSoWhenTheNextRequestFails() {
        see("a", 95)
        see("b", 5, age: 60)
        see("c", 20)
        fail("b", .loginRefused)
        XCTAssertEqual(getChoice(rows(["a", "b", "c"])), "c")
        XCTAssertEqual(getChoice(rows(["a", "b"])), "b", "not blocked")

        fail("b", .unreachable)
        XCTAssertEqual(getChoice(rows(["a", "b", "c"])), "c", "the old number came back, its room did not")
    }

    func testAGoodCodexReadAfterA401MakesTheHatFreeAgain() {
        see("a", 95)
        see("c", 20)
        see("b", 5, age: 60)
        fail("b", .loginRefused, age: 30)
        XCTAssertEqual(getChoice(rows(["a", "b", "c"])), "c")

        see("b", 5)

        XCTAssertEqual(getChoice(rows(["a", "b", "c"])), "b")
    }

    func testANewCodexTokenEndsTheMarkOfA401() {
        see("a", 95)
        see("c", 20)
        see("b", 5, age: 60)
        for (token, trouble) in [("old", CodexUsageTrouble.loginRefused), ("new", .unreachable)] {
            book.note(SeenLogin(token: token, isWorn: false), for: "b")
            fail("b", trouble)
        }

        XCTAssertEqual(getChoice(rows(["a", "b", "c"])), "b")
    }

    func testAnAnswerThatIsNotAReadingEndsTheDeadCodexMark() {
        fail("b", .notStored)
        XCTAssertNotNil(rows(["a", "b"])[1].blocker)

        fail("b", .busy)

        XCTAssertNil(rows(["a", "b"])[1].blocker, "the server answered for a login that is stored")
    }

    func testSigningInAgainSeesTheDeadMark() throws {
        fail("b", .notStored)

        XCTAssertTrue(hat("b").isSwitchable, "the stored hat knows nothing of it")
        XCTAssertFalse(book.getHatWithItsDeadLogin(hat("b"), worn: "a").isSwitchable)
        XCTAssertTrue(book.getHatWithItsDeadLogin(hat("b"), worn: "b").isSwitchable)
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats/AppDelegate+Actions.swift")
        let text = try String(contentsOf: source, encoding: .utf8)
        let relogin = try XCTUnwrap(text.components(separatedBy: "func relogin(").last?
            .components(separatedBy: "func rename(").first)
        XCTAssertTrue(relogin.contains("let hat = self.codex.usage.book.getHatWithItsDeadLogin("))
    }

    func testTheGatewayDoesNotTakeAHatWithADeadLogin() {
        fail("a", .notStored)
        fail("b", .notStored)
        let candidates = CodexGatewayHats.findCandidates(
            in: ["a", "b", "c"].map(hat),
            worn: "a",
            usage: book,
            ticket: { hat in
                hat.codexOwner.map {
                    CodexTicket(id: hat.id, owner: $0, title: hat.title, needsSignIn: hat.blocker(at: now) != nil, refusedRenewal: nil)
                }
            }
        )
        let hats = CodexGatewayHats(all: candidates, candidates: candidates)

        XCTAssertEqual(hats.next(after: "a", skipping: []).map(\.id), ["c"])
        XCTAssertEqual(hats.next(after: "c", skipping: []).map(\.id), ["a"], "the worn hat is judged by its live login")
        XCTAssertTrue(hats.hasEveryoneRefused(["a", "c"], wearing: "a"))
    }

    func testTheWornCodexHatIsNotBlockedByItsUsageTrouble() {
        fail("a", .loginIncomplete)

        XCTAssertNil(rows(["a", "b"])[0].blocker)
    }
}
