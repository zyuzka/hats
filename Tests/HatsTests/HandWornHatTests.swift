import XCTest
@testable import Hats

final class HandWornHatTests: XCTestCase {
    private typealias Numbers = [String: (session: Int?, weekly: Int?)]

    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var sessionResets: Date?
    private var weeklyResets: Date?
    private var settings = AppSettings()
    private var worn = "a"
    private var endedLogin: EndedLogin?
    private var blindness = UsageBlindness()
    private var hold: AutoSwitchHold?
    private var askedAt: Date?

    private func eachTool(_ body: (Tool) throws -> Void) rethrows {
        for tool in Tool.allCases {
            now = start
            sessionResets = start.addingTimeInterval(3 * 3600)
            weeklyResets = start.addingTimeInterval(5 * 86400)
            settings = AppSettings()
            settings.autoSwitch = AutoSwitchPolicy(isOn: true, order: ["a", "b"])
            settings.codexAutoSwitch = settings.autoSwitch
            worn = "a"
            endedLogin = nil
            blindness = UsageBlindness()
            askedAt = nil
            try body(tool)
        }
    }

    private func reading(_ numbers: (session: Int?, weekly: Int?)) -> UsageReading {
        UsageReading(
            session: numbers.session.map { UsageWindow(used: $0, limit: 100, resetsAt: sessionResets) },
            weekly: numbers.weekly.map { UsageWindow(used: $0, limit: 100, resetsAt: weeklyResets) }
        )
    }

    private func rows(_ numbers: Numbers) -> [HatRowState] {
        ["a", "b"].map { id in
            var hat = Account(id: id, email: "\(id)@example.com", tool: .codex)
            hat.hasStoredCredentials = true
            hat.codexOwner = CodexOwner(userID: "user-\(id)", accountID: "acct-\(id)")

            return HatRowState(
                hat: hat,
                isWearing: id == worn,
                usage: numbers[id].map(reading),
                usageTrouble: nil,
                roomSeenAt: now,
                askedAt: askedAt ?? now,
                now: now
            )
        }
    }

    private func putOnByHand(_ id: String, on tool: Tool, seeing numbers: (session: Int?, weekly: Int?)?) {
        var hat = Account(id: id, email: "\(id)@example.com", tool: tool)
        hat.hasStoredCredentials = true
        let seen = numbers.map { [id: $0] } ?? [:]
        let hold = settings.createHold(on: hat, claude: seen.mapValues(reading), codexRows: rows(seen), at: now)
        settings.keepOn(hold, on: tool)
        worn = id
    }

    private func restart() {
        guard let data = try? JSONEncoder().encode(settings),
              let read = try? JSONDecoder().decode(AppSettings.self, from: data) else { return XCTFail("not kept") }
        settings = read
    }

    private func wearsAfterAPoll(_ numbers: Numbers, on tool: Tool, after wait: TimeInterval = 60) -> String? {
        now = now.addingTimeInterval(wait)
        restart()
        let outcome: AutoSwitchOutcome
        switch tool {
        case .claudeCode:
            let world = AutoSwitchWorld(
                readings: numbers.mapValues(reading),
                wearing: worn,
                eligible: ["a", "b"],
                onVacation: [],
                blindness: blindness,
                askedAt: numbers.mapValues { _ in askedAt ?? now },
                keychain: .answering
            ).after(endedLogin).keeping(settings.handWorn, at: now)
            settings.handWorn = world.handWorn
            outcome = AutoSwitchEngine.outcome(policy: settings.autoSwitch, world: world, now: now)
            hold = AutoSwitchEngine.reasonForHolding(policy: settings.autoSwitch, world: world, at: now)
        case .codex:
            let rows = rows(numbers)
            settings.codexHandWorn = settings.codexHandWorn?.settled(
                in: CodexAutoSwitch.world(of: rows, keychain: .answering, at: now),
                at: now
            )
            outcome = CodexAutoSwitch.outcome(
                policy: settings.codexAutoSwitch,
                rows: rows,
                keychain: .answering,
                handWorn: settings.codexHandWorn,
                at: now
            )
            hold = CodexAutoSwitch.reasonForHolding(
                policy: settings.codexAutoSwitch,
                rows: rows,
                keychain: .answering,
                handWorn: settings.codexHandWorn,
                at: now
            )
        }

        return outcome.wearsHat
    }

