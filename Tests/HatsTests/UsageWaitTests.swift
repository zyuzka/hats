import XCTest
@testable import Hats

final class UsageWaitTests: XCTestCase {
    private let refusals: [UsageFetch] = [.errored(429), .refused(401), .refused(403)]

    func testSixRefusedPollsOfAParkedHatSendThreeRequests() {
        for refusal in refusals {
            let rig = PollRig(["a", "b"])
            rig.answers = ["token-a": rig.used(10), "token-b": refusal]

            for _ in 1...6 { rig.poll() }

            XCTAssertEqual(rig.asks(for: "b"), 3, "polls 1, 2 and 4 — \(refusal)")
            XCTAssertEqual(rig.asks(for: "a"), 6, "the hat that answers is asked every time")
        }
    }

    func testTheWornHatIsAskedAtLeastEveryTenMinutesAndItsKeyStaysKnown() {
        for refusal in refusals {
            let rig = PollRig(["a", "b"])
            rig.answers = ["token-a": refusal, "token-b": rig.used(10)]
            var askedAt: [Date] = []

            for _ in 1...12 {
                let before = rig.asks(for: "a")
                rig.poll()
                if rig.asks(for: "a") > before { askedAt.append(rig.now) }
                XCTAssertEqual(rig.watch.liveCredential?.hat, "a", "a skipped request keeps the key")
            }

            let gaps = zip(askedAt.dropFirst(), askedAt).map { $0.timeIntervalSince($1) }
            XCTAssertEqual(gaps.max(), 600, "\(refusal)")
            XCTAssertLessThan(askedAt.count, 12, "and it does wait")
        }
    }

    func testANewLoginIsAskedAboutOnTheNextPoll() {
        for id in ["a", "b"] {
            let rig = PollRig(["a", "b"])
            rig.answers = ["token-a": rig.used(10), "token-b": rig.used(10)]
            rig.answers["token-\(id)"] = .errored(429)
            for _ in 1...4 { rig.poll() }

            rig.store("token-new", of: id)
            rig.answers["token-new"] = .errored(429)
            rig.poll()
            rig.poll()

            XCTAssertEqual(rig.asked.filter { $0 == "token-new" }.count, 2,
                           "the wait went away and the count started again — \(id)")
        }
    }

    func testPuttingAHatOnEndsItsWait() {
        let rig = PollRig(["a", "b"])
        rig.answers = ["token-a": rig.used(10), "token-b": .errored(429)]
        for _ in 1...4 { rig.poll() }
        XCTAssertEqual(rig.asks(for: "b"), 3)

        rig.putOn("b")
        rig.poll()

        XCTAssertEqual(rig.asks(for: "b"), 4)
    }

    func testARefusedGrantIsNotSentAgainOnEveryPoll() {
        let rig = PollRig(["a", "b"])
        rig.store("old", of: "b", expired: true)
        rig.slots.answer = .needsLogin

        for _ in 1...6 { rig.poll() }

        XCTAssertEqual(rig.slots.renewals.count, 3)
        XCTAssertEqual(rig.watch.troubles["b"], .parkedNeedsLogin, "a skipped poll keeps the row's trouble")
    }

    func testAMintedLoginThatIsRefusedStillWaits() {
        let rig = PollRig(["a", "b"])
        rig.store("old", of: "b", expired: true)
        rig.slots.answer = .renewed(RenewedLogin(
            accessToken: "token-b",
            refreshToken: "refresh-b",
            expiresAt: rig.now.addingTimeInterval(8 * 3600),
            refreshExpiresAt: nil,
            scopes: [],
            account: nil
        ))
        rig.answers = ["token-b": .errored(429)]

        for _ in 1...6 { rig.poll() }

        XCTAssertEqual(rig.asks(for: "b"), 3, "Hats' own renewal is not a new login for the wait")
    }

    func testAPollWokenByHeadersAsksForTheWornHatInSpiteOfItsWait() {
        let rig = PollRig(["a", "b"])
        rig.answers = ["token-a": .errored(429), "token-b": .errored(429)]
        rig.poll()
        rig.poll()

        rig.poll(after: 30)
        XCTAssertEqual(rig.asks(for: "a"), 2, "any other poll waits")
        rig.answers["token-a"] = rig.used(95)
        rig.poll(after: 30, from: .usageHeaders)

        XCTAssertEqual(rig.asks(for: "a"), 3)
        XCTAssertEqual(rig.asks(for: "b"), 2, "a parked hat still waits")
        XCTAssertEqual(rig.outcome().wearsHat, "b")
    }

