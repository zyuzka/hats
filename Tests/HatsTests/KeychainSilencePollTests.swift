import XCTest
@testable import Hats

final class KeychainSilencePollTests: XCTestCase {
    private let live = FakeSlots.live
    private let parked = Slot.parked("b")

    private func createRig() -> PollRig {
        let rig = PollRig(["a", "b"])
        rig.answers = ["token-a": rig.used(10), "token-b": rig.used(20)]

        return rig
    }

    private func ticksThatRead(
        _ slot: String,
        of rig: PollRig,
        among ticks: ClosedRange<Int>
    ) -> [Int] {
        ticks.filter { _ in
            let before = rig.slots.reads.filter { $0 == slot }.count
            rig.poll()

            return rig.slots.reads.filter { $0 == slot }.count > before
        }
    }

    func testASilentSlotIsNamedOnItsHatAndTheOthersAreStillRead() {
        for (silent, slot, other) in [("a", live, "b"), ("b", parked, "a")] {
            let rig = createRig()
            rig.poll()
            let earlier = rig.watch.readings[silent]
            let key = rig.watch.liveCredential
            rig.slots.silentReads = [slot]

            rig.poll()

            XCTAssertEqual(rig.watch.troubles[silent], .credentialUnanswered)
            XCTAssertNotNil(earlier)
            XCTAssertEqual(rig.watch.readings[silent], earlier, "the earlier number stays")
            XCTAssertEqual(rig.watch.freshInTheLastPoll, [other])
            XCTAssertNil(rig.accounts.first { $0.id == silent }?.authRefusedAt, "the login is not marked refused")
            XCTAssertTrue(rig.watch.refusedWhileParked.isEmpty)
            XCTAssertTrue(rig.watch.deadWhileParked.isEmpty)
            XCTAssertNotNil(key)
            XCTAssertEqual(rig.watch.liveCredential, key, "headers still name the worn hat")

            rig.poll()
            XCTAssertEqual(rig.watch.freshInTheLastPoll, [other], "the next tick runs")
            XCTAssertEqual(rig.watch.troubles[silent], .credentialUnanswered, "a skipped tick keeps the reason")
            XCTAssertEqual(rig.watch.readings[silent], earlier)
            XCTAssertEqual(rig.watch.liveCredential, key)
        }
    }

    func testTheKeyOfAHatTakenOffIsNotKept() {
        let rig = createRig()
        rig.poll()
        rig.slots.silentReads = [live]
        rig.putOn("b")

        rig.poll()

        XCTAssertNil(rig.watch.liveCredential)
    }

    func testASilentSlotIsNeverAskedAgainAfterFiveMinutes() {
        let worn = createRig()
        worn.slots.silentReads = [live]
        XCTAssertEqual(ticksThatRead(
            live,
            of: worn,
            among: 1...8
        ), [1, 3, 5, 7], "every ten minutes")

        let taken = createRig()
        taken.slots.silentReads = [parked]
        XCTAssertEqual(ticksThatRead(
            parked,
            of: taken,
            among: 1...18
        ), [1, 3, 5, 9, 17], "and longer each time")
    }

    func testAPersonIsAnsweredAtOnceAndAWakeIsNot() {
        let rig = createRig()
        rig.slots.silentReads = [live]
        rig.poll()

        rig.poll(after: 5, from: .outOfBand)
        rig.poll(after: 5, from: .usageHeaders)
        XCTAssertEqual(rig.slots.reads.filter { $0 == live }.count, 1)

        rig.poll(after: 5, from: .person)
        XCTAssertEqual(rig.slots.reads.filter { $0 == live }.count, 2)
    }

