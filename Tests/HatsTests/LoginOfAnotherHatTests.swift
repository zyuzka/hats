import XCTest
@testable import Hats

final class LoginOfAnotherHatTests: XCTestCase {
    private func createRig(_ ids: [String] = ["a", "b", "c"]) -> PollRig {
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

        return rig
    }

    private func says(_ id: String, address: String? = nil) -> ProfileFetch {
        .identity(TokenIdentity(
            email: address ?? "\(id)@example.com",
            accountUUID: "number-\(id)",
            organizationUUID: nil,
            organizationName: nil
        ))
    }

    private func minted(_ token: String, refresh: String, by rig: PollRig, lives: TimeInterval = 8 * 3600) -> Renewal {
        .renewed(RenewedLogin(
            accessToken: token,
            refreshToken: refresh,
            expiresAt: rig.now.addingTimeInterval(lives),
            refreshExpiresAt: nil,
            scopes: [],
            account: nil
        ))
    }

    private func stored(in rig: PollRig, of id: String) -> OAuthBlock? {
        rig.slots.contents[rig.slot(of: id)].flatMap { CredentialPayload(raw: $0).oauth }
    }

    private func questions(_ rig: PollRig, about token: String) -> Int {
        rig.slots.questionsAboutTheOwner.filter { $0 == token }.count
    }

    private func verdicts(_ rig: PollRig, of id: String) -> [String] {
        rig.lines.filter { $0.operation == "usage.loginOwner" && $0.details["hat"] == id }
            .compactMap { $0.details["verdict"] }
    }

    private func percent(_ rig: PollRig, _ id: String) -> Int? { rig.watch.readings[id]?.session?.percent }

    private func assertNeedsLogin(_ rig: PollRig, _ id: String, owner: String, line: UInt = #line) {
        XCTAssertNil(rig.watch.readings[id], line: line)
        XCTAssertEqual(rig.watch.troubles[id], .anothersLogin(owner), line: line)
        let row = rig.snapshot().rows.first { $0.id == id }
        XCTAssertEqual(row?.isSwitchable, false, "auto-switch passes over it", line: line)
        XCTAssertNotNil(row?.blocker, line: line)
        XCTAssertNotNil(rig.accounts.first { $0.id == id }?.authRefusedAt, line: line)
    }

    private let refusal = SwitchError.storedLoginIsAnothers("b@example.com", owner: "c@example.com")

    func testAnOrdinaryPollAsksOnceAboutEachToken() {
        let rig = createRig()

        rig.poll()
        rig.poll()

        XCTAssertEqual(rig.slots.questionsAboutTheOwner.sorted(), ["token-a", "token-b", "token-c"])
        XCTAssertEqual(rig.slots.questionsOnMain, 0)
        XCTAssertEqual(percent(rig, "a"), 10)
        XCTAssertEqual(rig.asks(for: "b"), 2)
        XCTAssertTrue(rig.lines.isEmpty, "\(rig.lines)")
    }

    func testTheLoginOfAnotherHatInAParkedSlotIsATroubleAndNoReading() {
        let rig = createRig()
        rig.store("old-b", of: "b")
        rig.answers["old-b"] = rig.used(33)
        rig.slots.profiles["old-b"] = says("b")
        rig.poll()
        XCTAssertEqual(percent(rig, "b"), 33)

        rig.store("token-c", of: "b")
        rig.poll()

        assertNeedsLogin(rig, "b", owner: "c@example.com")
        XCTAssertEqual(rig.asks(for: "c"), 2, "asked for its own hat only, once in each poll")
        XCTAssertEqual(percent(rig, "c"), 10)
        XCTAssertEqual(questions(rig, about: "token-c"), 1, "one question for two slots with one token")
        XCTAssertEqual(verdicts(rig, of: "b"), ["another hat's"])
        XCTAssertEqual(rig.lines.last { $0.operation == "usage.loginOwner" }?.details["ownerHat"], "c")

        rig.poll()

        assertNeedsLogin(rig, "b", owner: "c@example.com")
        XCTAssertEqual(verdicts(rig, of: "b").count, 1, "the journal is told once")
    }

    func testAnOwnerThatIsNoHatIsStillAnotherWhenTheHatHasANumber() {
        let rig = createRig()
        rig.slots.profiles["token-b"] = says("x")

        rig.poll()

        assertNeedsLogin(rig, "b", owner: "x@example.com")
        XCTAssertEqual(rig.asks(for: "b"), 0)
    }

    func testTheRememberedWeekIsNotShownBesideTheLoginOfAnother() {
        let week = WeekSighting(window: UsageWindow(used: 40, limit: 100, resetsAt: nil), isConfirmed: false)
        let hat = Account(id: "a", email: "a@example.com", browser: nil)
        func row(_ trouble: UsageTrouble) -> HatRowState {
            HatRowState(hat: hat, isWearing: false, usage: nil, usageTrouble: trouble, week: week)
        }

        XCTAssertNil(row(.anothersLogin("b@example.com")).weekSighting)
        XCTAssertNil(row(.anothersLogin("b@example.com")).week)
        XCTAssertNotNil(row(.parkedNeedsLogin).weekSighting)
    }

    func testAnExpiredLoginOfAKnownOwnerIsNotRenewed() {
        let rig = createRig()
        rig.store("token-c", of: "b")
        rig.poll()

        rig.store("token-c", of: "b", expired: true)
        rig.poll()

        assertNeedsLogin(rig, "b", owner: "c@example.com")
        XCTAssertTrue(rig.slots.renewals.isEmpty)
    }

    func testAnUnansweredQuestionChangesNothingAndIsAskedAgain() {
        let rig = createRig()
        rig.slots.profiles["token-b"] = .errored(500)

        rig.poll()

        XCTAssertEqual(percent(rig, "b"), 10)
        XCTAssertNil(rig.watch.troubles["b"])
        XCTAssertEqual(rig.lines.first?.details["reason"], "http 500")
        XCTAssertEqual(verdicts(rig, of: "b"), ["unknown"])

        rig.slots.profiles["token-b"] = says("c")
        rig.poll()

        XCTAssertEqual(questions(rig, about: "token-b"), 2)
        assertNeedsLogin(rig, "b", owner: "c@example.com")
    }

