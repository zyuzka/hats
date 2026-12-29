import XCTest
@testable import Hats

final class ClaudeQuestionsOffMainTests: OffMainCase {
    func testAClickLeavesTheWindowFreeAndPutsTheHatOnAfterTheAnswer() throws {
        claude.hold()

        let putting = putOn(b)
        waitForTheQuestion(claude)

        assertTheWindowAnswers()
        XCTAssertTrue(desk.isSwitchingByHand, "the row says that it is changing")
        XCTAssertNil(putting.settled)
        XCTAssertTrue(keychain.writes.isEmpty)

        finish(putting)

        XCTAssertTrue(try XCTUnwrap(putting.settled).get())
        XCTAssertEqual(liveToken, "stored-\(b.email)")
        XCTAssertEqual(CLIState.readNames(at: stateFile), [b.email])
        XCTAssertEqual(token(of: a), "live-a")
        XCTAssertEqual(desk.shown.identity, .account(b.email))
        XCTAssertFalse(desk.isSwitching)
    }

    func testTheHatIsShownAsWornBeforeTheSecondAnswer() throws {
        var shownAtOnce: LiveIdentity?
        desk.redraw = { [unowned self] in
            guard store.activeID == b.id, shownAtOnce == nil else { return }
            shownAtOnce = desk.shown.identity
            claude.hold()
        }
        let putting = putOn(b)
        runTheMainLoop(until: { putting.settled != nil })
        waitForTheQuestion(claude)

        XCTAssertEqual(shownAtOnce, .account(b.email))
        XCTAssertNil(putting.done, "the look after the switch still waits")
        XCTAssertTrue(desk.canStartASwitch(byHand: true))
        finish(putting)
    }