    func testAHeaderPollQueuedBehindARunningOneIsNotLostToALaterPoll() {
        let rig = PollRig(["a"])
        rig.answers = ["token-a": .errored(429)]
        rig.whenAsked = { [unowned rig] _ in
            rig.whenAsked = { _ in }
            DispatchQueue.main.async {
                rig.watch.poll(rig.hats, from: .usageHeaders)
                rig.watch.poll(rig.hats, from: .timer)
            }
        }
        rig.poll()
        let queued = expectation(description: "the queued poll landed")
        rig.watch.onReadings = { _ in queued.fulfill() }
        wait(for: [queued], timeout: 5)

        XCTAssertEqual(rig.asks(for: "a"), 2)
    }

    func testTheHeadersSayThatTheyWokeThePoll() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats/AppDelegate+UsageHeaders.swift")

        XCTAssertTrue(try String(contentsOf: source, encoding: .utf8)
            .contains("usage.poll(hatsForUsage(), from: .usageHeaders)"))
    }

    func testAPollDiscardedBecauseTheHatsMovedLeavesNoWait() {
        let rig = PollRig(["a", "b", "c", "d"])
        for (id, percent) in ["a": 95, "b": 5, "c": 95, "d": 20] { rig.answers["token-\(id)"] = rig.used(percent) }
        rig.poll()
        rig.answers["token-b"] = .refused(401)
        rig.whenAsked = { [unowned rig] token in
            guard token == "token-b" else { return }
            rig.whenAsked = { _ in }
            rig.putOn("c")
        }

        rig.poll()

        XCTAssertEqual(rig.asks(for: "b"), 3, "the second poll asks again")
        XCTAssertEqual(rig.outcome().wearsHat, "d", "and the refusal is known")
    }

    func testTheWaitOfAWornHatStopsAtTenMinutesForBothProviders() {
        let polls = { RenewalBackoff.pollsToWait(after: 9, pollingEvery: $0, isWorn: $1) }

        XCTAssertEqual(polls(AutoSwitchWatch(wakes: NotificationCenter()).interval, true), 2)
        XCTAssertEqual(polls(CodexUsagePoll.interval, true), 10)
        XCTAssertEqual(polls(300, false), 12)
        XCTAssertEqual(polls(3600, true), 1)
    }
}

final class CodexUsageWaitTests: XCTestCase {
    private let home = CodexFixture.home()
    private let keychain = FakeKeychain()
    private let server = FakeCodexServer()
    private let personal = CodexFixture.ticket("hat-personal", CodexFixture.personal)
    private var clock = CodexFixture.now

    override func tearDown() {
        try? FileManager.default.removeItem(at: home.url)
    }

    private func createPoll() -> CodexUsagePoll {
        var world = server.world(home: home, keychain: keychain)
        world.now = { [unowned self] in self.clock }

        return CodexUsagePoll(desk: CodexDesk(world: world))
    }

    func testASignInFinishedAfterTheLoginWasReadIsNotShownAsRefused() throws {
        var world = server.world(home: home, keychain: keychain)
        world.now = { [unowned self] in self.clock }
        world.runUsage = { [unowned self] work in
            self.clock = CodexFixture.now.addingTimeInterval(10)
            work()
        }
        let poll = CodexUsagePoll(desk: CodexDesk(world: world))
        var hat = Account(id: personal.id, email: CodexFixture.personal.email)
        hat.tool = .codex
        hat.hasStoredCredentials = true
        hat.codexOwner = personal.owner
        hat.lastLoginAt = CodexFixture.now.addingTimeInterval(5)

        poll.poll([personal], worn: nil) {}

        XCTAssertEqual(poll.book.troubles[personal.id], .notStored)
        XCTAssertNil(try findBlocker(of: hat, in: poll.book))
        hat.lastLoginAt = CodexFixture.now.addingTimeInterval(-5)
        XCTAssertNotNil(try findBlocker(of: hat, in: poll.book))
    }