    func testTheWakeOfTheMacDoesNotAskASilentSlot() {
        let rig = createRig()
        rig.slots.silentReads = [live]
        rig.poll()
        rig.watch.wakeDelay = 0
        let landed = expectation(description: "the poll after the wake landed")
        rig.watch.onReadings = { _ in landed.fulfill() }

        rig.wakes.post(name: NSWorkspace.didWakeNotification, object: nil)
        wait(for: [landed], timeout: 1.5)

        XCTAssertEqual(rig.slots.reads.filter { $0 == live }.count, 1)
        XCTAssertEqual(rig.slots.reads.filter { $0 == parked }.count, 2, "the wake did poll")
    }

    func testAPersonsPollQueuedBehindARunningOneIsNotLostToTheTimer() {
        let rig = createRig()
        rig.slots.silentReads = [live]
        rig.poll()
        rig.whenAsked = { [unowned rig] _ in
            rig.whenAsked = { _ in }
            DispatchQueue.main.async {
                rig.watch.poll(rig.hats, from: .person)
                rig.watch.poll(rig.hats, from: .timer)
            }
        }
        rig.poll()
        let queued = expectation(description: "the queued poll landed")
        rig.watch.onReadings = { _ in queued.fulfill() }
        wait(for: [queued], timeout: 1.5)

        XCTAssertEqual(rig.slots.reads.filter { $0 == live }.count, 2)
    }

    func testAPersonsPollMergedWithATimerPollStillEndsAWriteWait() {
        let rig = createRig()
        rig.poll()
        noteASilentWrite(of: rig)
        rig.whenAsked = { [unowned rig] _ in
            rig.whenAsked = { _ in }
            DispatchQueue.main.async {
                rig.now = rig.now.addingTimeInterval(5)
                rig.watch.poll(rig.hats, from: .person)
                rig.watch.poll(rig.hats, from: .timer)
            }
        }
        rig.poll(after: 5)
        let queued = expectation(description: "the queued poll landed")
        rig.watch.onReadings = { _ in queued.fulfill() }
        wait(for: [queued], timeout: 1.5)

        XCTAssertTrue(rig.slots.silence.getEpisodes(of: live).isEmpty)
    }

    func testOpeningTheListAsksOnlyWhenTheKeychainWasSilent() throws {
        let rig = createRig()
        rig.poll()
        let before = rig.slots.reads.count
        rig.watch.askTheSilentKeychainAgain(
            rig.hats,
            since: rig.now,
            knowing: nil
        )
        rig.poll()
        XCTAssertEqual(rig.slots.reads.count, before + 2, "only the tick read the two slots")

        rig.slots.silentReads = [live]
        rig.poll()
        rig.slots.silentReads = []
        rig.now = rig.now.addingTimeInterval(5)
        let landed = expectation(description: "the poll landed")
        rig.watch.onReadings = { _ in landed.fulfill() }
        rig.watch.askTheSilentKeychainAgain(
            rig.hats,
            since: rig.now,
            knowing: nil
        )
        wait(for: [landed], timeout: 1.5)
        XCTAssertNil(rig.watch.troubles["a"])
        XCTAssertFalse(rig.watch.getKeychainStanding(of: ["a", "b"]).isLiveSlotSilent)

        let opening = try source("main.swift").components(separatedBy: "popover.willShow = ").last ?? ""
        let body = opening.components(separatedBy: "attachTheShownLogin()").first ?? ""
        XCTAssertTrue(body.contains("askTheSilentKeychainAgain(since: openedAt)"))
        let asking = try source("AppDelegate+Codex.swift")
        XCTAssertTrue(asking.contains("knowing: store.lastLiveRead"))
        XCTAssertTrue(asking.contains("{ [store] in (store.codexTickets, store.codexActiveID) }"))
    }

    func testASilentHatThatIsGoneStartsNoPoll() {
        let rig = createRig()
        rig.slots.silentReads = [parked]
        rig.poll()
        rig.accounts.removeAll { $0.id == "b" }
        rig.poll()
        rig.poll()
        let polled = expectation(description: "no poll starts")
        polled.isInverted = true
        rig.watch.onReadings = { _ in polled.fulfill() }

        rig.watch.askTheSilentKeychainAgain(
            rig.hats,
            since: rig.now,
            knowing: nil
        )

        wait(for: [polled], timeout: 0.2)
    }