    func testAHatThatWaitsAsksNothingAboutItsOwner() {
        let rig = createRig()
        rig.answers["token-b"] = .errored(429)
        rig.slots.profiles["token-b"] = .errored(429)

        for _ in 1...6 { rig.poll() }

        XCTAssertEqual(rig.asks(for: "b"), 3)
        XCTAssertEqual(questions(rig, about: "token-b"), 3)
    }

    func testAnUnknownAddressSaysNothingAboutAHatWithoutANumber() {
        let rig = createRig()
        rig.accounts[1].identity = CLIIdentity(oauthAccount: [:], userID: "b")
        rig.slots.profiles["token-b"] = says("x")

        rig.poll()
        rig.poll()

        XCTAssertEqual(percent(rig, "b"), 10)
        XCTAssertNil(rig.watch.troubles["b"])
        XCTAssertEqual(verdicts(rig, of: "b"), ["no hat has this account"])
        XCTAssertEqual(questions(rig, about: "token-b"), 1)
    }

    func testAnAccountWhoseAddressChangedKeepsItsLogin() {
        let rig = createRig()
        rig.slots.profiles["token-b"] = says("b", address: "renamed@example.com")

        rig.poll()

        XCTAssertEqual(percent(rig, "b"), 10)
        XCTAssertNil(rig.watch.troubles["b"])
        XCTAssertTrue(rig.lines.isEmpty)
    }

    func testTheNumberGoesBeforeTheAddressAndTheAddressDecidesAmongEquals() {
        func hat(_ id: String, _ mail: String, _ number: String?) -> Account {
            var hat = Account(id: id, email: mail, browser: nil)
            hat.identity = CLIIdentity(oauthAccount: number.map { ["accountUuid": .string($0)] } ?? [:], userID: id)

            return hat
        }
        let said = TokenIdentity(email: "B@x.co", accountUUID: "1", organizationUUID: nil, organizationName: nil)
        func owner(_ hats: [Account]) -> String? { LoginOwners.findHat(named: said, among: hats)?.id }

        XCTAssertEqual(owner([hat("address", "b@x.co", nil), hat("number", "z@x.co", "1")]), "number")
        XCTAssertEqual(owner([hat("first", "z@x.co", "1"), hat("both", "b@x.co", "1")]), "both")
        XCTAssertEqual(owner([hat("other", "z@x.co", "2"), hat("address", "b@x.co", nil)]), "address")
        XCTAssertNil(owner([hat("other", "z@x.co", "2")]))
    }

    func testARenewalThatBringsTheLoginOfAnotherIsNotAReading() {
        let rig = createRig()
        rig.store("old", of: "b", expired: true)
        rig.slots.answer = minted("minted", refresh: "r-2", by: rig)
        rig.slots.profiles["minted"] = says("c")
        rig.answers["minted"] = rig.used(77)
        var recorded: [String] = []
        rig.watch.onRenewals = { recorded += $0.keys
            return Set($0.keys)
        }

        rig.poll()

        assertNeedsLogin(rig, "b", owner: "c@example.com")
        XCTAssertFalse(rig.asked.contains("minted"))
        XCTAssertEqual(stored(in: rig, of: "b")?.refreshToken, "r-2", "the only good copy of that login is kept")
        XCTAssertEqual(recorded, [], "its dates are not those of the hat")
    }

    func testALoginInTheTerminalMovesTheReadingToItsHat() {
        let rig = createRig()
        rig.poll()
        rig.answers["fresh-b"] = rig.used(80)
        rig.slots.profiles["fresh-b"] = says("b")
        rig.slots.contents[Slot.parked("a")] = rig.slots.contents[FakeSlots.live]
        rig.store("fresh-b", of: "a")
        var rereads = 0
        var live: String? = "a@example.com"
        rig.findHats = { [unowned rig] in ClaudeDoors.hatsForUsage(rig.accounts, live: live) }
        rig.whenTheNameIsReread = {
            XCTAssertTrue(Thread.isMainThread)
            rereads += 1
            live = "B@example.com"
        }

        rig.poll()

        XCTAssertEqual(rereads, 1)
        XCTAssertEqual(percent(rig, "b"), 80)
        XCTAssertEqual(percent(rig, "a"), 10, "read from its own slot")
        XCTAssertEqual(questions(rig, about: "fresh-b"), 1, "the repeated poll remembers the answer")
        XCTAssertEqual(rig.watch.liveCredential?.hat, "b")
    }

    func testANameThatCannotBeReadLeavesNobodyWorn() {
        let rig = createRig()
        rig.slots.contents[Slot.parked("a")] = rig.slots.contents[FakeSlots.live]
        rig.store("token-b", of: "a")
        rig.answers["token-b"] = rig.used(80)
        var live: String? = "a@example.com"
        rig.findHats = { [unowned rig] in ClaudeDoors.hatsForUsage(rig.accounts, live: live) }
        rig.whenTheNameIsReread = { live = nil }

        rig.poll()

        XCTAssertEqual(percent(rig, "a"), 10)
        XCTAssertEqual(percent(rig, "b"), 80)
        XCTAssertNil(rig.watch.liveCredential)
    }

    func testALiveLoginOfNoHatUnderAHatWithoutANumberRereadsTheName() {
        let rig = createRig()
        rig.accounts[0].identity = CLIIdentity(oauthAccount: [:], userID: "a")
        rig.store("token-x", of: "a")
        rig.answers["token-x"] = rig.used(70)
        rig.slots.profiles["token-x"] = says("x")
        var rereads = 0
        rig.whenTheNameIsReread = { rereads += 1 }

        rig.poll()

        XCTAssertEqual(rereads, 1)
        XCTAssertEqual(percent(rig, "a"), 70)
    }

    func testATornSwitchTellsThePersonAndShowsNoNumberAtTheWornHat() {
        let rig = createRig()
        rig.store("token-b", of: "a")
        rig.answers["token-b"] = rig.used(80)
        var rereads = 0
        rig.whenTheNameIsReread = { rereads += 1 }

        rig.poll()

        XCTAssertEqual(rereads, 1)
        XCTAssertNil(percent(rig, "a"), "the number is of the other account")
        XCTAssertEqual(percent(rig, "b"), 80)
        XCTAssertEqual(rig.watch.troubles["a"], .wornLoginIsAnothers("b@example.com", isAHat: true), "the person is told")
        XCTAssertNil(rig.accounts[0].authRefusedAt)
        XCTAssertEqual(verdicts(rig, of: "a"), ["another hat's"])
        XCTAssertEqual(rig.asks(for: "b"), 2, "once for the live slot, once for the parked one: no second poll")
    }

