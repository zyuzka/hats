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
