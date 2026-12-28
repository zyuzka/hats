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
        rig.whenTheNameIsReread = { [unowned rig] in
            XCTAssertTrue(Thread.isMainThread)
            rereads += 1
            rig.worn = "b"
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
        rig.whenTheNameIsReread = { [unowned rig] in rig.worn = "" }

        rig.poll()

        XCTAssertEqual(percent(rig, "a"), 10)
        XCTAssertEqual(percent(rig, "b"), 80)
        XCTAssertNil(rig.watch.liveCredential)
    }

    func testATornSwitchKeepsTheReadingAtTheWornHat() {
        let rig = createRig()
        rig.store("token-b", of: "a")
        rig.answers["token-b"] = rig.used(80)
        var rereads = 0
        rig.whenTheNameIsReread = { rereads += 1 }

        rig.poll()

        XCTAssertEqual(rereads, 1)
        XCTAssertEqual(percent(rig, "a"), 80)
        XCTAssertNil(rig.watch.troubles["a"])
        XCTAssertNil(rig.accounts[0].authRefusedAt)
        XCTAssertEqual(verdicts(rig, of: "a"), ["another hat's"])
        XCTAssertEqual(rig.asks(for: "b"), 2, "once for the live slot, once for the parked one: no second poll")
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

        XCTAssertTrue(rig.watch.hasMarked("b", refusedWith: refusal))

        assertNeedsLogin(rig, "b", owner: "c@example.com")
        XCTAssertTrue(rig.lines.contains { $0.operation == "usage.trouble" && $0.details["hat"] == "b" })
        XCTAssertFalse(rig.watch.hasMarked("b", refusedWith: refusal), "the same refusal asks for no second poll")
        rig.poll(after: 1, from: .outOfBand)
        XCTAssertEqual(rig.outcome().wearsHat, "c")
    }

    func testOnlyThatRefusalMarksTheHat() {
        let rig = createRigThatWantsB()

        XCTAssertFalse(rig.watch.hasMarked("b", refusedWith: SwitchError.liveChangedDuringTheCheck))
        XCTAssertFalse(rig.watch.hasMarked("nobody", refusedWith: refusal))

        XCTAssertNil(rig.watch.troubles["b"])
    }

    func testTheAutomaticSwitchHandsItsRefusalToTheWatchAndPolls() throws {
        let switching = try source("AppDelegate+AutoSwitch.swift")
        let start = try XCTUnwrap(switching.range(of: "\"autoSwitch.failed\"")).upperBound
        let end = try XCTUnwrap(switching.range(of: "private func noteTheLoginMoved(")).lowerBound
        let failure = switching[start..<end]
        XCTAssertTrue(failure.contains("let isMarked = usage.hasMarked(id, refusedWith: error)"))
        XCTAssertTrue(failure.contains("if isMarked { usage.poll(hatsForUsage(), from: .outOfBand) }"))
        let main = try source("main.swift")
        XCTAssertTrue(main.contains("usage.knownHats = { [weak self] in self?.store.claudeHats ?? [] }"))
        XCTAssertTrue(main.contains(
            "usage.onAnothersLiveLogin = { [weak self] in self?.syncWithWorld(reportingErrors: false) }"
        ))
    }

    func testTheMarkStaysWhileTheTokenIsTheSameAndNobodyAnswers() {
        let rig = createRigThatWantsB()
        XCTAssertTrue(rig.watch.hasMarked("b", refusedWith: refusal))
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
        XCTAssertTrue(rig.watch.hasMarked("b", refusedWith: refusal))
        rig.slots.profiles["token-b"] = says("b")

        rig.poll()
        rig.poll()

        XCTAssertNil(rig.watch.troubles["b"])
        XCTAssertEqual(percent(rig, "b"), 10)
        XCTAssertTrue(rig.snapshot().rows[1].isSwitchable)
    }

    func testAnOlderAnswerDoesNotEndTheMark() {
        let rig = createRig()
        rig.poll()

        XCTAssertTrue(rig.watch.hasMarked("b", refusedWith: refusal))
        rig.poll()

        assertNeedsLogin(rig, "b", owner: "c@example.com")
        XCTAssertEqual(questions(rig, about: "token-b"), 1)
    }

    func testANewLoginEndsTheMark() {
        let rig = createRigThatWantsB()
        XCTAssertTrue(rig.watch.hasMarked("b", refusedWith: refusal))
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

            heal(rig.slots)
            rig.poll()

            XCTAssertEqual(rig.slots.renewals.count, 1, name)
            XCTAssertEqual(stored(in: rig, of: "b")?.accessToken, "minted", name)
            XCTAssertEqual(percent(rig, "b"), 44, name)
            XCTAssertNil(rig.watch.troubles["b"], name)
            XCTAssertEqual(rig.watch.memory.held, HeldRenewals(), name)
        }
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
            XCTAssertNotNil(rig.watch.memory.held.getAnswer(in: slot), name)
            XCTAssertEqual(rig.slots.writes.count, writesBefore, name)
            XCTAssertEqual(recorded, [], name)

            rig.slots.readFailures = []
            rig.poll()

            XCTAssertEqual(rig.slots.renewals.count, 1, name)
            XCTAssertEqual(rig.slots.writes.count, 1, "a write that landed is not repeated — \(name)")
            XCTAssertEqual(percent(rig, "b"), 44, name)
            XCTAssertEqual(recorded, ["b"], "the account learns the new dates — \(name)")
            XCTAssertEqual(rig.watch.memory.held, HeldRenewals(), name)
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
            XCTAssertEqual(rig.slots.writes.count, 1)
            XCTAssertEqual(rig.watch.memory.held, HeldRenewals())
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

    func testAHeldRenewalLeavesWithItsHat() {
        let rig = createRigWithARenewal()
        rig.slots.writeFailures = [Slot.parked("b")]
        rig.poll()

        rig.accounts.remove(at: 1)
        rig.poll()

        XCTAssertEqual(rig.watch.memory.held, HeldRenewals())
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
