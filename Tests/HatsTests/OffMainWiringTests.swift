import XCTest
@testable import Hats

final class OffMainWiringTests: XCTestCase {
    private var sources: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats")
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8)
    }

    private func getFiles(with call: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: sources.path)
            .filter { $0.hasSuffix(".swift") }
            .filter { try source($0).contains(call) }
            .sorted()
    }

    func testEveryDoorToASlowQuestionIsKnown() throws {
        for (call, files) in [
            (".cliStatus(", ["LiveIdentity.swift"]),
            ("getLiveIdentity(using:", ["ClaudeQuestion.swift", "LoginWatchWorld.swift"]),
            (".currentCopy()", ["LoginFlow+Begin.swift"]),
            (".copyForSignIn(", ["LoginFlow+Begin.swift", "LoginFlow+Start.swift"]),
            ("noteASignIn()", ["LoginFlow.swift"]),
            ("fetchingTokenIdentity", ["AccountStore+Identity.swift", "AccountStore.swift", "ClaudeQuestion.swift"]),
            ("findCredentialServices(world: system)", ["ClaudeQuestion.swift", "UsageWorld.swift"]),
            ("findConfiguration(", [
                "AccountStore+Sync.swift",
                "ClaudeQuestion.swift",
                "LoginFlow+Begin.swift",
                "ShownLoginDesk+SignIn.swift",
            ]),
            ("liveAccountAddress", ["GatewayProcess.swift", "GatewayServer.swift"]),
            ("SessionDiscovery.everySessionSeenRecently", [
                "CLIState.swift",
                "GatewayServer.swift",
                "SeenSessions.swift",
            ]),
        ] {
            XCTAssertEqual(try getFiles(with: call), files, "\(call): a new caller must not ask on the main thread")
        }
    }

    func testTheMenuIsDrawnBeforeTheQuestionAndDecidesAfterTheAnswer() throws {
        let main = try source("main.swift")
        let opening = try XCTUnwrap(main.components(separatedBy: "popover.willShow = ").last)
        let marks = try [
            "self?.redraw()",
            "syncWithTheCurrentConfiguration(reportingErrors: false) { [weak self] _ in",
            "decideEverySwitch(from: .thePopoverOpened)",
            "askTheSilentKeychainAgain(since: openedAt)",
        ].map { try XCTUnwrap(opening.range(of: $0), $0).lowerBound }

        XCTAssertEqual(marks, marks.sorted())
    }

    func testTheQuitStopsTheTurnsFirst() throws {
        let main = try source("main.swift")

        XCTAssertTrue(main.contains("applicationWillTerminate(_ notification: Notification) {\n        store.turns.stop()\n"))
    }

    func testAClickShowsTheChangeAndTheHandGoesFirst() throws {
        let hand = try source("AppDelegate+HandWear.swift")
        XCTAssertTrue(hand.contains("guard changing == nil, shownLogin.canStartASwitch(byHand: true)"))
        XCTAssertTrue(hand.contains("changing = id"))
        XCTAssertTrue(try source("AppDelegate+Redraw.swift").contains("snapshot.changing = changing\n"))
        XCTAssertTrue(hand.contains("HatClicked(hat)"))
        XCTAssertTrue(hand.contains(
            "requireStillWanted: { [store] in try clicked.requireStillReady(among: store.claudeHats) }"
        ))
        let auto = try source("AppDelegate+AutoSwitch.swift")
        XCTAssertTrue(auto.contains("guard changing == nil else { return }"))
        XCTAssertTrue(auto.contains(
            "policy: settings.autoSwitch,\n                    world: getAutoSwitchWorld(from: call),"
        ))
    }

    func testTheOfferToSwitchBackStaysUntilTheSwitchIsDone() throws {
        let auto = try source("AppDelegate+AutoSwitch.swift")
        let back = try XCTUnwrap(auto.components(separatedBy: "func switchBack() {").last)

        XCTAssertFalse(back.contains("autoSwitchRecord = nil"))
        XCTAssertTrue(back.contains("settings.autoSwitchRecord?.seenInPopover = false"))
        XCTAssertTrue(try source("AppDelegate+HandWear.swift").contains(
            "guard HandWear.isWorn(after: result) else { return }\n                settings.autoSwitchRecord = nil"
        ))
    }

    func testTheSessionsAreReadOffTheMainThreadOnceForAllWhoAsk() {
        let reads = Locked(0)
        let onMain = Locked(0)
        let gate = Gate()
        gate.hold()
        let seen = SeenSessions {
            if Thread.isMainThread { onMain.mutate { $0 += 1 } }
            reads.mutate { $0 += 1 }
            gate.pass()
            return nil
        }
        var answers = 0
        for _ in 1...3 { seen.look { _ in answers += 1 } }
        XCTAssertNil(seen.latest as Any?, "nothing is known yet")
        gate.open()
        runTheMainLoop(until: { answers == 3 })

        XCTAssertEqual(reads.value, 1)
        XCTAssertEqual(onMain.value, 0)
        seen.lookAgainWhenOld { answers += 1 }
        XCTAssertEqual(reads.value, 1, "a redraw after the answer does not start the next look")
        XCTAssertEqual(answers, 3)
    }
}
