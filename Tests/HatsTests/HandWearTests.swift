import XCTest
@testable import Hats

final class HandWearTests: XCTestCase {
    private let since = Date(timeIntervalSince1970: 1_800_000_000)
    private var hats: [String: Account] = [:]
    private var worn: [Tool: String] = [:]
    private var answer = false
    private var asked: [String] = []
    private var settled = 0
    private var onConfirm: () -> Void = {}
    private var put: [String] = []
    private var keptOn: [String] = []
    private var putOver: [String?] = []
    private var shown: CLIConfiguration?
    private var putShownIn: [CLIConfiguration?] = []
    private var changes = true
    private var redraws = 0
    private var operations: [String] = []
    private var lines: [[String: String]] = []

    private var usage = CodexUsageBook()
    private var clickedOn: [String] = []
    private var noteTheClick: (Account) -> Void = { _ in }
    private var keep: (Account) -> Void = { _ in }

    private func createFlow(
        putting: ((Account, HandWear.Asked, @escaping (Bool) -> Void) -> Void)? = nil
    ) -> HandWearFlow {
        HandWearFlow(
            hat: { [unowned self] in hats[$0].map { usage.getHatWithItsDeadLogin($0, worn: worn[.codex]) } },
            worn: { [unowned self] in worn[$0] },
            shownIn: { [unowned self] in shown },
            settle: { [unowned self] work in
                settled += 1
                work()
            },
            confirm: { [unowned self] hat in
                asked.append(hat.id)
                onConfirm()
                return answer
            },
            put: putting ?? { [unowned self] hat, asked, done in
                put.append(hat.id)
                putOver.append(asked.over)
                putShownIn.append(asked.shownIn)
                done(changes)
            },
            redraw: { [unowned self] in redraws += 1 },
            journaling: { [unowned self] operation, line in
                operations.append(operation)
                lines.append(line)
            },
            noteTheClick: { [unowned self] hat in
                clickedOn.append(hat.id)
                noteTheClick(hat)
            },
            keepOn: { [unowned self] hat in
                keptOn.append(hat.id)
                keep(hat)
            }
        )
    }

    private func createHat(_ id: String, _ tool: Tool, onVacation: Bool) -> Account {
        var hat = Account(id: id, email: "\(id)@example.com", tool: tool)
        hat.hasStoredCredentials = true
        hat.identity = CLIIdentity(oauthAccount: [:], userID: "user-\(id)")
        hat.refreshExpiresAt = Date().addingTimeInterval(30 * 24 * 3600)
        hat.codexOwner = CodexOwner(userID: "user-\(id)", accountID: "acct-\(id)")
        hat.vacationSince = onVacation ? since : nil
        hats[id] = hat
        worn[tool] = "\(tool.rawValue)-worn-hat"

        return hat
    }

    private func eachTool(_ body: (Tool) throws -> Void) rethrows {
        for tool in Tool.allCases {
            hats = [:]
            worn = [:]
            asked = []
            put = []
            keptOn = []
            clickedOn = []
            putOver = []
            operations = []
            lines = []
            redraws = 0
            settled = 0
            onConfirm = {}
            changes = true
            try body(tool)
        }
    }

    func testAnOrdinaryHatIsPutOnWithNoQuestionAndOneLine() {
        eachTool { tool in
            let hat = createHat("0123456789ab-\(tool.rawValue)", tool, onVacation: false)

            createFlow().click(hat.id)

            XCTAssertEqual(asked, [], "\(tool)")
            XCTAssertEqual(settled, 0, "no dialog, so the popover is not closed for one")
            XCTAssertEqual(put, [hat.id])
            XCTAssertEqual(operations, ["wear.byHand"])
            XCTAssertEqual(lines, [[
                "from": "menu",
                "hat": "01234567",
                "onVacation": "false",
                "tool": HandWear.toolName(tool),
            ]])
        }
    }

    func testAClickAndASwitchBackKeepTheHatOnOnlyWhenItWentOn() {
        for from in [HandWear.From.menu, .switchBack] {
            eachTool { tool in
                let hat = createHat("0123456789ab-\(tool.rawValue)", tool, onVacation: false)
                changes = false
                createFlow().wear(hat.id, from: from)
                XCTAssertEqual(keptOn, [], "\(tool) \(from)")

                changes = true
                createFlow().wear(hat.id, from: from)
                XCTAssertEqual(keptOn, [hat.id], "\(tool) \(from)")
                XCTAssertEqual(clickedOn, [hat.id, hat.id], "\(tool) \(from)")
            }
        }
    }