    func testARefusalKeepsItsError() throws {
        keychain.contents[Slot.parked(b.id)] = nil

        let putting = putOn(b)
        finish(putting)

        XCTAssertThrowsError(try XCTUnwrap(putting.done).get()) {
            guard case SwitchError.notCaptured = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertFalse(desk.isSwitching)
    }

    func testASecondClickDuringAChangeStartsNoSecondOne() {
        claude.hold()
        let first = putOn(b)
        waitForTheQuestion(claude)

        let second = putOn(c)
        XCTAssertFalse(second.hasStarted)

        finish(first)
        _ = ticksOfTheMainThread()
        XCTAssertEqual(second.attempts, 0)
        XCTAssertEqual(liveToken, "stored-\(b.email)")
        XCTAssertTrue(desk.canStartASwitch(byHand: true), "the next click works")
    }

    func testAnAutomaticChangeDoesNotStartDuringOneByHandAndAClickWaitsForAnAutomaticOne() {
        claude.hold()
        let byHand = putOn(b)
        waitForTheQuestion(claude)
        let automatic = putOn(c, isByHand: false)
        XCTAssertFalse(automatic.hasStarted)
        finish(byHand)
        XCTAssertEqual(automatic.attempts, 0)
        XCTAssertEqual(liveToken, "stored-\(b.email)")

        claude.hold()
        let earlier = putOn(c, isByHand: false)
        XCTAssertTrue(earlier.hasStarted)
        waitForTheQuestion(claude)
        let click = putOn(a)
        XCTAssertTrue(click.hasStarted, "the click is not lost")
        finish(click)
        XCTAssertNotNil(earlier.done)
        XCTAssertEqual(liveToken, "live-a", "the person has the last word")
    }

    func testAnythingThatMovesDuringTheQuestionAboutTheNameStopsTheWrite() throws {
        let changes: [(String, () throws -> Void)] = [
            ("a login in the terminal", { [unowned self] in try setLive(c, token: "live-c") }),
            ("the live login alone", { [unowned self] in keychain.contents[own] = login("other") }),
            ("the name alone", { [unowned self] in try setName(c.email) }),
            ("the stored login", { [unowned self] in keychain.contents[Slot.parked(b.id)] = login("other-b") }),
            ("nobody is logged in any more", { [unowned self] in keychain.contents[own] = nil }),
        ]
        for (what, change) in changes {
            store(login: "stored-b", of: b)
            try setLive(a, token: "live-a")
            keychain.writes = []
            claude.hold()
            let putting = putOn(b)
            waitForTheQuestion(claude)

            try change()
            finish(putting)

            assertStopped(putting, what)
        }
    }

    private func assertStopped(_ putting: Putting, _ what: String, line: UInt = #line) {
        XCTAssertThrowsError(try putting.settled?.get(), what, line: line) {
            guard case SwitchError.liveChangedDuringTheCheck = $0 else {
                return XCTFail("\(what): \($0)", line: line)
            }
        }
        XCTAssertEqual(keychain.writes.map(\.service), [], what, line: line)
        XCTAssertTrue(renewals.isEmpty, "a claim is left: \(what)", line: line)
    }

    func testAnythingThatMovesDuringTheQuestionToAnthropicStopsTheWrite() throws {
        let changes: [(String, () throws -> Void)] = [
            ("a login in the terminal", { [unowned self] in try setLive(c, token: "live-c") }),
            ("the live login alone", { [unowned self] in keychain.contents[own] = login("other") }),
            ("the name alone", { [unowned self] in try setName(c.email) }),
            ("the stored login", { [unowned self] in keychain.contents[Slot.parked(b.id)] = login("other-b") }),
        ]
        for (what, change) in changes {
            store(login: "stored-b", of: b)
            try setLive(a, token: "live-unknown")
            owners.value = ["live-unknown": says(a)]
            keychain.writes = []
            anthropic.hold()
            let putting = putOn(b)
            waitForTheQuestion(anthropic)
            assertTheWindowAnswers()

            try change()
            finish(putting)

            assertStopped(putting, what)
        }
    }

    func testALoginThatCouldNotBeReadBeforeTheQuestionIsNotTakenForTheSameOne() {
        claude.hold()
        keychain.readFailures = [own]
        let putting = putOn(b)
        waitForTheQuestion(claude)

        keychain.readFailures = []
        finish(putting)

        assertStopped(putting, "the live login was unreadable when the name was asked")
    }

    func testTheOwnerThatAnthropicNamesDecidesAsBefore() throws {
        try setLive(a, token: "live-of-c")
        owners.value = ["live-of-c": says(c)]

        let putting = putOn(b)
        finish(putting)

        XCTAssertTrue(try XCTUnwrap(putting.settled).get())
        XCTAssertEqual(token(of: c), "live-of-c", "stored for its owner")
        XCTAssertNotEqual(token(of: a), "live-of-c")
    }

    func testAPollCannotRenewTheLoginThatWaitsForTheAnswer() {
        claude.hold()
        let putting = putOn(b)
        waitForTheQuestion(claude)

        XCTAssertFalse(renewals.hasClaimed("r-\(b.email)"), "the change holds it")

        finish(putting)
        XCTAssertTrue(renewals.hasClaimed("r-\(b.email)"), "and lets it go")
        renewals.endTheClaim(of: "r-\(b.email)")
    }

    func testARenewedLoginInHandIsStoredAndPutOnWithTheSessionsListedOffMain() throws {
        renewals.hold(
            HeldLogin(
                login: RenewedLogin(
                    accessToken: "minted",
                    refreshToken: "r-minted",
                    expiresAt: Date().addingTimeInterval(3600),
                    refreshExpiresAt: nil,
                    scopes: [],
                    account: nil
                ),
                sentWith: "r-\(b.email)"
            ),
            waiting: [Slot.parked(b.id)],
            unwritten: [],
            isStored: false
        )

        let putting = putOn(b)
        finish(putting)

        XCTAssertTrue(try XCTUnwrap(putting.settled).get())
        XCTAssertEqual(liveToken, "minted")
    }

    func testTheDecisionOfAPollComesAfterTheNameIsReadAgain() throws {
        keychain.contents[own] = login("live-b")
        owners.value = ["live-a": says(a), "live-b": says(b)]
        let watch = createWatch()
        defer { watch.stop() }
        desk.attach(to: watch)
        var decidedWith: [LiveIdentity] = []
        watch.onReadings = { [unowned self] _ in decidedWith.append(desk.shown.identity) }
        claude.hold()

        watch.poll(getHats(), from: .timer)
        waitForTheQuestion(claude)
        assertTheWindowAnswers()
        XCTAssertTrue(decidedWith.isEmpty, "nothing is decided while the name is read")

        try setName(b.email)
        claude.open()
        runTheMainLoop(until: { !decidedWith.isEmpty })

        XCTAssertEqual(decidedWith, [.account(b.email)])
    }

    func testARefusalMarkedWhileAPollReadsTheNameStays() throws {
        let watch = createWatch()
        defer { watch.stop() }
        desk.attach(to: watch)
        poll(watch)
        owners.value = ["live-a": says(c)]
        keychain.contents[own] = login("live-of-c")
        owners.value["live-of-c"] = says(c)
        claude.hold()
        let landed = expectation(description: "landed")
        watch.onReadings = { _ in landed.fulfill() }
        watch.poll(getHats(), from: .timer)
        waitForTheQuestion(claude)

        let refusal = SwitchError.storedLoginIsAnothers(b.email, owner: c.email)
        XCTAssertEqual(watch.setRefusal(of: b.id, after: refusal), .marked)
        claude.open()
        wait(for: [landed], timeout: 10)

        XCTAssertEqual(watch.troubles[b.id], .anothersLogin(c.email))
    }

    func testQuestionsDoNotPileUpWhileClaudeHangs() {
        desk.shown = .unknown
        let watch = createWatch()
        defer { watch.stop() }
        desk.attach(to: watch)
        claude.hold()
        watch.poll(getHats(), from: .timer)
        waitForTheQuestion(claude)
        var answered = 0

        for _ in 1...5 {
            watch.poll(getHats(), from: .timer)
            desk.syncWithTheCurrentConfiguration(reportingErrors: false) { _ in answered += 1 }
        }
        _ = ticksOfTheMainThread()

        XCTAssertEqual(statusAsked.value, 1, "one question is in the air")
        XCTAssertEqual(claude.waiting, 1)
        claude.open()
        runTheMainLoop(until: { answered == 5 })
        XCTAssertLessThanOrEqual(statusAsked.value, 3, "one more for all who came meanwhile")
    }

    func testTheOpenMenuShowsTheEarlierNameUntilTheAnswer() throws {
        try setLive(b, token: "live-b")
        claude.hold()
        var isDone = false
        desk.syncWithTheCurrentConfiguration(reportingErrors: false) { _ in isDone = true }
        waitForTheQuestion(claude)

        assertTheWindowAnswers()
        XCTAssertEqual(desk.shown.identity, .account(a.email))
        redraws = 0

        claude.open()
        runTheMainLoop(until: { isDone })
        XCTAssertEqual(desk.shown.identity, .account(b.email))
        XCTAssertEqual(redraws, 1)
    }

    func testALateAnswerDoesNotReplaceANewerName() throws {
        claude.hold()
        var isDone = false
        desk.syncWithTheCurrentConfiguration(reportingErrors: false) { _ in isDone = true }
        waitForTheQuestion(claude)

        try setLive(b, token: "live-b")
        claude.open()
        runTheMainLoop(until: { isDone })

        XCTAssertEqual(desk.shown.identity, .account(b.email), "the answer about A is asked again")
        XCTAssertEqual(statusAsked.value, 2)
        XCTAssertEqual(store.activeID, b.id)
    }

    func testANameThatNeverStaysLeavesTheEarlierOne() {
        let moves = Locked(0)
        let answer = system.askStatusUsing
        system.askStatusUsing = { [keychain, own] in
            let said = answer?($0)
            let move = moves.mutate { $0 += 1; return $0 }
            keychain.contents[own] = credential(access: "live-\(move)", expiresAt: nil, refresh: "r")

            return said
        }

        desk.syncWithTheCurrentConfiguration(reportingErrors: false)

        XCTAssertEqual(moves.value, ShownLoginDesk.mostLooks)
        XCTAssertEqual(desk.shown.identity, .account(a.email))
    }

    func testAChangeWithManySessionsReadsThemOffTheMainThread() throws {
        running.value = Array(repeating: [:], count: 180)
        let read = Locked(0)
        let environment = system.environmentOf
        system.environmentOf = {
            Thread.sleep(forTimeInterval: 0.002)
            read.mutate { $0 += 1 }
            return environment($0)
        }

        let putting = putOn(b)
        let ticks = ticksOfTheMainThread(for: 0.5)
        finish(putting)

        XCTAssertGreaterThan(ticks, 5)
        XCTAssertGreaterThanOrEqual(read.value, 180)
        XCTAssertTrue(try XCTUnwrap(putting.settled).get())
    }

    func testAHatRemovedDuringTheQuestionIsNotPutOn() throws {
        for gate in [claude, anthropic] {
            let hat = try store.add(email: "d@b.com", browser: .safari)
            store(login: "stored-d", of: hat)
            try setLive(a, token: "live-unknown")
            owners.value = ["live-unknown": says(a)]
            keychain.writes = []
            gate.hold()
            let putting = putOn(hat)
            waitForTheQuestion(gate)

            try store.remove(hat.id)
            finish(putting)

            XCTAssertThrowsError(try XCTUnwrap(putting.settled).get()) {
                guard case SwitchError.unknownAccount = $0 else { return XCTFail("\($0)") }
            }
            XCTAssertTrue(keychain.writes.isEmpty)
            XCTAssertEqual(liveToken, "live-unknown")
        }
    }

    func testAQuitDuringTheQuestionWaitsForNothingAndWritesNothing() {
        claude.hold()
        let putting = putOn(b)
        waitForTheQuestion(claude)
        let asked = Date()

        store.turns.stop()

        XCTAssertLessThan(Date().timeIntervalSince(asked), 0.5)
        claude.open()
        _ = ticksOfTheMainThread(for: 0.5)
        XCTAssertNil(putting.settled)
        XCTAssertEqual(putting.attempts, 0)
        XCTAssertTrue(keychain.writes.isEmpty)
        XCTAssertEqual(liveToken, "live-a")
    }

    func testAnAutomaticChangeIsDroppedWhenItsSettingsChanged() throws {
        let decided = AutoSwitchPolicy(isOn: true)
        var hat = try XCTUnwrap(b)
        XCTAssertNoThrow(try AutoSwitchOvertaken.requireStillWanted(decided, now: decided, target: hat))
        XCTAssertThrowsError(
            try AutoSwitchOvertaken.requireStillWanted(decided, now: AutoSwitchPolicy(isOn: false), target: hat)
        )
        hat.vacationSince = Date()
        XCTAssertThrowsError(try AutoSwitchOvertaken.requireStillWanted(decided, now: decided, target: hat))
    }
}