    func testAPollDiscardedBecauseTheHatsMovedLeavesTheReason() {
        let rig = PollRig(["a", "b", "c"])
        for id in ["a", "b", "c"] { rig.answers["token-\(id)"] = rig.used(10) }
        rig.slots.silentReads = [parked]
        rig.whenAsked = { [unowned rig] token in
            guard token == "token-c" else { return }
            rig.whenAsked = { _ in }
            rig.putOn("c")
        }

        rig.poll()

        XCTAssertEqual(rig.slots.reads.filter { $0 == parked }.count, 1, "the second poll skipped the slot")
        XCTAssertEqual(rig.watch.troubles["b"], .credentialUnanswered)
    }

    func testAnAnswerBringsBackTheRefusalOfAServerThatIsNotAskedYet() {
        let rig = createRig()
        rig.answers["token-b"] = .errored(429)
        for _ in 1...3 { rig.poll() }
        rig.slots.silentReads = [parked]
        let refusal = rig.watch.troubles["b"]
        XCTAssertNotNil(refusal)
        rig.poll(after: 1)
        XCTAssertEqual(rig.watch.troubles["b"], .credentialUnanswered)
        rig.slots.silentReads = []

        rig.poll(after: 1, from: .person)

        XCTAssertEqual(rig.asks(for: "b"), 2, "the wait for the server goes on")
        XCTAssertEqual(rig.watch.troubles["b"], refusal)
    }

    private func createRenewal(for rig: PollRig) -> Renewal {
        .renewed(RenewedLogin(
            accessToken: "token-b",
            refreshToken: "refresh-b",
            expiresAt: rig.now.addingTimeInterval(8 * 3600),
            refreshExpiresAt: nil,
            scopes: [],
            account: nil
        ))
    }

    func testASilentCallStaysSilentWhenAParallelAnswerComesMeanwhile() throws {
        let rig = createRig()
        rig.poll()
        let earlier = rig.watch.readings["a"]
        rig.store("old", of: "b", expired: true)
        rig.slots.answer = createRenewal(for: rig)
        rig.slots.silentReads = [live]
        rig.slots.whenSilent = { [unowned rig] in
            rig.slots.silence.noteAnswer(
                of: self.live,
                to: .read,
                at: rig.now
            )
        }

        rig.poll()
        XCTAssertEqual(rig.watch.troubles["a"], .credentialUnanswered)
        XCTAssertEqual(rig.watch.readings["a"], earlier, "the earlier number is not erased")
        XCTAssertNotNil(earlier)

        rig.slots.answersBeforeTheSilence = [live: 2]
        rig.poll()
        let stored = CredentialPayload(raw: try XCTUnwrap(rig.slots.contents[parked]))
        XCTAssertEqual(stored.accessToken, "token-b", "the renewed login is not thrown away")
    }

    func testAHatRemovedWhileTheLiveSlotWasAskedDoesNotComeBack() {
        let rig = createRig()
        rig.store("old", of: "b", expired: true)
        rig.slots.answer = createRenewal(for: rig)
        rig.slots.silentReads = [live]
        rig.slots.answersBeforeTheSilence = [live: 2]
        rig.slots.whenSilent = { [unowned rig] in rig.slots.contents[self.parked] = nil }

        rig.poll()

        XCTAssertEqual(rig.slots.renewals.count, 1)
        XCTAssertNil(rig.slots.contents[parked])
        XCTAssertTrue(rig.slots.writes.isEmpty)
    }