    func testWhatAPollOfAnotherSlotMetReachesItsRepeat() {
        let rig = createRig(["a", "b", "c", "d"])
        rig.answers["token-b"] = .errored(429)
        rig.answers["token-c"] = .refused(401)
        rig.store(
            "token-d",
            of: "d",
            expired: true
        )
        rig.slots.answer = .needsLogin
        var landings = 0
        var comparisons = 0
        rig.watch.getStanding = { _, _ in
            comparisons += 1
            return comparisons <= 2 ? .elsewhere : .same
        }
        rig.watch.syncTheShownLogin = { done in
            landings += 1
            done(true)
        }

        rig.poll()

        XCTAssertEqual(landings, 1)
        XCTAssertEqual(
            rig.asks(for: "a"),
            2,
            "the repeat asks for the worn hat"
        )
        XCTAssertEqual(
            rig.asks(for: "b"),
            1,
            "the wait reached the repeat"
        )
        XCTAssertEqual(rig.slots.renewals.count, 1)
        XCTAssertTrue(rig.watch.deadWhileParked.contains("d"))
        XCTAssertTrue(rig.watch.refusedWhileParked.contains("c"))
    }

    func testARenewalThatASwitchHoldsRaisesNoWaitAndIsNoDeadLogin() {
        let rig = createRig()
        rig.store(
            "token-b",
            of: "b",
            expired: true
        )
        XCTAssertTrue(rig.watch.renewals.hasClaimed("refresh-b"))

        for _ in 1...2 { rig.poll() }

        XCTAssertEqual(rig.watch.troubles["b"], .renewalSkipped("a switch is using this login"))
        XCTAssertEqual(rig.watch.backoff, RenewalBackoff())
        XCTAssertFalse(rig.watch.deadWhileParked.contains("b"))
        rig.watch.renewals.endTheClaim(of: "refresh-b")
        rig.poll()
        XCTAssertEqual(rig.slots.renewals.count, 1)
    }

    func testANameThatMovedDuringThePollIsNotReadAgain() {
        let rig = createRig()
        rig.store("token-b", of: "a")
        var rereads = 0
        rig.whenTheNameIsReread = { rereads += 1 }
        rig.whenAsked = { [unowned rig] _ in
            rig.whenAsked = { _ in }
            DispatchQueue.main.sync { rig.putOn("c") }
        }

        rig.poll()

        XCTAssertEqual(rereads, 0)
    }

    private func createRigThatWantsB() -> PollRig {
        let rig = createRig()
        rig.answers["token-a"] = rig.used(99)
        rig.slots.profiles["token-b"] = nil
        rig.poll()
        XCTAssertEqual(rig.outcome().wearsHat, "b")

        return rig
    }

    func testARefusedAutoSwitchMarksTheHatAndTheNextPollChoosesAnother() {
        let rig = createRigThatWantsB()

        XCTAssertEqual(rig.watch.setRefusal(of: "b", after: refusal), .marked)

        assertNeedsLogin(rig, "b", owner: "c@example.com")
        XCTAssertTrue(rig.lines.contains { $0.operation == "usage.trouble" && $0.details["hat"] == "b" })
        XCTAssertEqual(rig.watch.setRefusal(of: "b", after: refusal), .markedAgain)
        rig.poll(after: 1, from: .outOfBand)
        XCTAssertEqual(rig.outcome().wearsHat, "c")
    }

    func testOnlyThatRefusalMarksTheHat() {
        let rig = createRigThatWantsB()

        XCTAssertEqual(rig.watch.setRefusal(of: "b", after: SwitchError.liveChangedDuringTheCheck), .notMarked)
        XCTAssertFalse(rig.lines.contains { $0.operation == "usage.refusalNotMarked" })
        for id in ["nobody", "a"] {
            XCTAssertEqual(rig.watch.setRefusal(of: id, after: refusal), .notMarked)
            XCTAssertEqual(rig.lines.last?.operation, "usage.refusalNotMarked")
            XCTAssertEqual(rig.lines.last?.details["hat"], id)
        }
        XCTAssertEqual(percent(rig, "a"), 99, "a worn hat keeps its reading")

        XCTAssertNil(rig.watch.troubles["b"])
    }

    func testARefusalIsMarkedThenDrawnThenPolledOnce() {
        for (error, mark, expected) in [
            (refusal, nil, ["mark", "redraw", "name", "poll"]),
            (refusal, RefusalMark.markedAgain, ["mark", "redraw", "name"]),
            (SwitchError.liveChangedDuringTheCheck, nil, ["mark", "redraw", "name"]),
        ] as [(Error, RefusalMark?, [String])] {
            let rig = createRigThatWantsB()
            var steps: [String] = []
            let flow = SwitchRefusalFlow(
                mark: {
                    steps.append("mark")
                    return mark ?? rig.watch.setRefusal(of: $0, after: $1)
                },
                redraw: { steps.append("redraw") },
                readTheNameAgain: { done in
                    steps.append("name")
                    done()
                },
                poll: { steps.append("poll") }
            )

            flow.take(error, of: "b")

            XCTAssertEqual(steps, expected)
        }
    }

    func testBothSwitchesAndTheStoreAreConnected() throws {
        for (file, line) in [
            ("AppDelegate+AutoSwitch.swift", "refused: { [self] in createRefusalFlow(polling: .outOfBand).take($0, of: $1) }"),
            ("AppDelegate+HandWear.swift", "createRefusalFlow(polling: .person).take(error, of: id)"),
            ("main.swift", "usage.knownHats = { [weak self] in self?.store.claudeHats ?? [] }"),
            ("main.swift", "usage.noteTheRenewalsLostAtTheQuit()"),
            ("AppDelegate+Redraw.swift", "weekly.forget(usage.parkedHatsWithAnothersLogin)"),
            ("AppDelegate+Redraw.swift", "usage.freshInTheLastPoll.subtracting(usage.hatsWithAnothersLogin)"),
            ("AccountStore.swift", "AccountStore(renewals: .shared, "),
            ("AutoSwitchWatch.swift", "var renewals = HeldRenewals.shared"),
            ("ShownLoginDesk.swift", "usage.syncTheShownLogin = { [weak self] done in"),
            ("SwitchRefusal.swift", "readTheNameAgain: { [weak self] in self?.shownLogin.readAgain(then: $0) }"),
        ] {
            XCTAssertTrue(try source(file).contains(line), line)
        }
    }

