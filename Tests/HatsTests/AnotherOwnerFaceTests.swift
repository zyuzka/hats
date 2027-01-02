import XCTest
@testable import Hats

final class AnotherOwnerFaceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let policy = AutoSwitchPolicy(isOn: true, order: ["a", "b"])

    private func found() throws -> LoginOfAnotherOwner {
        try XCTUnwrap(OwnerSamples.found(("p", "o1", "Home"), ("p", "o2", "Work")))
    }

    private func row(_ id: String, isWearing: Bool, used: Int, _ found: LoginOfAnotherOwner?) -> HatRowState {
        var hat = Account(id: id, email: "\(id)@b.com", browser: nil)
        hat.hasStoredCredentials = true
        hat.identity = CLIIdentity(oauthAccount: [:], userID: nil)

        return HatRowState(
            hat: hat,
            isWearing: isWearing,
            usage: UsageReading(session: UsageWindow(used: used, limit: 100, resetsAt: nil), weekly: nil),
            usageTrouble: nil,
            anotherOwner: found,
            now: now
        )
    }

    private func world(_ found: LoginOfAnotherOwner?) -> AutoSwitchWorld {
        var snapshot = HatsSnapshot()
        snapshot.rows = [row("a", isWearing: true, used: 99, found), row("b", isWearing: false, used: 1, nil)]

        return AutoSwitchWorld.of(
            snapshot: snapshot,
            readings: snapshot.readingByHat,
            missed: MissedPolls(),
            fresh: ["a", "b"],
            weeklyEverRead: [],
            from: .aPollLanded
        )
    }

    func testTheSwitchHoldsWhileTheWornLoginIsOfAnotherOwner() throws {
        XCTAssertEqual(AutoSwitchEngine.outcome(policy: policy, world: world(nil), now: now).wearsHat, "b")

        let held = world(try found())

        XCTAssertEqual(AutoSwitchEngine.outcome(policy: policy, world: held, now: now), .hold)
        let reason = AutoSwitchEngine.reasonForHolding(policy: policy, world: held, at: now)
        XCTAssertEqual(reason, .loginOfAnotherOwner)
        XCTAssertEqual(reason?.isWorthAJournalLine, false, "the store has written the one line")
    }

    func testNothingPromisesASwitchThatIsHeld() throws {
        var snapshot = HatsSnapshot()
        snapshot.settings.autoSwitch = policy
        snapshot.rows = [row("a", isWearing: true, used: 1, nil), row("b", isWearing: false, used: 1, nil)]
        XCTAssertEqual(snapshot.nextInLine, "b")
        XCTAssertTrue(SwitchCovers.create(from: snapshot).fiveHour)

        snapshot.rows[0] = row("a", isWearing: true, used: 1, try found())

        XCTAssertNil(snapshot.nextInLine)
        XCTAssertNil(snapshot.getHandover(for: snapshot.rows[0]))
        XCTAssertFalse(SwitchCovers.create(from: snapshot).fiveHour)
        XCTAssertFalse(SwitchCovers.create(from: snapshot).sevenDay)
    }

    func testTheRowPromisesNoChoiceThatDoesNotExist() throws {
        let line = HatsCopy.keptOnForItsOwner(try found())

        XCTAssertTrue(line.contains("asks whether to replace the stored login"))
        XCTAssertTrue(line.contains("Cancel leaves this hat on"))
        XCTAssertFalse(line.contains("auto-switch"), "the line stands also when auto-switch is off")
    }

    func testAnEndedLoginStillMakesWayForTheNextHat() throws {
        var ended = world(try found())
        ended.endedLogin = EndedLogin(hat: "a", title: "a")

        XCTAssertEqual(AutoSwitchEngine.outcome(policy: policy, world: ended, now: now).wearsHat, "b")
    }

    func testTheRowOfTheWornHatSaysWhy() throws {
        let found = try found()
        func lines(_ isWearing: Bool) -> [RowDetailLine] {
            RowDetail.lines(of: row("a", isWearing: isWearing, used: 1, found), display: .percent, handover: nil, now: now)
        }

        XCTAssertTrue(lines(true).contains(.text(HatsCopy.keptOnForItsOwner(found))))
        XCTAssertFalse(lines(false).contains(.text(HatsCopy.keptOnForItsOwner(found))))
    }

    func testTheQuestionNamesBothSides() throws {
        let long = ("11111111-aaaa", "22222222-bbbb")
        let rows: [(LoginOfAnotherOwner?, String)] = [
            (try found(), "Replace the login of Home with the login of Work?"),
            (
                OwnerSamples.found(("p", long.0, nil), ("p", long.1, "Work")),
                "Replace the login of organization 11111111 with the login of Work?"
            ),
            (
                OwnerSamples.found(("p", long.0, "Work"), ("p", long.1, "Work")),
                "Replace the login of Work (11111111) with the login of Work (22222222)?"
            ),
            (
                OwnerSamples.found((long.0, "o", "Work"), (long.1, nil, nil)),
                "Replace the login of account 11111111 in Work with the login of account 22222222?"
            ),
        ]
        for (found, title) in rows {
            let prompt = HatsCopy.replacingTheLogin(try XCTUnwrap(found))
            XCTAssertEqual(prompt.title, title)
            XCTAssertEqual(prompt.buttons, ["Replace", "Cancel"])
            XCTAssertTrue(prompt.text.contains("you must log in to it again"))
        }
        XCTAssertEqual(HatDialogs.replacingTheLoginKeys, .enterCancels)
    }

    func testTheAppIsWiredToTheQuestionTheAnswersAndTheRow() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats")
        for (file, text) in [
            ("AppDelegate+Sync.swift", "answer(HatDialogs.hasConfirmedReplacing(found))"),
            ("main.swift", "usage.memory.owners.getIdentity(of: SeenLogin(token: login.accessToken, isWorn: true))"),
            ("AppDelegate+Redraw.swift", "anotherOwner: findLoginOfAnotherOwner(for: hat),"),
            ("AppDelegate+AutoSwitch.swift", "case .failure(SwitchError.loginOfAnotherOwner):\n            break"),
            ("AppDelegate+HandWear.swift", "case .failure(SwitchError.loginOfAnotherOwner):\n                    break"),
        ] {
            let source = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            XCTAssertTrue(source.contains(text), file)
        }
    }
}