    func testTheNumbersOfTheClickDecideWhenTheSwitchTakesTime() {
        eachTool { tool in
            let clicked = createHat("a", tool, onVacation: false)
            let other = createHat("b", tool, onVacation: false)
            var settings = AppSettings()
            settings.autoSwitch = AutoSwitchPolicy(isOn: true, order: ["a", "b"])
            settings.codexAutoSwitch = settings.autoSwitch
            var now = since
            var percent = 92
            let window = { (used: Int) in
                UsageReading(
                    session: UsageWindow(used: used, limit: 100, resetsAt: self.since.addingTimeInterval(3600)),
                    weekly: nil
                )
            }
            let rows = {
                [(clicked, percent), (other, 5)].map { hat, used in
                    HatRowState(
                        hat: hat,
                        isWearing: hat.id == "a",
                        usage: window(used),
                        usageTrouble: nil,
                        roomSeenAt: now,
                        askedAt: now,
                        now: now
                    )
                }
            }
            var clicks = HandWornClicks()
            noteTheClick = {
                clicks.note(settings.createHold(on: $0, claude: ["a": window(percent)], codexRows: rows(), at: now))
            }
            keep = { settings.keepOn(clicks.take($0.id), on: $0.wornTool) }
            var finish: (Bool) -> Void = { _ in }

            createFlow(putting: { _, _, done in finish = done }).click("a")
            percent = 100
            now = since.addingTimeInterval(30)
            finish(true)

            let world = CodexAutoSwitch.world(of: rows(), keychain: .answering, at: now)
            let kept = tool == .codex ? settings.codexHandWorn : settings.handWorn
            XCTAssertEqual(kept?.limits.map(\.wasFull), [false, false], "\(tool)")
            let outcome = AutoSwitchEngine.outcome(
                policy: settings.autoSwitch,
                world: world.keeping(kept, at: now),
                now: now
            )
            XCTAssertEqual(outcome.wearsHat, "b", "\(tool): the person saw 92%, not 100%")
        }
    }

    func testAHatOnVacationIsPutOnAfterWearIt() {
        eachTool { tool in
            let hat = createHat("abcdef0123-\(tool.rawValue)", tool, onVacation: true)
            answer = true

            createFlow().click(hat.id)

            XCTAssertEqual(asked, [hat.id], "\(tool)")
            XCTAssertEqual(settled, 1, "the dialog waits until the popover is closed")
            XCTAssertEqual(put, [hat.id])
            XCTAssertEqual(operations, ["wear.byHand"])
            XCTAssertEqual(lines.first?["onVacation"], "true")
            XCTAssertEqual(lines.first?["from"], "menu")
        }
    }

    func testCancelOnAHatOnVacationChangesNothingAndWritesTheRefusal() {
        eachTool { tool in
            let hat = createHat("abcdef0123-\(tool.rawValue)", tool, onVacation: true)
            answer = false

            createFlow().click(hat.id)

            XCTAssertEqual(put, [], "\(tool)")
            XCTAssertEqual(hats[hat.id]?.vacationSince, since, "the vacation stays")
            XCTAssertEqual(operations, ["wear.declined"])
            XCTAssertEqual(lines, [[
                "hat": "abcdef01",
                "reason": "onVacation",
                "tool": HandWear.toolName(tool),
            ]])
        }
    }

    func testAnotherWornHatAfterTheAnswerLeavesTheHatOff() {
        eachTool { tool in
            let hat = createHat("abcdef0123-\(tool.rawValue)", tool, onVacation: true)
            answer = true
            onConfirm = { [unowned self] in worn[tool] = "someone-else" }

            createFlow().click(hat.id)

            XCTAssertEqual(put, [], "\(tool)")
            XCTAssertEqual(operations, [])
            XCTAssertEqual(redraws, 1, "the menu is drawn again so the click can be repeated")
        }
    }

    func testAChangedVacationMarkAfterTheAnswerLeavesTheHatOff() {
        eachTool { tool in
            let hat = createHat("abcdef0123-\(tool.rawValue)", tool, onVacation: true)
            answer = true
            onConfirm = { [unowned self] in hats[hat.id]?.vacationSince = since.addingTimeInterval(60) }

            createFlow().click(hat.id)

            XCTAssertEqual(put, [], "\(tool)")
            XCTAssertEqual(operations, [])
        }
    }