    func testAPollInFlightDoesNotUndoTheRefusal() {
        for knowsTheOwner in [false, true] {
            let rig = createRigThatWantsB()
            if knowsTheOwner {
                rig.slots.profiles["token-b"] = says("b")
                rig.poll()
            }
            rig.whenAsked = { [unowned rig] token in
                guard token == "token-b" else { return }
                rig.whenAsked = { _ in }
                DispatchQueue.main.sync {
                    XCTAssertEqual(rig.watch.setRefusal(of: "b", after: self.refusal), .marked)
                }
            }

            rig.poll()

            assertNeedsLogin(rig, "b", owner: "c@example.com")
            XCTAssertEqual(rig.outcome().wearsHat, "c")
            let asked = questions(rig, about: "token-b")
            rig.poll()
            XCTAssertEqual(questions(rig, about: "token-b"), asked + 1, "the answer from before was forgotten")
        }
    }

    func testTheMarkStaysWhileTheTokenIsTheSameAndNobodyAnswers() {
        let rig = createRigThatWantsB()
        XCTAssertEqual(rig.watch.setRefusal(of: "b", after: refusal), .marked)
        let asked = rig.asks(for: "b")

        rig.poll()
        rig.store("token-b", of: "b", expired: true)
        rig.poll()

        assertNeedsLogin(rig, "b", owner: "c@example.com")
        XCTAssertEqual(rig.asks(for: "b"), asked)
        XCTAssertTrue(rig.slots.renewals.isEmpty)
    }

    func testAnAnswerThatTheLoginIsItsOwnEndsTheMark() {
        let rig = createRigThatWantsB()
        XCTAssertEqual(rig.watch.setRefusal(of: "b", after: refusal), .marked)
        rig.slots.profiles["token-b"] = says("b")

        rig.poll()
        rig.poll()

        XCTAssertNil(rig.watch.troubles["b"])
        XCTAssertEqual(percent(rig, "b"), 10)
        XCTAssertTrue(rig.snapshot().rows[1].isSwitchable)
    }

    func testARefusalAgainstARememberedAnswerAsksAgainAndASecondOneMarksWithoutAPoll() {
        let rig = createRig()
        rig.poll()

        XCTAssertEqual(rig.watch.setRefusal(of: "b", after: refusal), .marked)
        rig.poll()
        XCTAssertEqual(questions(rig, about: "token-b"), 2)
        XCTAssertNil(rig.watch.troubles["b"])
        XCTAssertEqual(percent(rig, "b"), 10)

        XCTAssertEqual(rig.watch.setRefusal(of: "b", after: refusal), .markedAgain)
        assertNeedsLogin(rig, "b", owner: "c@example.com")
        rig.slots.profiles["token-b"] = nil
        rig.poll()
        assertNeedsLogin(rig, "b", owner: "c@example.com")
    }

    func testANewLoginEndsTheMark() {
        let rig = createRigThatWantsB()
        XCTAssertEqual(rig.watch.setRefusal(of: "b", after: refusal), .marked)
        rig.poll()

        rig.store("new-b", of: "b")
        rig.answers["new-b"] = rig.used(20)
        rig.poll()

        XCTAssertEqual(percent(rig, "b"), 20)
        XCTAssertNil(rig.watch.troubles["b"])
        XCTAssertTrue(rig.snapshot().rows[1].isSwitchable)
        XCTAssertTrue(rig.watch.memory.refused.isEmpty)
    }

    func testAnswersAboutTokensNoLongerSeenAreForgotten() {
        let rig = createRig()
        rig.poll()

        rig.store("new-b", of: "b")
        rig.poll()

        XCTAssertNil(rig.watch.memory.owners.getIdentity(of: SeenLogin(token: "token-b", isWorn: false)))
        XCTAssertNotNil(rig.watch.memory.owners.getIdentity(of: SeenLogin(token: "token-c", isWorn: false)))
    }

    private func createRigWithARenewal(of token: String = "minted", lives: TimeInterval = 8 * 3600) -> PollRig {
        let rig = createRig()
        rig.store("old", of: "b", expired: true)
        rig.slots.answer = minted(token, refresh: "r-2", by: rig, lives: lives)
        rig.slots.profiles[token] = says("b")
        rig.answers[token] = rig.used(44)

        return rig
    }

    func testARenewalThatWasNotStoredIsWrittenByTheNextPollWithoutASecondExchange() {
        let slot = Slot.parked("b")
        let failures: [(String, (FakeSlots) -> Void, (FakeSlots) -> Void)] = [
            ("the write is refused", { $0.writeFailures = [slot] }, { $0.writeFailures = [] }),
            ("the write does not take", { $0.swallowsWrites = true }, { $0.swallowsWrites = false }),
        ]
        for (name, fail, heal) in failures {
            let rig = createRigWithARenewal()
            fail(rig.slots)
            for _ in 1...4 { rig.poll() }
            XCTAssertEqual(rig.slots.renewals.count, 1, name)
            XCTAssertEqual(rig.slots.writes.count, 4, "every poll tries the write — \(name)")
            XCTAssertNil(rig.watch.readings["b"], name)
            XCTAssertNotNil(rig.watch.troubles["b"], name)
            XCTAssertEqual(logged("renew.notStored", in: rig).count, 4, name)
            XCTAssertEqual(logged("renew.held", in: rig).map { $0["stored"] }, ["false"], name)

            heal(rig.slots)
            rig.poll()

            XCTAssertEqual(rig.slots.renewals.count, 1, name)
            XCTAssertEqual(stored(in: rig, of: "b")?.accessToken, "minted", name)
            XCTAssertEqual(percent(rig, "b"), 44, name)
            XCTAssertNil(rig.watch.troubles["b"], name)
            XCTAssertTrue(rig.watch.renewals.isEmpty, name)
        }
    }