    func testOpeningTheListAsksTheLiveSlotOnce() {
        for isSilent in [true, false] {
            let rig = createRig()
            rig.slots.silentReads = [live]
            rig.poll()
            rig.slots.reads = []
            rig.now = rig.now.addingTimeInterval(5)
            let openedAt = rig.now
            let asked = rig.slots.contents[live]
            if isSilent {
                rig.slots.silence.noteSilence(
                    of: live,
                    during: .read,
                    startedAt: openedAt.addingTimeInterval(1)
                )
            }
            rig.now = rig.now.addingTimeInterval(isSilent ? 61 : 1)
            let landed = expectation(description: "the poll landed")
            rig.watch.onReadings = { _ in landed.fulfill() }

            rig.watch.askTheSilentKeychainAgain(
                rig.hats,
                since: openedAt,
                knowing: isSilent ? nil : LiveRead(slot: live, value: asked)
            )

            wait(for: [landed], timeout: 1.5)
            XCTAssertFalse(rig.slots.reads.contains(live), "the opening itself has asked — silent \(isSilent)")
            XCTAssertEqual(rig.watch.freshInTheLastPoll, isSilent ? ["b"] : ["a", "b"])
        }
    }

    func testAnAutomaticSwitchWaitsWhileTheOutgoingLoginCannotBeParked() {
        let rig = createRig()
        rig.answers["token-a"] = rig.used(95)
        rig.poll()
        rig.slots.silence.noteSilence(
            of: Slot.parked("a"),
            during: .write,
            startedAt: rig.now
        )

        XCTAssertEqual(rig.outcome().decision, .hold, "parking would wait a minute again")
        XCTAssertNil(rig.snapshot().nextInLine)
        for _ in 1...2 { rig.poll() }
        XCTAssertEqual(rig.outcome().wearsHat, "b")
    }

    func testAPersonAlsoAsksTheParkedSlotOfTheWornHat() {
        let rig = createRig()
        rig.answers["token-a"] = rig.used(95)
        rig.poll()
        let own = Slot.parked("a")
        rig.slots.silence.noteSilence(
            of: own,
            during: .write,
            startedAt: rig.now
        )
        rig.now = rig.now.addingTimeInterval(5)
        XCTAssertNil(rig.outcome().wearsHat)
        let landed = expectation(description: "the poll landed")
        rig.watch.onReadings = { _ in landed.fulfill() }

        rig.watch.askTheSilentKeychainAgain(
            rig.hats,
            since: rig.now,
            knowing: nil
        )

        wait(for: [landed], timeout: 1.5)
        XCTAssertEqual(rig.slots.reads.filter { $0 == own }.count, 1)
        XCTAssertEqual(rig.outcome().wearsHat, "b")
    }

    func testTheRememberedLiveLoginDoesNotAnswerForARenewal() {
        for worn in ["a", "nobody"] {
            let rig = createRig()
            rig.store("old", of: "b", expired: true)
            rig.slots.answer = createRenewal(for: rig)
            let remembered = LiveRead(slot: live, value: rig.slots.contents[live])
            rig.slots.contents[live] = rig.slots.contents[parked]
            rig.worn = worn
            let landed = expectation(description: "the poll landed")
            rig.watch.onReadings = { _ in landed.fulfill() }

            rig.watch.poll(
                rig.hats,
                from: .person,
                since: rig.now,
                knowing: remembered
            )

            wait(for: [landed], timeout: 1.5)
            XCTAssertTrue(rig.slots.renewals.isEmpty, "the hat was put on meanwhile — \(worn)")
        }
    }

    func testTheWarningNamesTheKeychainWhenOnlyTheOtherHatsAreSilent() throws {
        let warning = AutoSwitchWarning.of(
            decision: .hold,
            holding: .hatsWaitForTheKeychain,
            blindness: UsageBlindness(landedAPoll: true),
            onVacation: []
        )

        let text = try XCTUnwrap(warning).text(hat: "Work", now: Date())
        XCTAssertTrue(text.1.contains("keychain"), text.1)
        XCTAssertFalse(text.1.contains("usage"), text.1)
        XCTAssertEqual(warning?.menuBarLabel, HatsCopy.theKeychainIsSilentAloud)
    }