    func testARefusalOfALoginThatWasReplacedMeanwhileIsNotBooked() {
        store("p")
        server.answers = [(401, nil), (401, nil)]
        server.duringSend = { [unowned self] in store("p-fresh") }
        let poll = createPoll()
        var landed = 0

        poll.poll([personal], worn: nil) { landed += 1 }

        XCTAssertEqual(server.sent.count, 1)
        XCTAssertNil(poll.book.troubles[personal.id], "the row asks for a sign-in right after one")
        XCTAssertNotEqual(poll.book.getRoomSeenAt(personal.id), .distantPast, "the automatic switch puts it last")
        XCTAssertFalse(poll.isReading)

        poll.poll([personal], worn: nil) { landed += 1 }

        XCTAssertEqual(server.sent.count, 2, "the new login is asked about at the next poll")
        XCTAssertEqual(poll.book.troubles[personal.id], .loginRefused, "its own refusal counts")
        XCTAssertEqual(poll.book.getRoomSeenAt(personal.id), .distantPast)
        XCTAssertEqual(landed, 1, "a poll that learned nothing decides nothing")
    }

    func testARefusalOfTheWornLoginIsJudgedByTheFile() throws {
        try CodexFixture.login(CodexFixture.personal, refresh: "p").write(to: home.auth)
        server.answers = [(401, nil), (401, nil)]
        server.duringSend = { [unowned self] in
            try? CodexFixture.login(CodexFixture.personal, refresh: "p-fresh").write(to: home.auth)
        }
        let poll = createPoll()

        poll.poll([personal], worn: personal.id) {}
        XCTAssertNil(poll.book.troubles[personal.id])

        store("p-in-the-cell")
        poll.poll([personal], worn: personal.id) {}
        XCTAssertEqual(poll.book.troubles[personal.id], .loginRefused)
    }

    func testARefusalOfALoginThatWasRenewedAfterASwitchIsNotBooked() throws {
        try CodexFixture.login(CodexFixture.personal, refresh: "p").write(to: home.auth)
        server.answers = [(401, nil)]
        server.duringSend = { [unowned self] in
            store("p-fresh")
            try? CodexFixture.login(CodexFixture.work, refresh: "w").write(to: home.auth)
        }
        let poll = createPoll()

        poll.poll([personal], worn: personal.id) {}

        XCTAssertEqual(server.sent.count, 1)
        XCTAssertNil(poll.book.troubles[personal.id], "the login in the cell is newer than the refused one")
        XCTAssertNotEqual(poll.book.getRoomSeenAt(personal.id), .distantPast)
    }

    func testALoginReplacedDuringASecondRefusalTakesTheFirstRefusalAway() {
        store("p")
        server.answers = [(401, nil), (401, nil), (401, nil)]
        let poll = createPoll()
        poll.poll([personal], worn: nil) {}
        XCTAssertEqual(poll.book.troubles[personal.id], .loginRefused)
        clock = clock.addingTimeInterval(CodexUsagePoll.interval)
        server.duringSend = { [unowned self] in store("p-fresh") }
        var landed = 0

        poll.poll([personal], worn: nil) { landed += 1 }

        XCTAssertEqual(server.sent.count, 2)
        XCTAssertNil(poll.book.troubles[personal.id], "the row still asks for a sign-in")
        XCTAssertNotEqual(poll.book.getRoomSeenAt(personal.id), .distantPast)
        XCTAssertEqual(landed, 1, "the menu is drawn again")

        poll.poll([personal], worn: nil) {}
        XCTAssertEqual(server.sent.count, 3, "the new login waits for nothing")
    }

    func testARefusalStandsWhenTheLoginCannotBeReadAgain() {
        store("p")
        server.answers = [(401, nil)]
        server.duringSend = { [unowned self] in keychain.contents[Slot.codexParked(personal.id)] = nil }
        let poll = createPoll()

        poll.poll([personal], worn: nil) {}

        XCTAssertEqual(poll.book.troubles[personal.id], .loginRefused)
    }

    func testAnotherFailureOfAReplacedLoginIsStillBooked() {
        store("p")
        server.answers = [(429, nil)]
        server.duringSend = { [unowned self] in store("p-fresh") }
        let poll = createPoll()

        poll.poll([personal], worn: nil) {}

        XCTAssertEqual(poll.book.troubles[personal.id], .busy)
    }

    private func findBlocker(of hat: Account, in book: CodexUsageBook) throws -> String? {
        let rows = ClaudeDoors.codexRows(
            [hat],
            worn: nil,
            usage: book
        )

        return try XCTUnwrap(rows.first).blocker
    }

    private func store(_ refresh: String) {
        keychain.contents[Slot.codexParked(personal.id)] = CodexFixture.login(CodexFixture.personal, refresh: refresh)
    }