    private func logged(_ operation: String, in rig: PollRig) -> [[String: String]] {
        rig.slots.logged.filter { $0.operation == operation }.map(\.details)
    }

    private func breakReads(
        of service: String,
        in rig: PollRig,
        afterTheWrite: Bool = false
    ) {
        let makeWorld = rig.watch.makeWorld
        var isFirst = true
        func fail(_ rig: PollRig) {
            if isFirst { rig.slots.readFailures = [service] }
            isFirst = false
        }
        rig.watch.makeWorld = { [unowned rig] in
            var world = makeWorld($0)
            let (renew, write) = (world.renew, world.write)
            world.renew = {
                if !afterTheWrite { fail(rig) }
                return renew($0, $1)
            }
            world.write = {
                try write($0, $1)
                if afterTheWrite { fail(rig) }
            }
            return world
        }
    }

    func testARenewalIsHeldWhenAReadAfterItFails() {
        let slot = Slot.parked("b")
        let cases: [(name: String, service: String, afterTheWrite: Bool, writesBefore: Int)] = [
            ("the live slot before the write", FakeSlots.live, false, 0),
            ("the slot before the write", slot, false, 0),
            ("the slot after the write", slot, true, 1),
        ]
        for (name, service, afterTheWrite, writesBefore) in cases {
            let rig = createRigWithARenewal()
            var recorded: [String] = []
            rig.watch.onRenewals = { recorded += $0.keys
                return Set($0.keys)
            }
            breakReads(of: service, in: rig, afterTheWrite: afterTheWrite)
            rig.poll()
            XCTAssertEqual(rig.watch.renewals.findUnwrittenSlots(), [Slot.parked("b")], name)
            XCTAssertEqual(rig.slots.writes.count, writesBefore, name)
            XCTAssertEqual(recorded, [], name)

            rig.slots.readFailures = []
            rig.poll()

            XCTAssertEqual(rig.slots.renewals.count, 1, name)
            XCTAssertEqual(rig.slots.writes.count, 1, "a write that landed is not repeated — \(name)")
            XCTAssertEqual(percent(rig, "b"), 44, name)
            XCTAssertEqual(recorded, ["b"], "the account learns the new dates — \(name)")
            XCTAssertEqual(logged("renew.notStored", in: rig).count, 1, name)
            XCTAssertEqual(logged("renew.heldFoundStored", in: rig).count, writesBefore, name)
            XCTAssertEqual(logged("renew.heldDropped", in: rig), [], name)
            XCTAssertTrue(rig.watch.renewals.isEmpty, name)
        }
    }

    func testAHeldRenewalSurvivesAPollThatIsThrownAway() {
        let rig = createRigWithARenewal()
        rig.slots.writeFailures = [Slot.parked("b")]
        rig.whenAsked = { [unowned rig] token in
            guard token == "token-c" else { return }
            rig.whenAsked = { _ in }
            DispatchQueue.main.sync { rig.putOn("c") }
        }

        rig.poll()

        XCTAssertEqual(rig.slots.renewals.count, 1)
        XCTAssertEqual(rig.slots.writes.count, 2)
    }

    func testAHeldRenewalIsDroppedWhenTheSlotCarriesAnotherLogin() {
        for contents in [credential(access: "new-b", expiresAt: nil, refresh: "r-new"), nil] {
            let rig = createRigWithARenewal()
            rig.slots.writeFailures = [Slot.parked("b")]
            rig.poll()
            rig.slots.writeFailures = []
            rig.slots.contents[Slot.parked("b")] = contents

            rig.poll()

            XCTAssertEqual(rig.slots.contents[Slot.parked("b")], contents)
            XCTAssertEqual(logged("renew.heldDropped", in: rig), [[
                "reason": contents == nil ? "the slot is empty" : "the slot carries another login",
                "slot": Slot.parked("b"),
            ]])
            XCTAssertEqual(rig.slots.writes.count, 1)
            XCTAssertTrue(rig.watch.renewals.isEmpty)
        }
    }

    func testAHeldRenewalWhoseTokenExpiredIsStoredAndRenewedWithTheNewToken() {
        let rig = createRigWithARenewal(lives: 60)
        rig.slots.writeFailures = [Slot.parked("b")]
        rig.poll()
        XCTAssertEqual(rig.slots.renewals.map(\.refreshToken), ["refresh-b"])
        rig.slots.writeFailures = []
        rig.slots.answer = minted("second", refresh: "r-3", by: rig)
        rig.slots.profiles["second"] = says("b")
        rig.answers["second"] = rig.used(55)

        rig.now = rig.now.addingTimeInterval(600)
        rig.poll()

        XCTAssertEqual(rig.slots.renewals.map(\.refreshToken), ["refresh-b", "r-2"])
        XCTAssertEqual(stored(in: rig, of: "b")?.refreshToken, "r-3")
        XCTAssertEqual(percent(rig, "b"), 55)
    }

    func testOneRefreshTokenInTwoSlotsIsNotExchangedTwiceWhileItsAnswerIsHeld() {
        let rig = createRigWithARenewal()
        rig.slots.contents[Slot.parked("c")] = rig.slots.contents[Slot.parked("b")]
        rig.slots.writeFailures = [Slot.parked("b")]

        rig.poll()

        XCTAssertEqual(rig.slots.renewals.count, 1)
        XCTAssertEqual(stored(in: rig, of: "c")?.accessToken, "minted")
        assertNeedsLogin(rig, "c", owner: "b@example.com")
        rig.slots.writeFailures = []
        rig.poll()
        XCTAssertEqual(rig.slots.renewals.count, 1)
        XCTAssertEqual(percent(rig, "b"), 44)
    }