    func testAParkedHatIsRenewedAsSoonAsTheLiveSlotAnswers() {
        for worn in ["a", "nobody"] {
            let rig = createRig()
            rig.store("old", of: "b", expired: true)
            rig.slots.answer = createRenewal(for: rig)
            rig.worn = worn
            rig.slots.silentReads = [live]

            for _ in 1...4 { rig.poll() }

            XCTAssertEqual(rig.slots.reads.filter { $0 == live }.count, 2, "polls 1 and 3 — \(worn)")
            XCTAssertTrue(rig.slots.renewals.isEmpty, "a login that may be the worn one is not renewed")
            XCTAssertEqual(rig.watch.troubles["b"], .credentialUnanswered, "the keychain is named")

            rig.slots.silentReads = []
            rig.poll()

            XCTAssertEqual(rig.slots.renewals.count, 1, "no wait of its own is left — \(worn)")
            XCTAssertNil(rig.watch.troubles["b"])
        }
    }

    func testAPersonsPollAsksASilentSlotOnce() {
        let rig = createRig()
        rig.store("old", of: "b", expired: true)
        rig.slots.silentReads = [live]

        rig.poll(from: .person)

        XCTAssertEqual(rig.slots.reads.filter { $0 == live }.count, 1, "the renewal of the other hat needs it too")
    }

    func testALoginAlreadyRenewedIsKeptWhenTheLiveSlotFallsSilent() throws {
        let rig = createRig()
        rig.store("old", of: "b", expired: true)
        rig.slots.answer = createRenewal(for: rig)
        rig.slots.silentReads = [live]
        rig.slots.answersBeforeTheSilence = [live: 2]

        rig.poll()

        XCTAssertEqual(rig.slots.renewals.count, 1, "the refresh token is spent")
        let stored = CredentialPayload(raw: try XCTUnwrap(rig.slots.contents[parked]))
        XCTAssertEqual(stored.accessToken, "token-b")
        XCTAssertNotNil(rig.watch.readings["b"])
    }

    func testAutoSwitchWaitsForTheKeychainAndSaysSo() {
        let rig = createRig()
        rig.answers["token-a"] = rig.used(95)
        rig.poll()
        XCTAssertEqual(rig.outcome().wearsHat, "b")
        rig.slots.silentReads = [live]
        rig.poll()

        let world = AutoSwitchWorld.of(
            snapshot: rig.snapshot(),
            watch: rig.watch,
            from: .aPollLanded
        )
        let holding = AutoSwitchEngine.reasonForHolding(
            policy: rig.policy,
            world: world,
            at: rig.now
        )

        XCTAssertEqual(rig.outcome().decision, .hold, "a switch would read the silent slot on the main thread")
        XCTAssertNil(rig.snapshot().nextInLine, "the menu names no hat that the switch would not put on")
        XCTAssertEqual(holding, .keychainSilent)
        XCTAssertEqual(AutoSwitchWarning.of(
            decision: .hold,
            holding: holding,
            blindness: world.blindness,
            onVacation: []
        ), .willSwitchWhenItCan)

        rig.slots.silentReads = []
        rig.poll(from: .person)
        XCTAssertEqual(rig.outcome().wearsHat, "b")
    }

    private func noteASilentWrite(of rig: PollRig) {
        rig.slots.silence.noteSilence(
            of: live,
            during: .write,
            startedAt: rig.now
        )
    }

    func testASilentWriteOfASwitchHoldsTheNextOneUntilItsWaitEnds() {
        let rig = createRig()
        rig.answers["token-a"] = rig.used(95)
        rig.poll()
        noteASilentWrite(of: rig)

        rig.slots.silence.noteAnswer(
            of: live,
            to: .read,
            at: rig.now
        )
        XCTAssertNil(rig.outcome().wearsHat, "a read of the program does not clear a silent write")
        rig.poll(after: 5, from: .outOfBand)
        XCTAssertNil(rig.outcome().wearsHat)

        for _ in 1...2 { rig.poll() }
        XCTAssertEqual(rig.outcome().wearsHat, "b")
    }

