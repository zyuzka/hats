import XCTest
@testable import Hats

final class CodexWornLoginEndedTests: XCTestCase {
    private let now = CodexFixture.now
    private let policy = AutoSwitchPolicy(isOn: true)

    private func rows(_ troubles: [String: CodexUsageTrouble], seen: [String: Int] = [:]) -> [HatRowState] {
        var book = CodexUsageBook()
        for (id, percent) in seen {
            let window = CodexUsageWindow(minutes: 300, percent: percent, resetsAt: now.addingTimeInterval(3600))
            book.note(
                CodexUsageSighting(
                    reading: CodexUsageReading(windows: [window], plan: nil),
                    at: now.addingTimeInterval(-1),
                    source: .wham
                ),
                for: id
            )
        }
        for (id, trouble) in troubles {
            book.record(.failed(trouble), for: id, sentAt: now, every: 60, isWorn: id == "a")
        }
        let hats = ["a", "b"].map { id in
            var hat = Account(id: id, email: "\(id)@example.com")
            hat.tool = .codex
            hat.hasStoredCredentials = true
            hat.codexOwner = CodexOwner(userID: "user-\(id)", accountID: "acct-\(id)")
            return hat
        }

        return ClaudeDoors.codexRows(hats, worn: "a", usage: book, now: now)
    }

    private func outcome(_ rows: [HatRowState]) -> AutoSwitchOutcome {
        CodexAutoSwitch.outcome(policy: policy, rows: rows, keychain: .answering, handWorn: nil, at: now)
    }

    func testAnEndedLoginDoesNotChangeTheCodexHat() {
        for trouble in [CodexUsageTrouble.needsLogin, .loginRefused] {
            XCTAssertEqual(outcome(rows(["a": trouble], seen: ["b": 10])).decision, .hold, "\(trouble)")
        }
    }

    private var worn: [HatRowState] { rows([:]) }

    private func refuse(_ book: inout CodexUsageBook, token: String, _ trouble: CodexUsageTrouble = .loginRefused) {
        book.note(SeenLogin(token: token, isWorn: true), for: "a")
        book.record(.failed(trouble), for: "a", sentAt: now, every: 60, isWorn: true)
    }

    func testTwoRefusalsOfOneTokenInARowAreAnEnd() {
        var book = CodexUsageBook()
        refuse(&book, token: "one")
        XCTAssertNil(CodexAutoSwitch.findEndedLogin(in: worn, book: book))
        refuse(&book, token: "one", .unreachable)
        refuse(&book, token: "one")
        XCTAssertNil(CodexAutoSwitch.findEndedLogin(in: worn, book: book), "not in a row")
        refuse(&book, token: "two")
        XCTAssertNil(CodexAutoSwitch.findEndedLogin(in: worn, book: book), "another token")
        refuse(&book, token: "two")
        XCTAssertEqual(
            CodexAutoSwitch.findEndedLogin(in: worn, book: book),
            EndedLogin(hat: "a", title: "a@example.com")
        )
        refuse(&book, token: "two", .unreachable)
        XCTAssertNotNil(CodexAutoSwitch.findEndedLogin(in: worn, book: book), "a lost network brings no login back")
    }

    func testALoginThatCannotBeRenewedIsAnEndAtOnce() {
        var book = CodexUsageBook()
        book.record(.failed(.needsLogin), for: "a", sentAt: now, every: 60, isWorn: true)

        XCTAssertNotNil(CodexAutoSwitch.findEndedLogin(in: worn, book: book))
    }

    private func hatOfWork(refused refresh: String?) -> Account {
        var hat = Account(id: "a", email: CodexFixture.work.email)
        hat.tool = .codex
        hat.hasStoredCredentials = true
        hat.codexOwner = CodexFixture.work.owner
        hat.refusedRenewal = refresh.map(CredentialPayload.getRenewalMark)
        hat.authRefusedAt = refresh.map { _ in now }

        return hat
    }