    func testAHatRemovedBeforeTheAnswerIsNotPutOn() {
        eachTool { tool in
            let hat = createHat("abcdef0123-\(tool.rawValue)", tool, onVacation: true)
            answer = true
            onConfirm = { [unowned self] in hats[hat.id] = nil }

            createFlow().click(hat.id)

            XCTAssertEqual(put, [], "\(tool)")
            XCTAssertEqual(operations, [])
        }
    }

    func testAWearThatChangedNothingWritesNoLine() {
        eachTool { tool in
            let hat = createHat("abcdef0123-\(tool.rawValue)", tool, onVacation: false)
            changes = false

            createFlow().click(hat.id)

            XCTAssertEqual(put, [hat.id], "\(tool)")
            XCTAssertEqual(operations, [], "a put that reports no change writes no hand-wear line")
        }
    }

    func testSwitchBackAsksNothingEvenOnVacationAndSaysWhereItCameFrom() {
        eachTool { tool in
            for onVacation in [false, true] {
                operations = []
                lines = []
                asked = []
                let hat = createHat("abcdef0123-\(tool.rawValue)", tool, onVacation: onVacation)

                createFlow().wear(hat.id, from: .switchBack)

                XCTAssertEqual(asked, [], "\(tool) \(onVacation)")
                XCTAssertEqual(operations, ["wear.byHand"])
                XCTAssertEqual(lines.first?["from"], "switchBack")
                XCTAssertEqual(lines.first?["onVacation"], String(onVacation))
            }
        }
    }

    func testOnlyAConfirmedWearNamesTheHatThatMustStillBeOn() {
        eachTool { tool in
            let plain = createHat("0123456789ab-\(tool.rawValue)", tool, onVacation: false)
            let away = createHat("abcdef0123-\(tool.rawValue)", tool, onVacation: true)
            answer = true

            createFlow().click(plain.id)
            createFlow().click(away.id)
            createFlow().wear(away.id, from: .switchBack)

            XCTAssertEqual(putOver, [nil, "\(tool.rawValue)-worn-hat", nil], "\(tool)")
        }
    }

    func testALoginThatLapsedWhileTheQuestionWasOpenLeavesTheHatOff() {
        eachTool { tool in
            let hat = createHat("abcdef0123-\(tool.rawValue)", tool, onVacation: true)
            answer = true
            onConfirm = { [unowned self] in hats[hat.id]?.authRefusedAt = Date() }

            createFlow().click(hat.id)

            XCTAssertEqual(put, [], "\(tool)")
            XCTAssertEqual(operations, [])
            XCTAssertEqual(redraws, 1)
        }
    }

    func testSwitchBackDoesNotPutOnAHatWhoseLoginDiedMeanwhile() {
        eachTool { tool in
            usage = CodexUsageBook()
            let hat = createHat("abcdef0123-\(tool.rawValue)", tool, onVacation: false)
            switch tool {
            case .claudeCode: hats[hat.id]?.authRefusedAt = Date()
            case .codex: usage.record(.failed(.notStored), for: hat.id, sentAt: Date(), every: 60)
            }

            createFlow().wear(hat.id, from: .switchBack)

            XCTAssertEqual(put, [], "\(tool)")
            XCTAssertEqual(operations, [])
            XCTAssertEqual(redraws, 1, "the menu shows the hat as blocked")
        }
    }

    func testACodexLoginFoundDeadWhileTheQuestionWasOpenLeavesTheHatOff() throws {
        let hat = createHat("abcdef0123", .codex, onVacation: true)
        answer = true
        onConfirm = { [unowned self] in
            usage.record(.failed(.notStored), for: hat.id, sentAt: Date(), every: 60)
        }

        createFlow().click(hat.id)

        XCTAssertEqual(asked, [hat.id])
        XCTAssertEqual(put, [])
        XCTAssertEqual(redraws, 1)
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats/AppDelegate+HandWear.swift")
        XCTAssertTrue(try String(contentsOf: source, encoding: .utf8).contains(
            "return self.codex.usage.book.getHatWithItsDeadLogin(stored, worn: self.store.codexActiveID)"
        ), "the app gives the flow the same hat")
    }

    func testAClickOnAHatNoLongerListedRedrawsTheMenu() {
        createFlow().click("gone")

        XCTAssertEqual(asked, [])
        XCTAssertEqual(put, [])
        XCTAssertEqual(redraws, 1, "the row of a hat that is gone leaves the menu")
    }