    private func kept(on tool: Tool) -> HandWornHat? {
        tool == .codex ? settings.codexHandWorn : settings.handWorn
    }

    func testAHatPutBackAboveItsThresholdStaysOnUntilItsWindowResets() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (92, 10))

            XCTAssertNil(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool), "\(tool)")
            XCTAssertEqual(hold, .putOnByHand)
            XCTAssertNil(wearsAfterAPoll(["a": (97, 10), "b": (5, 5)], on: tool, after: 2 * 3600), "\(tool)")
        }
    }

    func testANewWindowAboveTheThresholdIsAnOrdinarySwitch() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (92, 10))
            _ = wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool)

            sessionResets = start.addingTimeInterval(8 * 3600)
            XCTAssertEqual(wearsAfterAPoll(["a": (91, 10), "b": (5, 5)], on: tool, after: 4 * 3600), "b", "\(tool)")
            XCTAssertNil(kept(on: tool))
        }
    }

    func testAfterTheResetANewWindowWithoutItsOwnResetTimeIsAnOrdinarySwitch() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (92, 10))

            sessionResets = nil
            XCTAssertEqual(wearsAfterAPoll(["a": (91, 10), "b": (5, 5)], on: tool, after: 4 * 3600), "b", "\(tool)")
        }
    }

    func testAWindowThatResetEarlyAndIsAboveTheThresholdAgainIsAnOrdinarySwitch() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (92, 10))

            sessionResets = start.addingTimeInterval(7 * 3600)
            XCTAssertEqual(wearsAfterAPoll(["a": (91, 10), "b": (5, 5)], on: tool, after: 2 * 3600), "b", "\(tool)")
        }
    }

    func testASmallDifferenceInTheResetTimeIsTheSameWindow() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (92, 10))

            sessionResets = sessionResets?.addingTimeInterval(40)
            XCTAssertNil(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool), "\(tool)")
        }
    }

    func testAnotherLimitIsAnOrdinarySwitch() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (92, 90))
            XCTAssertNil(wearsAfterAPoll(["a": (92, 90), "b": (5, 5)], on: tool))

            XCTAssertEqual(wearsAfterAPoll(["a": (92, 96), "b": (5, 5)], on: tool), "b", "\(tool)")
        }
    }

    func testBothLimitsSeenAboveTheirThresholdsAreKept() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (92, 96))
            XCTAssertNil(wearsAfterAPoll(["a": (93, 96), "b": (5, 5)], on: tool), "\(tool)")

            sessionResets = start.addingTimeInterval(8 * 3600)
            XCTAssertNil(wearsAfterAPoll(["a": (3, 97), "b": (5, 5)], on: tool, after: 4 * 3600), "the week goes on")
        }
    }

    func testAWindowThatBecameFullIsAnOrdinarySwitch() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (92, 10))
            _ = wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool)

            XCTAssertEqual(wearsAfterAPoll(["a": (100, 10), "b": (5, 5)], on: tool), "b", "\(tool)")
        }
    }

    func testAHatPutBackWhenItWasFullStaysOnUntilTheReset() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (100, 10))
            XCTAssertNil(wearsAfterAPoll(["a": (100, 10), "b": (5, 5)], on: tool), "\(tool)")

            sessionResets = start.addingTimeInterval(8 * 3600)
            XCTAssertEqual(wearsAfterAPoll(["a": (100, 10), "b": (5, 5)], on: tool, after: 4 * 3600), "b", "\(tool)")
        }
    }

    func testAnotherHatPutOnByHandForgetsTheFirst() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (92, 10))
            putOnByHand("b", on: tool, seeing: (5, 5))
            XCTAssertNil(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool))

            worn = "a"
            XCTAssertEqual(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool), "b", "\(tool)")
        }
    }

    func testAnotherHatPutOnInAnyOtherWayForgetsTheFirst() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (92, 10))
            worn = "b"
            XCTAssertNil(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool))
            XCTAssertNil(kept(on: tool))

            worn = "a"
            XCTAssertEqual(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool), "b", "\(tool)")
        }
    }

    func testWithoutAResetTimeTheHatStaysOnUntilThePercentFalls() {
        eachTool { tool in
            sessionResets = nil
            putOnByHand("a", on: tool, seeing: (92, 10))
            XCTAssertNil(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool, after: 30 * 3600), "\(tool)")

            XCTAssertNil(wearsAfterAPoll(["a": (40, 10), "b": (5, 5)], on: tool))
            XCTAssertEqual(wearsAfterAPoll(["a": (91, 10), "b": (5, 5)], on: tool), "b", "\(tool)")
        }
    }

    func testAResetTimeLearnedLaterEndsTheKeeping() {
        eachTool { tool in
            sessionResets = nil
            putOnByHand("a", on: tool, seeing: (92, 10))
            sessionResets = start.addingTimeInterval(3600)
            _ = wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool)

            sessionResets = start.addingTimeInterval(6 * 3600)
            XCTAssertEqual(wearsAfterAPoll(["a": (91, 10), "b": (5, 5)], on: tool, after: 3 * 3600), "b", "\(tool)")
        }
    }

    func testALimitThatWasResetEarlyEndsTheKeeping() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (92, 10))
            XCTAssertNil(wearsAfterAPoll(["a": (89, 10), "b": (5, 5)], on: tool))
            XCTAssertNil(kept(on: tool))

            XCTAssertEqual(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool), "b", "\(tool)")
        }
    }

    func testTheFirstAnswerAfterTheClickDecidesWhenTheOldNumberWasLowOrMissing() {
        for seen in [(session: 89, weekly: 10), nil] as [(session: Int?, weekly: Int?)?] {
            eachTool { tool in
                putOnByHand("a", on: tool, seeing: seen)

                XCTAssertNil(wearsAfterAPoll(["a": (91, 10), "b": (5, 5)], on: tool), "\(tool)")
                XCTAssertNil(wearsAfterAPoll(["a": (93, 10), "b": (5, 5)], on: tool), "\(tool)")
            }
        }
    }

    func testALowFirstAnswerEndsTheWaitingAndALaterRiseIsAnOrdinarySwitch() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: nil)
            XCTAssertNil(wearsAfterAPoll(["a": (50, 10), "b": (5, 5)], on: tool))

            XCTAssertEqual(wearsAfterAPoll(["a": (91, 10), "b": (5, 5)], on: tool), "b", "\(tool)")
        }
    }

    func testAFirstAnswerThatIsFullOrLateIsAnOrdinarySwitch() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: nil)
            XCTAssertEqual(wearsAfterAPoll(["a": (100, 10), "b": (5, 5)], on: tool), "b", "\(tool)")

            worn = "a"
            putOnByHand("a", on: tool, seeing: nil)
            XCTAssertEqual(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool, after: 16 * 60), "b", "\(tool)")
        }
    }

    func testANumberReadBeforeTheClickIsNotTheFirstAnswer() {
        eachTool { _ in
            let pending = HandWornHat.putOn("a", reading: nil, policy: settings.autoSwitch, at: now)
            var world = AutoSwitchWorld(
                readings: ["a": reading((40, 10))],
                wearing: "a",
                eligible: ["a", "b"],
                onVacation: [],
                askedAt: ["a": now.addingTimeInterval(-1)],
                keychain: .answering
            )

            XCTAssertEqual(pending.settled(in: world, at: now), pending)
            world.askedAt["a"] = now.addingTimeInterval(1)
            XCTAssertNil(pending.settled(in: world, at: now))
        }
    }

    func testAnEndedLoginIsStrongerThanTheKeeping() {
        eachTool { tool in
            guard tool == .claudeCode else { return }
            putOnByHand("a", on: tool, seeing: (92, 10))
            endedLogin = EndedLogin(hat: "a", title: "A")

            XCTAssertEqual(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool), "b")
        }
    }

    func testABlindSwitchDoesNotTakeOffAKeptHatForTheKeptLimit() {
        eachTool { tool in
            guard tool == .claudeCode else { return }
            putOnByHand("a", on: tool, seeing: (92, 10))
            blindness = UsageBlindness(
                missedPolls: 3,
                hasReadTheWornHatSinceItWentOn: true,
                fresh: ["b"],
                landedAPoll: true
            )

            XCTAssertNil(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool))
            XCTAssertNil(wearsAfterAPoll(["a": (92, 94), "b": (5, 5)], on: tool), "94% was read, 95% was not")
            XCTAssertEqual(hold, .putOnByHandAndBlind)
            XCTAssertEqual(wearsAfterAPoll(["a": (92, 96), "b": (5, 5)], on: tool), "b", "the week is another limit")
        }
    }

    func testAnAnswerWithoutTheKeptWindowDoesNotEndTheKeeping() {
        for resets in [start.addingTimeInterval(3 * 3600), nil] {
            for partial in [(session: nil, weekly: 10), (session: nil, weekly: nil)] as [(session: Int?, weekly: Int?)] {
                eachTool { tool in
                    sessionResets = resets
                    putOnByHand("a", on: tool, seeing: (92, 10))
                    _ = wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool)

                    XCTAssertNil(wearsAfterAPoll(["a": partial, "b": (5, 5)], on: tool))
                    XCTAssertNil(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool), "\(tool) \(partial)")
                }
            }
        }
    }

    func testAnAnswerWithoutTheKeptWeekDoesNotEndTheKeeping() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (10, 96))

            XCTAssertNil(wearsAfterAPoll(["a": (10, nil), "b": (5, 5)], on: tool))
            XCTAssertNil(wearsAfterAPoll(["a": (10, 96), "b": (5, 5)], on: tool), "\(tool)")
        }
    }

    func testAMissingWindowIsKeptOnlyUntilItsKnownReset() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (92, 10))
            _ = wearsAfterAPoll(["a": (nil, 10), "b": (5, 5)], on: tool, after: 4 * 3600)

            XCTAssertNil(kept(on: tool), "\(tool)")
        }
    }

    func testTheLaterResetTimeOfTheSameWindowCounts() {
        eachTool { tool in
            let first = start.addingTimeInterval(3 * 3600)
            for named in [[0, 40], [40, 0]] as [[TimeInterval]] {
                now = start
                sessionResets = first.addingTimeInterval(named[0])
                putOnByHand("a", on: tool, seeing: (92, 10))
                sessionResets = first.addingTimeInterval(named[1])
                XCTAssertNil(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool, after: 3 * 3600 - 60))

                XCTAssertNil(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool, after: 70), "\(tool) \(named)")
                sessionResets = first.addingTimeInterval(40)
                XCTAssertNil(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool, after: 5), "\(tool) \(named)")

                sessionResets = start.addingTimeInterval(8 * 3600)
                XCTAssertEqual(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool, after: 60), "b", "\(tool)")
            }
        }
    }

    func testAResetWhileTheFirstAnswerIsAwaitedIsNotHeldAgain() {
        for seen in [92, 89] {
            eachTool { tool in
                sessionResets = start.addingTimeInterval(60)
                putOnByHand("a", on: tool, seeing: (seen, 10))
                askedAt = start.addingTimeInterval(-1)
                XCTAssertNil(wearsAfterAPoll(["a": (seen, 10), "b": (5, 5)], on: tool, after: 90), "\(tool)")

                askedAt = nil
                sessionResets = start.addingTimeInterval(5 * 3600)
                XCTAssertEqual(wearsAfterAPoll(["a": (91, 10), "b": (5, 5)], on: tool), "b", "\(tool) \(seen)")
            }
        }
    }

    func testTheLaterResetTimeCountsAlsoWhenItComesAfterTheEarlierOne() {
        eachTool { tool in
            sessionResets = start.addingTimeInterval(600)
            putOnByHand("a", on: tool, seeing: (92, 10))
            XCTAssertNil(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool, after: 590))

            sessionResets = start.addingTimeInterval(640)
            XCTAssertNil(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool, after: 20), "\(tool)")

            sessionResets = start.addingTimeInterval(5 * 3600)
            XCTAssertEqual(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool, after: 60), "b", "\(tool)")
        }
    }

    func testTheFirstAnswerAddsAnotherLimitAndTheNextAnswerDoesNot() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (92, nil))
            XCTAssertNil(wearsAfterAPoll(["a": (93, 96), "b": (5, 5)], on: tool), "\(tool)")
            XCTAssertEqual(kept(on: tool)?.limits.map(\.limit), [.session, .weekly])
            XCTAssertNil(wearsAfterAPoll(["a": (93, 97), "b": (5, 5)], on: tool), "\(tool)")

            now = start
            worn = "a"
            putOnByHand("a", on: tool, seeing: (89, 96))
            XCTAssertNil(wearsAfterAPoll(["a": (91, 96), "b": (5, 5)], on: tool), "\(tool)")

            now = start
            putOnByHand("a", on: tool, seeing: (92, 10))
            XCTAssertNil(wearsAfterAPoll(["a": (93, 10), "b": (5, 5)], on: tool), "\(tool)")
            XCTAssertEqual(wearsAfterAPoll(["a": (93, 96), "b": (5, 5)], on: tool), "b", "\(tool)")
        }
    }

    func testAnAnswerAskedBeforeTheClickDoesNotTakeTheHatOff() {
        eachTool { tool in
            for late in [92, 100] {
                now = start
                putOnByHand("a", on: tool, seeing: (89, 10))
                askedAt = start.addingTimeInterval(-1)
                XCTAssertNil(wearsAfterAPoll(["a": (late, 10), "b": (5, 5)], on: tool), "\(tool) \(late)")

                askedAt = nil
                XCTAssertNil(wearsAfterAPoll(["a": (93, 10), "b": (5, 5)], on: tool), "\(tool)")
                XCTAssertEqual(kept(on: tool)?.limits.map(\.limit), [.session])
            }
        }
    }

    func testAnAnswerAskedBeforeTheClickDoesNotEndAKeptLimit() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (92, 10))
            askedAt = start.addingTimeInterval(-1)
            XCTAssertNil(wearsAfterAPoll(["a": (100, 10), "b": (5, 5)], on: tool), "\(tool)")

            askedAt = nil
            XCTAssertNil(wearsAfterAPoll(["a": (93, 10), "b": (5, 5)], on: tool), "\(tool)")
        }
    }

    func testAnOldAnswerCountsAgainWhenNoNewOneCameInTime() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (89, 10))
            askedAt = start.addingTimeInterval(-1)

            XCTAssertEqual(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool, after: 16 * 60), "b", "\(tool)")
        }
    }

    func testAThresholdMovedForAWhileDoesNotEndTheKeeping() {
        for between in [95, nil] {
            eachTool { tool in
                putOnByHand("a", on: tool, seeing: (92, 10))
                XCTAssertNil(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool))

                setTheSessionThreshold(between, on: tool)
                XCTAssertNil(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool))
                setTheSessionThreshold(90, on: tool)
                XCTAssertNil(wearsAfterAPoll(["a": (92, 10), "b": (5, 5)], on: tool), "\(tool) \(String(describing: between))")

                XCTAssertNil(wearsAfterAPoll(["a": (89, 10), "b": (5, 5)], on: tool))
                XCTAssertNil(kept(on: tool), "it fell below the threshold of the click")
            }
        }
    }

    private func setTheSessionThreshold(_ percent: Int?, on tool: Tool) {
        switch tool {
        case .claudeCode: settings.autoSwitch.sessionThresholdPercent = percent
        case .codex: settings.codexAutoSwitch.sessionThresholdPercent = percent
        }
    }

    func testARemovedHatIsForgotten() {
        eachTool { tool in
            putOnByHand("a", on: tool, seeing: (92, 10))

            settings.forgetInTheSwitches("b")
            XCTAssertNotNil(kept(on: tool))
            settings.forgetInTheSwitches("a")
            XCTAssertNil(kept(on: tool))
        }
    }

    func testAnUnknownFormOfTheKeptHatDoesNotLoseTheSettings() throws {
        let file = Data(#"{"gatewayPort":9000,"handWorn":{"hat":1},"codexHandWorn":"a"}"#.utf8)

        let read = try JSONDecoder().decode(AppSettings.self, from: file)

        XCTAssertEqual(read.gatewayPort, 9000)
        XCTAssertNil(read.handWorn)
        XCTAssertNil(read.codexHandWorn)
    }

    func testTheAppKeepsAndSettlesTheHandWornHat() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = { (name: String) in
            try String(contentsOf: root.appendingPathComponent("Sources/Hats/\(name).swift"), encoding: .utf8)
        }

        XCTAssertTrue(try source("AppDelegate+HandWear").contains("keepOn: { [weak self] in self?.keepOnTheHandWorn($0) }"))
        let kept = try source("AppDelegate+HandWorn")
        XCTAssertTrue(kept.contains("settings.keepOn(handWornClicks.take(hat.id), on: hat.wornTool)"))
        XCTAssertTrue(kept.contains("handWornClicks.settle(in: world, at: now)"))
        let claude = try source("AppDelegate+AutoSwitch")
        XCTAssertTrue(claude.contains(".keeping(settings.handWorn, at: Date())"))
        XCTAssertTrue(claude.contains("noteTheHandWorn(world.handWorn, in: \\.handWorn)"))
        XCTAssertTrue(claude.contains("handWornClicks.settle(in: world, at: now)"))
        let codex = try source("AppDelegate+CodexAutoSwitch")
        XCTAssertTrue(codex.contains("let handWorn = settleTheCodexHandWorn(rows: rows, keychain: keychain, at: now)"))
        XCTAssertEqual(codex.components(separatedBy: "handWorn: handWorn,").count, 3)
        let settles = try XCTUnwrap(codex.range(of: "settleTheCodexHandWorn(")).lowerBound
        let waits = try XCTUnwrap(codex.range(of: "guard !codexSwitch.isWearing else { return }")).lowerBound
        XCTAssertLessThan(settles, waits, "an answer that lands during a switch settles the hold too")
        XCTAssertTrue(try source("AppDelegate+CodexAutoChoice").contains("handWorn: settleTheCodexHandWorn(rows: rows"))
        XCTAssertTrue(try source("AppDelegate+HandWear").contains("noteTheClick: { [weak self] in self?.noteTheClick(on: $0) }"))
        XCTAssertTrue(try source("AppDelegate+HandWorn").contains("claude: usage.readings,"))
        XCTAssertTrue(try source("AppDelegate+Codex").contains(
            "written: { [weak self] in self?.noteTheWrittenCodexWear($0, of: id, then: done) }"
        ))
        XCTAssertTrue(try source("AppDelegate+UsageHeaders").contains("handWorn: settings.handWorn,"))
        XCTAssertTrue(try source("AppDelegate+UsageHeaders").contains("askedAt: wearing.flatMap { usage.askedAt[$0] }"))
        XCTAssertTrue(try source("AppDelegate+Redraw").contains(
            "hasNoLimits: usage.withoutLimits.ids.contains(hat.id)"
        ))
    }
}
