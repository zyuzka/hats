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
        poll.askTheSilentKeychainAgain([personal], worn: nil) {}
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

        poll.askTheSilentKeychainAgain([personal], worn: nil) {}

        XCTAssertTrue(keychain.silence.getEpisodes(of: slot).isEmpty)
        XCTAssertEqual(poll.book.troubles[personal.id], refusal, "the server is not asked yet, so its refusal shows")
        XCTAssertEqual(server.sent.count, 3)
    }

    func testACodexLoginThatCouldNotBeStoredIsNotRenewed() {
        let poll = createPoll()
        keychain.unwritable = [slot: KeychainError(operation: "write", detail: "a leftover is in the way")]

        poll.desk.renew([personal], forcing: [personal.id]) { _ in }
        XCTAssertTrue(server.sent.isEmpty, "the refresh token is not spent")

        keychain.unwritable = [:]
        poll.desk.renew([personal], forcing: [personal.id]) { _ in }
        XCTAssertEqual(server.sent.count, 1)
    }

    func testTheRenewalTickCleansUpTheCodexSlots() {
        let poll = createPoll()

        poll.desk.renew([personal]) { _ in }

        XCTAssertEqual(keychain.cleanUps, [slot])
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
        for (waiting, chosen) in [([], "b"), (["b"], "c"), (["b", "c"], nil)] as [(Set<String>, String?)] {
            shown.codexKeychain = KeychainStanding(isLiveSlotSilent: false, waitingHats: waiting)
            let outcome = CodexAutoSwitch.outcome(
                policy: shown.settings.codexAutoSwitch,
                rows: shown.codexRows,
                keychain: shown.codexKeychain,
                at: now
            )

            XCTAssertEqual(outcome.wearsHat, chosen)
            XCTAssertEqual(shown.codexNextInLine, chosen, "the menu agrees")
            if chosen == nil { XCTAssertEqual(outcome.decision, .hold) }
        }
    }
}