    func testAnAnswerToAPersonEndsTheWaitOfReadsAndWrites() {
        let rig = createRig()
        rig.answers["token-a"] = rig.used(95)
        rig.poll()
        noteASilentWrite(of: rig)

        rig.poll(after: 5, from: .person)

        XCTAssertTrue(rig.slots.silence.getEpisodes(of: live).isEmpty)
        XCTAssertEqual(rig.outcome().wearsHat, "b")
    }

    func testOpeningTheListAsksAboutASilenceThatOnlyASwitchNoticed() {
        for slot in [live, parked] {
            let rig = createRig()
            rig.poll()
            rig.slots.silence.noteSilence(
                of: slot,
                during: .read,
                startedAt: rig.now
            )
            rig.now = rig.now.addingTimeInterval(5)
            let landed = expectation(description: "the poll landed")
            rig.watch.onReadings = { _ in landed.fulfill() }

            rig.watch.askTheSilentKeychainAgain(
            rig.hats,
            since: rig.now,
            knowing: nil
        )

            wait(for: [landed], timeout: 1.5)
            XCTAssertEqual(rig.watch.freshInTheLastPoll, ["a", "b"], slot)
        }
    }

    private func createThreeHats() -> PollRig {
        let rig = PollRig(["a", "b", "c"])
        for (id, percent) in ["a": 95, "b": 5, "c": 20] { rig.answers["token-\(id)"] = rig.used(percent) }
        rig.poll()

        return rig
    }

    func testAHatWhoseSlotIsSilentIsPassedOver() {
        let rig = createThreeHats()
        XCTAssertEqual(rig.outcome().wearsHat, "b")

        rig.slots.silence.noteSilence(
            of: parked,
            during: .read,
            startedAt: rig.now
        )

        XCTAssertEqual(rig.outcome().wearsHat, "c")
        XCTAssertEqual(rig.snapshot().nextInLine, "c")
        for _ in 1...2 { rig.poll() }
        XCTAssertEqual(rig.outcome().wearsHat, "b", "it is back once it answers")
    }

    func testWithOnlySilentHatsLeftTheSwitchWaitsAndDoesNotSayThereIsNoOtherHat() {
        let rig = createThreeHats()
        for id in ["b", "c"] {
            rig.slots.silence.noteSilence(
                of: Slot.parked(id),
                during: .write,
                startedAt: rig.now
            )
        }
        let world = AutoSwitchWorld.of(
            snapshot: rig.snapshot(),
            watch: rig.watch,
            from: .aPollLanded
        )

        XCTAssertEqual(rig.outcome().decision, .hold)
        XCTAssertEqual(
            AutoSwitchEngine.reasonForHolding(
                policy: rig.policy,
                world: world,
                at: rig.now
            ),
            .hatsWaitForTheKeychain
        )
        XCTAssertNil(rig.snapshot().nextInLine)
    }

    func testOnlyAPersonAsksAtOnce() throws {
        let files = ["AppDelegate+Actions", "AppDelegate+HandWear", "main"]
        for file in files {
            let text = try source("\(file).swift")
            let polls = text.components(separatedBy: "usage.poll(").dropFirst()
            XCTAssertFalse(polls.isEmpty)
            XCTAssertTrue(polls.allSatisfy { $0.prefix(50).contains("from: .person)") }, file)
        }
        let switching = try source("AppDelegate+AutoSwitch.swift")
        let start = try XCTUnwrap(switching.range(of: "private func performAutoSwitch(")).upperBound
        let end = try XCTUnwrap(switching.range(of: "private func noteTheLoginMoved(")).lowerBound
        XCTAssertTrue(switching[start..<end].contains("usage.poll(hatsForUsage(), from: .outOfBand)"))
        let redraw = try source("AppDelegate+Redraw.swift")
        XCTAssertTrue(redraw.contains("snapshot.keychain = usage.getKeychainStanding("))
        XCTAssertTrue(redraw.contains("snapshot.codexKeychain = codex.usage.getKeychainStanding("))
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