    func testAnExpiredLoginWhoseRenewalWasRefusedIsAnEnd() throws {
        let home = CodexFixture.home()
        let expired = CodexFixture.login(CodexFixture.work, refresh: "dead", expiresAt: now.addingTimeInterval(-60))
        try expired.write(to: home.auth)
        let desk = CodexDesk(world: FakeCodexServer().world(home: home, keychain: FakeKeychain()))
        let poll = CodexUsagePoll(desk: desk)
        let read = { (refused: String?) in
            poll.poll([self.hatOfWork(refused: refused).codexTicket()].compactMap { $0 }, worn: "a") {}
        }
        let isStillEnded = { (live: Data, refused: String) in
            CodexAutoSwitch.isStillEnded(
                live,
                of: self.hatOfWork(refused: refused),
                in: poll.book,
                at: self.now
            )
        }

        read(nil)
        XCTAssertNil(CodexAutoSwitch.findEndedLogin(in: worn, book: poll.book), "it may still be renewed")
        read("another")
        XCTAssertNil(CodexAutoSwitch.findEndedLogin(in: worn, book: poll.book), "an earlier login was refused")
        read("dead")
        XCTAssertEqual(poll.book.troubles["a"], .needsLogin)
        XCTAssertNotNil(CodexAutoSwitch.findEndedLogin(in: worn, book: poll.book))
        XCTAssertTrue(isStillEnded(expired, "dead"), "the second look agrees, or the notification is never posted")
        XCTAssertFalse(isStillEnded(expired, "another"))
        XCTAssertFalse(isStillEnded(CodexFixture.login(CodexFixture.work, refresh: "new"), "dead"))
    }

    func testAnAnswerWithoutLimitsEndsTheEpisode() throws {
        var settings = AppSettings()
        var said: [(String, String)] = []
        let flow = LoginEndFlow(
            seen: { nil },
            worn: { nil },
            active: { nil },
            hats: { [] },
            withoutALogin: { [] },
            read: { _ in nil },
            settings: { settings },
            change: { $0(&settings) },
            post: { said.append(($0, $1)) },
            journaling: { _, _ in },
            now: { [now] in now }
        )
        var book = CodexUsageBook()
        let tell = {
            let ended = CodexAutoSwitch.findEndedLogin(in: self.worn, book: book)
            flow.tell(ended.map { .loginEnded($0, .codex) }, notifies: true)
        }
        for _ in 0..<3 {
            refuse(&book, token: "one")
            flow.noteTheCodexLogins(book)
            tell()
        }
        XCTAssertEqual(said.count, 1)
        XCTAssertEqual(said.first?.0, "Log in to a@example.com again")

        book.record(
            .reading(CodexUsageReading(windows: [], plan: nil)),
            for: "a",
            sentAt: now,
            every: 60,
            isWorn: true
        )
        flow.noteTheCodexLogins(book)
        XCTAssertNil(CodexAutoSwitch.findEndedLogin(in: worn, book: book))
        for _ in 0..<2 { refuse(&book, token: "one") }
        tell()
        XCTAssertEqual(said.count, 2)
    }

    func testTheEndIsCheckedAgainByItsOwnReason() throws {
        let live = CodexFixture.login(CodexFixture.work, refresh: "one")
        let token = try XCTUnwrap(CodexAuth(data: live)?.accessToken)
        var book = CodexUsageBook()
        for _ in 0..<2 { refuse(&book, token: token) }
        let isEnded = {
            CodexAutoSwitch.isStillEnded(
                $0,
                of: self.hatOfWork(refused: nil),
                in: book,
                at: self.now
            )
        }
        XCTAssertTrue(isEnded(live))
        XCTAssertFalse(isEnded(CodexFixture.login(CodexFixture.work, refresh: "two")))

        book.record(.failed(.needsLogin), for: "a", sentAt: now, every: 60, isWorn: true)
        XCTAssertFalse(isEnded(live), "the clock was put right and the token is good again")
        let dead = CodexFixture.login(CodexFixture.work, refresh: "", expiresAt: now.addingTimeInterval(-60))
        XCTAssertTrue(isEnded(dead))
        let another = CodexFixture.login(CodexFixture.personal, refresh: "", expiresAt: now.addingTimeInterval(-60))
        XCTAssertFalse(isEnded(another), "the dead login of another account")
    }
}