    func testA401AndA403PauseACodexHat() {
        for status in [401, 403] {
            store("p")
            server.sent = []
            server.answers = Array(repeating: (status, nil), count: 6)
            let poll = createPoll()

            for _ in 1...6 {
                poll.poll([personal], worn: nil) {}
                clock = clock.addingTimeInterval(CodexUsagePoll.interval)
            }

            XCTAssertEqual(server.sent.count, 3, "\(status)")
        }
    }

    func testANewCodexLoginIsAskedAboutOnTheNextPoll() {
        store("p")
        server.answers = Array(repeating: (401, nil), count: 9)
        let poll = createPoll()
        for _ in 1...4 {
            poll.poll([personal], worn: nil) {}
            clock = clock.addingTimeInterval(CodexUsagePoll.interval)
        }
        XCTAssertEqual(server.sent.count, 3)

        store("p2")
        poll.poll([personal], worn: nil) {}

        XCTAssertEqual(server.sent.count, 4)
    }

    func testPuttingACodexHatOnEndsItsWait() throws {
        store("p")
        server.answers = Array(repeating: (429, nil), count: 9)
        let poll = createPoll()
        poll.poll([personal], worn: nil) {}
        try CodexFixture.login(CodexFixture.personal, refresh: "p").write(to: home.auth)

        poll.poll([personal], worn: personal.id) {}

        XCTAssertEqual(server.sent.count, 2)
    }

    func testTheWornCodexHatIsAskedAtLeastEveryTenMinutes() throws {
        try CodexFixture.login(CodexFixture.personal, refresh: "p").write(to: home.auth)
        server.answers = Array(repeating: (429, nil), count: 60)
        let poll = createPoll()
        var askedAt: [Date] = []
        server.duringSend = { [unowned self] in askedAt.append(self.clock) }

        for _ in 1...60 {
            poll.poll([personal], worn: personal.id) {}
            clock = clock.addingTimeInterval(CodexUsagePoll.interval)
        }

        let gaps = zip(askedAt.dropFirst(), askedAt).map { $0.timeIntervalSince($1) }
        XCTAssertEqual(gaps.max(), 600)
    }

    func testAPausedCodexHatThatLosesItsLoginIsNoticedAtOnce() {
        store("p")
        server.answers = [(429, nil)]
        let poll = createPoll()
        poll.poll([personal], worn: nil) {}
        keychain.contents[Slot.codexParked(personal.id)] = nil
        var landed = 0

        poll.poll([personal], worn: nil) { landed += 1 }

        XCTAssertEqual(poll.book.troubles[personal.id], .notStored)
        XCTAssertNotNil(poll.book.deadLogins[personal.id])
        XCTAssertEqual(landed, 1)
        XCTAssertEqual(server.sent.count, 1, "nothing is sent for it")
    }

    func testACodexHatTakenOffAndPutOnAgainDuringItsPauseIsAsked() throws {
        store("p")
        try CodexFixture.login(CodexFixture.personal, refresh: "p").write(to: home.auth)
        server.answers = Array(repeating: (429, nil), count: 9)
        let poll = createPoll()
        poll.poll([personal], worn: personal.id) {}
        poll.poll([personal], worn: nil) {}
        XCTAssertEqual(server.sent.count, 1)

        poll.poll([personal], worn: personal.id) {}

        XCTAssertEqual(server.sent.count, 2)
    }

    func testAWornCodexHatWithoutALiveLoginIsNotMarkedDead() throws {
        let poll = createPoll()
        poll.poll([personal], worn: personal.id) {}
        XCTAssertEqual(poll.book.troubles[personal.id], .notStored)
        XCTAssertTrue(poll.book.deadLogins.isEmpty)

        try Data(#"{"auth_mode":"chatgpt","tokens":{}}"#.utf8).write(to: home.auth)
        poll.poll([personal], worn: personal.id) {}
        XCTAssertEqual(poll.book.troubles[personal.id], .loginIncomplete)
        XCTAssertTrue(poll.book.deadLogins.isEmpty)
    }

    func testAPollThatAsksNobodyDecidesNothing() {
        store("p")
        server.answers = [(429, nil)]
        let poll = createPoll()
        var landed = 0
        poll.poll([personal], worn: nil) { landed += 1 }

        poll.poll([personal], worn: nil) { landed += 1 }

        XCTAssertEqual(landed, 1)
        XCTAssertFalse(poll.isReading)
    }
}