    func testASwitchBackToAHatNoLongerListedRedrawsTheMenu() {
        eachTool { tool in
            createFlow().wear("gone-\(tool.rawValue)", from: .switchBack)

            XCTAssertEqual(put, [], "\(tool)")
            XCTAssertEqual(redraws, 1, "the banner whose record was just dropped goes away")
        }
    }

    func testOnlyTheHandWearFlowWritesTheHandWearLines() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats")
        let names = try FileManager.default.contentsOfDirectory(atPath: sources.path).filter { $0.hasSuffix(".swift") }
        var writers: [String] = []
        for name in names {
            let text = try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8)
            if text.contains("\"wear.byHand\"") || text.contains("\"wear.declined\"") { writers.append(name) }
        }

        XCTAssertGreaterThan(names.count, 100, "the sources were found")
        XCTAssertEqual(writers, ["HandWear.swift"],
                       "an automatic switch reaches activate and the Codex desk, never these lines")
    }

    func testTheLinesCarryNoAddress() {
        let hat = createHat("abcdef0123", .codex, onVacation: true)

        for line in [HandWear.wornLine(hat, from: .menu), HandWear.declinedLine(hat)] {
            XCTAssertFalse(line.values.contains { $0.contains("@") }, "\(line)")
        }
    }

    func testOnlyAWornCodexOutcomeIsAChange() {
        XCTAssertTrue(HandWear.hasChanged(by: .success(.worn(target: "a", outgoing: nil, parked: nil))))
        XCTAssertFalse(HandWear.hasChanged(by: .success(.alreadyWorn("a"))))
        XCTAssertFalse(HandWear.hasChanged(by: .failure(CodexError.noOwner)))
        XCTAssertFalse(HandWear.hasChanged(by: .failure(CodexError.rolledBack("x"))))
        XCTAssertTrue(
            HandWear.hasChanged(by: .failure(CodexError.rollbackFailed(cause: "x", rollback: "y"))),
            "the new login stayed in the file"
        )
    }

    func testTheTitleSaysThatTheHatIsOnWhenItIs() {
        let notSaved = WornButNotSaved(cause: SwitchError.identityUnknown)
        XCTAssertEqual(HandWear.getTitle(of: notSaved), "The hat is on, but Hats could not save that")
        XCTAssertEqual(HandWear.getTitle(of: SwitchError.identityUnknown), "Could not put that hat on")
    }

    func testTheButtonsToSwitchBackPutTheHatOnWithoutTheVacationQuestion() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for (file, function) in [
            ("AppDelegate+AutoSwitch", "func switchBack() {"),
            ("AppDelegate+CodexAutoSwitchToggle", "func switchBackCodex() {"),
        ] {
            let text = try String(contentsOf: root.appendingPathComponent("Sources/Hats/\(file).swift"), encoding: .utf8)
            let body = try XCTUnwrap(text.components(separatedBy: function).last?.components(separatedBy: "\n    }").first)
            XCTAssertTrue(body.contains("wearByHand(record.from, from: .switchBack)"), file)
        }
    }

    func testTheDialogNamesTheHatAndItsAddressWhenTheyDiffer() {
        var hat = Account(id: "a", email: "a@example.com")
        XCTAssertEqual(HatsCopy.wearingOnVacation(hat).title, "Put on a@example.com? It is on vacation")
        hat.name = "Work"
        let prompt = HatsCopy.wearingOnVacation(hat)

        XCTAssertEqual(prompt.title, "Put on Work (a@example.com)? It is on vacation")
        XCTAssertEqual(prompt.text, "Auto-switch skips this hat. It stays on vacation after you put it on.")
        XCTAssertEqual(prompt.buttons, ["Wear it", "Cancel"])
        XCTAssertEqual(HatDialogs.wearingOnVacationKeys, .enterCancels,
                       "Return and Escape on this question answer Cancel, not Wear it")
    }

    func testThePutCarriesTheConfigurationTheClickSaw() {
        let folders = ["/one", "/two"].map { CLIConfiguration(variables: [:], source: .liveCLI, home: $0) }
        var away = Account(id: "away", email: "away@b.com")
        away.hasStoredCredentials = true
        away.identity = CLIIdentity(oauthAccount: ["emailAddress": .string("away@b.com")], userID: nil)
        away.vacationSince = Date()
        hats = ["away": away]
        answer = true
        shown = folders[0]
        onConfirm = { [unowned self] in shown = folders[1] }

        createFlow().click("away")
        createFlow().wear("away", from: .switchBack)

        XCTAssertEqual(putShownIn, folders)
    }
}
