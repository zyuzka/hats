import XCTest
@testable import Hats

final class CodexKeychainSilenceTests: XCTestCase {
    private let home = CodexFixture.home()
    private let keychain = FakeKeychain()
    private let server = FakeCodexServer()
    private let personal = CodexFixture.ticket("hat-personal", CodexFixture.personal)
    private var clock = CodexFixture.now
    private var slot: String { Slot.codexParked(personal.id) }

    override func setUp() {
        keychain.clock = { [unowned self] in self.clock }
        keychain.contents[slot] = CodexFixture.login(CodexFixture.personal, refresh: "p")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: home.url)
    }

    private func createPoll() -> CodexUsagePoll {
        var world = server.world(home: home, keychain: keychain)
        world.now = { [unowned self] in self.clock }

        return CodexUsagePoll(desk: CodexDesk(world: world))
    }

    private func tick(_ poll: CodexUsagePoll, times: Int = 1) {
        for _ in 1...times {
            poll.poll([personal], worn: nil) {}
            clock = clock.addingTimeInterval(CodexUsagePoll.interval)
        }
    }

    func testASilentCodexSlotIsNamedAndAskedAgainAfterTenMinutes() {
        server.answers = Array(repeating: (429, nil), count: 9)
        let poll = createPoll()
        tick(poll)
        XCTAssertEqual(poll.book.troubles[personal.id], .busy)
        keychain.silentReads = [slot]
        keychain.reads = []

        tick(poll, times: 9)
        XCTAssertEqual(keychain.reads.count, 1)
        XCTAssertEqual(poll.book.troubles[personal.id], .loginUnanswered)
        XCTAssertTrue(poll.book.deadLogins.isEmpty)
        poll.desk.renew([personal]) { _ in }
        XCTAssertEqual(keychain.reads.count, 1, "the renewal waits too")
        XCTAssertEqual(poll.getKeychainStanding(of: [personal.id]).waitingHats, [personal.id])

        tick(poll, times: 2)
        XCTAssertEqual(keychain.reads.count, 2)
    }

    func testOpeningTheListAsksASilentCodexSlotAtOnceAndEndsItsWait() {
        server.answers = Array(repeating: (429, nil), count: 3)
        let poll = createPoll()
        poll.askTheSilentKeychainAgain({ ([self.personal], nil) }, then: {})
        XCTAssertTrue(keychain.reads.isEmpty, "nothing was silent")
        tick(poll, times: 4)
        XCTAssertEqual(server.sent.count, 3, "the fourth tick waits for the server")
        let refusal = poll.book.troubles[personal.id]
        keychain.silentReads = [slot]
        tick(poll)
        XCTAssertEqual(poll.book.troubles[personal.id], .loginUnanswered)
        keychain.silentReads = []
        keychain.silence.noteSilence(
            of: slot,
            during: .write,
            startedAt: clock
        )
        clock = clock.addingTimeInterval(1)

        poll.askTheSilentKeychainAgain({ ([self.personal], nil) }, then: {})

        XCTAssertTrue(keychain.silence.getEpisodes(of: slot).isEmpty)
        XCTAssertEqual(poll.book.troubles[personal.id], refusal, "the server is not asked yet, so its refusal shows")
        XCTAssertEqual(server.sent.count, 3)
    }

    func testAPersonsRequestDuringACodexPollRunsAfterIt() {
        server.answers = Array(repeating: (429, nil), count: 5)
        var held: [() -> Void] = []
        var world = server.world(home: home, keychain: keychain)
        world.now = { [unowned self] in self.clock }
        world.runUsage = { held.append($0) }
        let poll = CodexUsagePoll(desk: CodexDesk(world: world))
        keychain.silentReads = [slot]
        poll.poll([personal], worn: nil) {}
        keychain.silentReads = []
        clock = clock.addingTimeInterval(5)

        poll.askTheSilentKeychainAgain({ ([self.personal], nil) }, then: {})
        XCTAssertEqual(keychain.reads.count, 1, "the running poll goes first")
        held.removeFirst()()

        XCTAssertEqual(keychain.reads.count, 2)
        XCTAssertTrue(keychain.silence.getEpisodes(of: slot).isEmpty)
    }

    func testARequestThatWaitedDoesNotReadAHatRemovedMeanwhile() {
        var held: [() -> Void] = []
        var world = server.world(home: home, keychain: keychain)
        world.now = { [unowned self] in self.clock }
        world.runUsage = { held.append($0) }
        let poll = CodexUsagePoll(desk: CodexDesk(world: world))
        keychain.silentReads = [slot]
        poll.poll([personal], worn: nil) {}
        clock = clock.addingTimeInterval(5)
        var hats = [personal]
        poll.askTheSilentKeychainAgain({ (hats, nil) }, then: {})

        hats = []
        held.removeFirst()()

        XCTAssertEqual(keychain.reads.count, 1)
    }

    func testAPersonAlsoAsksTheParkedSlotOfTheWornCodexHat() throws {
        try CodexFixture.login(CodexFixture.personal, refresh: "p").write(to: home.auth)
        server.answers = [(429, nil)]
        let poll = createPoll()
        keychain.silence.noteSilence(
            of: slot,
            during: .write,
            startedAt: clock
        )
        clock = clock.addingTimeInterval(5)
        poll.poll([personal], worn: personal.id) {}
        XCTAssertEqual(poll.getKeychainStanding(of: [personal.id]).waitingHats, [personal.id])
        var told = 0

        poll.askTheSilentKeychainAgain({ ([self.personal], self.personal.id) }, then: { told += 1 })

        XCTAssertEqual(poll.getKeychainStanding(of: [personal.id]), .answering)
        XCTAssertEqual(told, 1, "the switch goes on")
    }

    func testTheCodexMenuIsRefreshedWhenOnlyTheStateOfTheItemChanged() {
        server.answers = Array(repeating: (429, nil), count: 3)
        let poll = createPoll()
        tick(poll, times: 4)
        var told = 0
        poll.poll([personal], worn: nil) { told += 1 }
        XCTAssertEqual(told, 0, "nothing was asked and nothing changed")
        keychain.silence.noteSilence(
            of: slot,
            during: .write,
            startedAt: clock
        )
        clock = clock.addingTimeInterval(1)
        poll.poll([personal], worn: nil) { told += 1 }
        XCTAssertEqual(told, 1)
        clock = clock.addingTimeInterval(1)

        poll.askTheSilentKeychainAgain({ ([self.personal], nil) }, then: { told += 1 })

        XCTAssertEqual(server.sent.count, 3, "the server is not asked")
        XCTAssertEqual(told, 2, "the hat can be chosen again")
    }

    func testASilentCodexHatIsPassedOverByTheSwitchAndTheMenu() {
        let ids = ["a", "b", "c"]
        let now = Date()
        var book = CodexUsageBook()
        for (id, percent) in [("a", 95), ("b", 5), ("c", 20)] {
            let window = CodexUsageWindow(
                minutes: 300,
                percent: percent,
                resetsAt: now.addingTimeInterval(3600)
            )
            let sighting = CodexUsageSighting(
                reading: CodexUsageReading(windows: [window], plan: nil),
                at: now,
                source: .wham
            )
            book.note(sighting, for: id)
        }
        let hats = ids.map { id in
            var hat = Account(id: id, email: "\(id)@example.com")
            hat.tool = .codex
            hat.hasStoredCredentials = true
            hat.codexOwner = CodexOwner(userID: id, accountID: id)
            return hat
        }
        var shown = HatsSnapshot()
        shown.settings.codexAutoSwitch = AutoSwitchPolicy(isOn: true)
        shown.codexRows = ClaudeDoors.codexRows(
            hats,
            worn: "a",
            usage: book,
            now: now
        )
        shown.settings.codexAllowedPairs = .every(among: shown.codexRows)
        for (waiting, chosen) in [([], "b"), (["b"], "c"), (["b", "c"], nil)] as [(Set<String>, String?)] {
            shown.codexKeychain = KeychainStanding(isLiveSlotSilent: false, waitingHats: waiting)
            let outcome = CodexAutoSwitch.outcome(
                policy: shown.settings.codexAutoSwitch,
                rows: shown.codexRows,
                keychain: shown.codexKeychain,
                handWorn: nil,
                at: now
            )

            XCTAssertEqual(outcome.wearsHat, chosen)
            XCTAssertEqual(shown.codexNextInLine, chosen, "the menu agrees")
            guard chosen == nil else { continue }
            XCTAssertEqual(outcome.decision, .hold)
            let holding = CodexAutoSwitch.reasonForHolding(
                policy: shown.settings.codexAutoSwitch,
                rows: shown.codexRows,
                keychain: shown.codexKeychain,
                handWorn: nil,
                at: now
            )
            let warning = CodexAutoSwitch.warning(
                for: outcome,
                rows: shown.codexRows,
                holding: holding
            )
            XCTAssertEqual(warning, .hatsWaitForTheKeychain)
        }
    }
}
