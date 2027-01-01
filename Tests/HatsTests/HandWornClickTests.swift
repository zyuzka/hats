import XCTest
@testable import Hats

final class HandWornClickTests: XCTestCase {
    private typealias Numbers = (session: Int, weekly: Int)

    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var settings = AppSettings()
    private var clicks = HandWornClicks()
    private var tool = Tool.claudeCode
    private var worn = "b"
    private var numbers: Numbers = (92, 10)
    private var askedAt: Date?
    private var isOnVacation = false
    private var whileAsked: () -> Void = {}
    private var finish: (Bool) -> Void = { _ in }

    private func eachTool(_ body: () -> Void) {
        for tool in Tool.allCases {
            self.tool = tool
            now = start
            settings = AppSettings()
            clicks = HandWornClicks()
            settings.autoSwitch = AutoSwitchPolicy(isOn: true, order: ["a", "b"])
            settings.codexAutoSwitch = settings.autoSwitch
            worn = "b"
            numbers = (92, 10)
            askedAt = nil
            isOnVacation = false
            whileAsked = {}
            body()
        }
    }

    private var key: WritableKeyPath<AppSettings, HandWornHat?> { tool == .codex ? \.codexHandWorn : \.handWorn }

    private func hat(_ id: String) -> Account {
        var hat = Account(id: id, email: "\(id)@example.com", tool: tool)
        hat.hasStoredCredentials = true
        hat.identity = CLIIdentity(oauthAccount: [:], userID: "user-\(id)")
        hat.codexOwner = CodexOwner(userID: "user-\(id)", accountID: "acct-\(id)")
        hat.refreshExpiresAt = now.addingTimeInterval(30 * 24 * 3600)
        hat.vacationSince = isOnVacation && id == "a" ? start : nil

        return hat
    }

    private func reading(_ numbers: Numbers) -> UsageReading {
        UsageReading(
            session: UsageWindow(used: numbers.session, limit: 100, resetsAt: start.addingTimeInterval(3 * 3600)),
            weekly: UsageWindow(used: numbers.weekly, limit: 100, resetsAt: start.addingTimeInterval(5 * 86400))
        )
    }

    private var rows: [HatRowState] {
        let used: [(String, Numbers)] = [("a", numbers), ("b", (5, 5))]

        return used.map { id, numbers in
            HatRowState(
                hat: hat(id),
                isWearing: id == worn,
                usage: reading(numbers),
                usageTrouble: nil,
                roomSeenAt: now,
                askedAt: id == "a" ? askedAt ?? now : now,
                now: now
            )
        }
    }

    private func click(on id: String = "a") {
        HandWearFlow(
            hat: { [unowned self] in hat($0) },
            worn: { [unowned self] _ in worn },
            shownIn: { nil },
            settle: { $0() },
            confirm: { [unowned self] _ in
                whileAsked()
                return true
            },
            leave: { _, _, asked, go in go(asked) },
            put: { [unowned self] hat, _, done in
                finish = { [unowned self] hasChanged in
                    if hasChanged { worn = hat.id }
                    done(hasChanged)
                }
            },
            redraw: {},
            journaling: { _, _ in },
            noteTheClick: { [unowned self] hat in
                clicks.note(settings.createHold(on: hat, claude: ["a": reading(numbers)], codexRows: rows, at: now))
            },
            keepOn: { [unowned self] in settings.keepOn(clicks.take($0.id), on: $0.wornTool) }
        ).click(id)
    }

    @discardableResult
    private func land(_ answer: Numbers, asked: Date? = nil) -> String? {
        now = now.addingTimeInterval(60)
        numbers = answer
        askedAt = asked
        let world = CodexAutoSwitch.world(of: rows, keychain: .answering, at: now)
        clicks.settle(in: world, at: now)
        settings[keyPath: key] = settings[keyPath: key]?.settled(in: world, at: now)

        return AutoSwitchEngine.outcome(
            policy: settings.autoSwitch,
            world: world.keeping(settings[keyPath: key], at: now),
            now: now
        ).wearsHat
    }

    func testAnAnswerDuringTheSwitchIsTheFirstOneAfterTheClick() {
        eachTool {
            numbers = (92, 94)
            click()
            land((93, 94))
            finish(true)

            XCTAssertEqual(land((93, 96)), "b", "\(tool): the week crossed after the first answer")
        }
    }

    func testAFullAnswerDuringTheSwitchEndsTheHoldBeforeItGoesOn() {
        eachTool {
            click()
            land((100, 10))
            finish(true)

            XCTAssertEqual(land((100, 10)), "b", "\(tool): the person saw 92%")
        }
    }

    func testTheNumbersBeforeTheVacationQuestionDecide() {
        eachTool {
            isOnVacation = true
            whileAsked = { [unowned self] in
                worn = "b"
                land((100, 10))
            }
            click()
            finish(true)

            XCTAssertEqual(land((100, 10)), "b", "\(tool): the question does not show the usage")
        }
    }

    func testAnAnswerAskedBeforeTheClickIsNotHeardAlsoAfterTheFirstOne() {
        eachTool {
            click()
            finish(true)
            XCTAssertNil(land((93, 10)))

            XCTAssertNil(land((100, 10), asked: start.addingTimeInterval(-1)), "\(tool): a late answer to an old request")
            XCTAssertNil(land((93, 10)), "\(tool)")
            XCTAssertEqual(land((100, 10)), "b", "\(tool)")
        }
    }

    func testASwitchThatDidNotHappenLeavesTheHoldOnTheWornHat() {
        eachTool {
            settings.keepOn(.putOn("b", reading: reading((92, 10)), policy: settings.autoSwitch, at: now), on: tool)
            click()
            finish(false)

            XCTAssertEqual(settings[keyPath: key]?.hat, "b", "\(tool)")
        }
    }
}