    func testOneStoredRenewalReachesEverySlotWithItsTokenInBothOrders() {
        for order in [["a", "b", "c"], ["a", "c", "b"]] {
            let rig = createRigWithARenewal()
            rig.accounts = order.compactMap { id in rig.accounts.first { $0.id == id } }
            rig.slots.contents[Slot.parked("c")] = rig.slots.contents[Slot.parked("b")]
            var recorded: Set<String> = []
            rig.watch.onRenewals = { recorded.formUnion($0.keys)
                return Set($0.keys)
            }

            rig.poll()
            rig.poll()

            XCTAssertEqual(rig.slots.renewals.count, 1, "\(order)")
            for id in ["b", "c"] {
                XCTAssertEqual(stored(in: rig, of: id)?.refreshToken, "r-2", "\(order) \(id)")
            }
            XCTAssertEqual(percent(rig, "b"), 44, "\(order)")
            assertNeedsLogin(rig, "c", owner: "b@example.com")
            XCTAssertEqual(recorded, ["b"], "\(order)")
            XCTAssertTrue(rig.watch.renewals.isEmpty, "\(order)")
            XCTAssertEqual(logged("renew.heldDropped", in: rig), [], "\(order)")
        }
    }

    func testARenewalWaitsForASlotPolledBeforeItAndForOneThatDidNotAnswer() {
        let rig = createRig()
        rig.store("token-c", of: "b")
        rig.poll()
        assertNeedsLogin(rig, "b", owner: "c@example.com")
        let expired = credential(
            access: "token-c",
            expiresAt: milliseconds(rig.now.addingTimeInterval(-60)),
            refresh: "refresh-c"
        )
        rig.slots.contents[Slot.parked("b")] = expired
        rig.slots.contents[Slot.parked("c")] = expired
        rig.slots.answer = minted("minted", refresh: "r-2", by: rig)
        rig.slots.profiles["minted"] = says("c")
        rig.answers["minted"] = rig.used(44)

        rig.poll()
        XCTAssertEqual(stored(in: rig, of: "c")?.refreshToken, "r-2")
        rig.slots.readFailures = [Slot.parked("b")]
        rig.poll()
        XCTAssertEqual(rig.watch.renewals.findUnwrittenSlots(), [Slot.parked("b")])
        rig.slots.readFailures = []
        rig.poll()

        XCTAssertEqual(stored(in: rig, of: "b")?.refreshToken, "r-2")
        XCTAssertEqual(rig.slots.renewals.count, 1)
        XCTAssertTrue(rig.watch.renewals.isEmpty)
    }

    func testAnAnswerThatCannotBeWrittenIsNotHeld() {
        let rig = createRigWithARenewal(lives: 1e30)

        rig.poll()

        XCTAssertEqual(rig.watch.troubles["b"], .renewalFailed("the credential could not be rewritten"))
        XCTAssertTrue(rig.watch.renewals.isEmpty)
        rig.slots.answer = minted("minted", refresh: "r-2", by: rig)
        rig.poll()
        XCTAssertEqual(percent(rig, "b"), 44)
    }

    func testAnOrdinaryRenewalIsNotSaidToBeHeld() {
        let rig = createRigWithARenewal()

        rig.poll()

        XCTAssertEqual(percent(rig, "b"), 44)
        XCTAssertEqual(logged("renew.held", in: rig), [])
    }

    func testASlotThatReallyCarriesTheTokenIsNamedAndIsNoTargetUntilItIsWritten() {
        let rig = createRig()
        rig.store("token-c", of: "b")
        rig.poll()
        for id in ["b", "c"] {
            rig.slots.contents[Slot.parked(id)] = credential(
                access: "token-c",
                expiresAt: milliseconds(rig.now.addingTimeInterval(-60)),
                refresh: "refresh-c"
            )
        }
        rig.slots.answer = minted("minted", refresh: "r-2", by: rig)
        rig.slots.profiles["minted"] = says("c")

        rig.poll()

        XCTAssertEqual(logged("renew.held", in: rig).map { $0["slots"] }, [Slot.parked("b")])
        XCTAssertEqual(rig.watch.renewals.findUnwrittenSlots(), [Slot.parked("b")])
    }

    func testAHatWhoseRenewedLoginIsNotStoredIsNoTarget() {
        let rig = createRig()
        rig.answers["token-a"] = rig.used(99)
        rig.poll()
        XCTAssertEqual(rig.outcome().wearsHat, "b")
        rig.store("old", of: "b", expired: true)
        rig.slots.answer = minted("minted", refresh: "r-2", by: rig)
        rig.slots.profiles["minted"] = says("b")
        rig.answers["minted"] = rig.used(10)
        rig.slots.writeFailures = [Slot.parked("b")]

        rig.poll()

        XCTAssertEqual(percent(rig, "b"), 10, "its earlier number is kept, and still it is passed over")
        XCTAssertEqual(rig.outcome().wearsHat, "c")
        rig.slots.writeFailures = []
        rig.poll()
        XCTAssertEqual(rig.outcome().wearsHat, "b")
    }

    func testARereadNameHandsTheWaitsOfTheDiscardedPollToTheRepeat() {
        let rig = createRig()
        rig.slots.contents[Slot.parked("a")] = rig.slots.contents[FakeSlots.live]
        rig.store("fresh-b", of: "a")
        rig.slots.profiles["fresh-b"] = says("b")
        rig.answers["fresh-b"] = .errored(429)
        rig.answers["token-c"] = .errored(429)
        var live = "a@example.com"
        rig.findHats = { [unowned rig] in ClaudeDoors.hatsForUsage(rig.accounts, live: live) }
        rig.whenTheNameIsReread = { live = "b@example.com" }

        rig.poll()

        XCTAssertEqual(rig.asked.filter { $0 == "fresh-b" }.count, 1, "the worn login waits under its new hat")
        XCTAssertEqual(rig.asks(for: "c"), 1)
        XCTAssertEqual(rig.watch.troubles["c"], .fetchFailed("http 429"))
        XCTAssertEqual(rig.watch.troubles["b"], .fetchFailed("http 429"))
        XCTAssertEqual(percent(rig, "a"), 10)
    }

    func testTheWeekOfAHatWithTheLoginOfAnotherIsForgotten() {
        let rig = createRig()
        rig.store("token-c", of: "b")
        rig.poll()
        XCTAssertEqual(rig.watch.hatsWithAnothersLogin, ["b"])
        XCTAssertEqual(rig.watch.parkedHatsWithAnothersLogin, ["b"])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("week-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var record = WeeklyRecord(url: url)
        let week = UsageReading(session: nil, weekly: UsageWindow(used: 40, limit: 100, resetsAt: nil))
        _ = record.noteAPoll(["b": week, "c": week], fresh: ["b", "c"], liveIDs: ["b", "c"])

        record.forget(rig.watch.parkedHatsWithAnothersLogin)
        XCTAssertEqual(record.noteAPoll([:], fresh: [], liveIDs: ["b", "c"]), .written)

        XCTAssertEqual(Array(WeeklyRecord(url: url).memory.hats.keys), ["c"], "also after a restart")
        rig.store("new-b", of: "b", expired: true)
        rig.slots.answer = .failed("http 500")
        rig.poll()
        XCTAssertEqual(rig.watch.hatsWithAnothersLogin, [], "nobody can be asked about it, and it is another login")
    }

    func testTheWornHatOfATornSwitchKeepsItsOwnWeekAndTakesNoOther() {
        let rig = createRig()
        rig.store("token-b", of: "a")

        rig.poll()

        XCTAssertEqual(rig.watch.hatsWithAnothersLogin, ["a"], "its reading is not remembered")
        XCTAssertEqual(rig.watch.parkedHatsWithAnothersLogin, [], "and its own week is not forgotten")
    }

    private func createTornRig(knowingTheOwner: Bool) -> PollRig {
        let rig = createRig()
        rig.slots.contents[Slot.parked("a")] = rig.slots.contents[FakeSlots.live]
        rig.store("live-b", of: "a")
        rig.answers["live-b"] = rig.used(20)
        rig.slots.profiles["live-b"] = knowingTheOwner ? says("b") : nil
        rig.poll()
        XCTAssertEqual(percent(rig, "a"), knowingTheOwner ? nil : 20)
        rig.answers["live-b"] = rig.used(99)

        return rig
    }

    private func assertHasNoRoomOfAnother(_ rig: PollRig, _ name: String) {
        XCTAssertNil(rig.watch.readings["a"], name)
        XCTAssertNil(rig.watch.readAt["a"], name)
        XCTAssertNil(rig.watch.getRoomSeenAt("a"), name)
        XCTAssertEqual(percent(rig, "b"), 99, name)
        XCTAssertEqual(rig.outcome().wearsHat, "c", "a is not chosen for the room of b — \(name)")
    }

    func testTheUsageOfAnotherAccountDoesNotEndTheKnowledgeThatAHatHasNoLimits() {
        for knowsTheOwner in [true, false] {
            let rig = createRig(["a", "b"])
            rig.answers["token-a"] = .reading(.withoutLimits)
            rig.poll()
            rig.slots.contents[Slot.parked("a")] = rig.slots.contents[FakeSlots.live]
            rig.store("live-b", of: "a")
            rig.answers["live-b"] = rig.used(20)
            rig.slots.profiles["live-b"] = knowsTheOwner ? says("b") : .errored(500)
            rig.poll()
            XCTAssertEqual(percent(rig, "a"), knowsTheOwner ? nil : 20)

            rig.slots.profiles["live-b"] = says("b")
            rig.answers["live-b"] = rig.used(99)
            rig.answers["token-a"] = .errored(429)
            rig.whenTheNameIsReread = { [unowned rig] in rig.worn = "b" }
            rig.poll()

            XCTAssertEqual(percent(rig, "b"), 99)
            XCTAssertNil(percent(rig, "a"))
            XCTAssertNil(rig.outcome().wearsHat, "a may be charged for what it uses — \(knowsTheOwner)")
        }
    }

    func testTheAnswerOfAnotherAccountWithoutLimitsSaysNothingAboutTheHat() {
        let rig = createRig(["a", "b"])
        rig.slots.contents[Slot.parked("a")] = rig.slots.contents[FakeSlots.live]
        rig.store("live-b", of: "a")
        rig.answers["live-b"] = .reading(.withoutLimits)
        rig.slots.profiles["live-b"] = says("b")

        rig.poll()

        XCTAssertFalse(rig.watch.withoutLimits.ids.contains("a"))
    }

    func testAHatKnownToHaveNoLimitsIsNoChoiceWithTheNumberOfTheOtherAccount() {
        let rig = createRig(["a", "b"])
        rig.answers["token-a"] = .reading(.withoutLimits)
        rig.poll()
        rig.store("token-b", of: "a")
        rig.answers["token-b"] = rig.used(89)

        rig.poll()

        XCTAssertNil(percent(rig, "a"))
        XCTAssertEqual(rig.watch.withoutLimits.adding(to: rig.watch.readings)["a"], .withoutLimits)
    }

    func testAnUnknownAccountWithoutLimitsSaysNothingAboutAHatWithoutANumber() {
        let rig = createRig()
        rig.accounts[1].identity = CLIIdentity(oauthAccount: [:], userID: "b")
        rig.slots.profiles["token-b"] = says("x")
        rig.answers["token-b"] = .reading(.withoutLimits)

        rig.poll()

        XCTAssertEqual(verdicts(rig, of: "b"), ["no hat has this account"])
        XCTAssertFalse(rig.watch.withoutLimits.ids.contains("b"))
    }

    func testAWornHatWithANewLoginLosesTheNumberOfTheOtherAccount() {
        let rig = createTornRig(knowingTheOwner: true)
        rig.store("new-a", of: "a")
        rig.answers["new-a"] = .errored(429)

        rig.poll()

        XCTAssertNil(rig.watch.readings["a"])
        XCTAssertNil(rig.watch.readAt["a"])
    }

    func testAHatTakenOffLosesTheNumberOfTheOtherAccountWhenItsOwnRequestFails() {
        let failures: [(String, (PollRig) -> Void)] = [
            ("429", { $0.answers["token-a"] = .errored(429) }),
            ("no network", { $0.answers["token-a"] = .unreachable }),
            ("the renewal", { $0.slots.contents[Slot.parked("a")] = credential(expiresAt: 1000) }),
            ("a silent keychain", { $0.slots.silentReads = [Slot.parked("a")] }),
        ]
        for (name, fail) in failures {
            let rig = createTornRig(knowingTheOwner: true)
            fail(rig)
            rig.worn = "b"

            rig.poll()

            assertHasNoRoomOfAnother(rig, name)
        }
    }

    func testTheSameNumberIsLostThroughADiscardedPoll() {
        for knowsTheOwner in [true, false] {
            let rig = createTornRig(knowingTheOwner: knowsTheOwner)
            rig.slots.profiles["live-b"] = says("b")
            rig.answers["token-a"] = .errored(429)
            rig.whenTheNameIsReread = { [unowned rig] in rig.worn = "b" }

            rig.poll()

            assertHasNoRoomOfAnother(rig, "\(knowsTheOwner)")
        }
    }

    func testAnOwnNumberIsKeptWhenTheOtherLoginWasSeenOnlyByTheDiscardedPoll() {
        let rig = createRig(["a", "b"])
        rig.poll()
        rig.slots.contents[Slot.parked("a")] = rig.slots.contents[FakeSlots.live]
        rig.store("live-b", of: "a")
        rig.slots.profiles["live-b"] = says("b")
        rig.answers["token-a"] = .errored(429)
        rig.whenTheNameIsReread = { [unowned rig] in rig.worn = "b" }

        rig.poll()

        XCTAssertEqual(percent(rig, "a"), 10)
    }

    func testAMarkNeverHidesTheUsageOfTheWornHat() {
        let rig = createRigThatWantsB()
        XCTAssertEqual(rig.watch.setRefusal(of: "b", after: refusal), .marked)
        rig.putOn("b")

        rig.poll()

        XCTAssertEqual(percent(rig, "b"), 10)
        XCTAssertNil(rig.watch.troubles["b"])
        var world = rig.slots.world(now: rig.now)
        world.memory = rig.watch.memory
        world.memory.hats = rig.accounts
        for (isWorn, owner) in [(true, nil), (false, "c@example.com")] as [(Bool, String?)] {
            var batch = UsagePollBatch()
            XCTAssertEqual(AutoSwitchWatch.findAnotherOwner(
                of: SeenLogin(token: "token-b", isWorn: isWorn),
                askingWith: nil,
                for: ("b", isWorn),
                in: &batch,
                world: world
            ), owner)
        }
    }

    func testADeadLoginMetByADiscardedPollIsNoTargetForTheRepeat() {
        for isRefusedAtTheRenewal in [true, false] {
            let rig = createRig()
            rig.poll()
            rig.slots.contents[Slot.parked("a")] = rig.slots.contents[FakeSlots.live]
            rig.store("fresh-b", of: "a")
            rig.slots.profiles["fresh-b"] = says("b")
            rig.answers["fresh-b"] = rig.used(99)
            rig.answers["token-a"] = rig.used(99)
            rig.slots.answer = .needsLogin
            if isRefusedAtTheRenewal {
                rig.store("token-c", of: "c", expired: true)
            } else {
                rig.answers["token-c"] = .refused(401)
            }
            var live = "a@example.com"
            rig.findHats = { [unowned rig] in ClaudeDoors.hatsForUsage(rig.accounts, live: live) }
            rig.whenTheNameIsReread = { [unowned rig] in
                live = "b@example.com"
                rig.worn = "b"
            }

            rig.poll()

            guard isRefusedAtTheRenewal else {
                XCTAssertEqual(rig.watch.refusedWhileParked, ["c"])
                XCTAssertEqual(percent(rig, "c"), 10, "a refused question keeps the earlier number")
                continue
            }
            XCTAssertNil(rig.outcome().wearsHat)
            XCTAssertEqual(rig.slots.renewals.count, 1, "the repeat did not ask")
            XCTAssertEqual(rig.watch.deadWhileParked, ["c"])
            XCTAssertNil(percent(rig, "c"))
            XCTAssertFalse(rig.snapshot().rows[2].isSwitchable)
        }
    }

    func testTheWarningNamesTheRenewedLoginWhenTheOnlyOtherHatWaitsForIt() throws {
        let rig = createRig(["a", "b"])
        rig.answers["token-a"] = rig.used(99)
        rig.poll()
        rig.store("old", of: "b", expired: true)
        rig.slots.answer = minted("minted", refresh: "r-2", by: rig)
        rig.slots.writeFailures = [Slot.parked("b")]
        rig.poll()
        let world = AutoSwitchWorld.of(snapshot: rig.snapshot(), watch: rig.watch, from: .aPollLanded)

        let holding = AutoSwitchEngine.reasonForHolding(policy: rig.policy, world: world, at: rig.now)

        XCTAssertEqual(rig.outcome().decision, .hold)
        XCTAssertEqual(holding, .hatsWaitForARenewedLogin)
        let warning = try XCTUnwrap(AutoSwitchWarning.of(
            decision: .hold,
            holding: holding,
            blindness: world.blindness,
            onVacation: []
        ))
        XCTAssertEqual(warning.menuBarLabel, HatsCopy.aRenewedLoginIsNotSavedAloud)
        let text = warning.text(hat: "Work", now: rig.now).1
        XCTAssertTrue(text.contains("renewed login of another hat is not saved yet"), text)
        XCTAssertFalse(text.contains("keychain"), text)
    }

    func testARenewedLoginLostAtTheQuitIsWritten() {
        let rig = createRigWithARenewal()
        rig.watch.noteTheRenewalsLostAtTheQuit()
        XCTAssertTrue(rig.lines.isEmpty)
        rig.slots.writeFailures = [Slot.parked("b")]
        rig.poll()

        rig.watch.noteTheRenewalsLostAtTheQuit()

        XCTAssertEqual(rig.lines.last?.operation, "renew.heldDropped")
        XCTAssertEqual(rig.lines.last?.details, [
            "reason": "Hats quit before it was stored",
            "slot": Slot.parked("b"),
        ])
    }

    func testAHeldRenewalLeavesWithItsHat() {
        let rig = createRigWithARenewal()
        rig.slots.writeFailures = [Slot.parked("b")]
        rig.poll()

        rig.accounts.remove(at: 1)
        rig.poll()

        XCTAssertTrue(rig.watch.renewals.isEmpty)
        XCTAssertEqual(rig.lines.filter { $0.operation == "renew.heldDropped" }.map(\.details), [[
            "reason": "the hat is gone",
            "slot": Slot.parked("b"),
        ]])
    }

    private func source(_ name: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/Hats/\(name)"),
            encoding: .utf8
        )
    }
}
