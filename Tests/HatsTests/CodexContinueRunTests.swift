import XCTest
@testable import Hats

final class CodexContinueRunTests: XCTestCase {
    private let session = "01a1f45d-1f8b-70d2-9802-e99966ada0d2"
    private var root: URL!
    private var codex: URL!
    private var notes: URL!
    private let logged = Locked<[(String, [String: String])]>([])
    private let made = Locked<[FakeServiceLink]>([])
    private var runs: [CodexContinueRun] = []
    private var now = Date()
    private let on = CodexContinueRun.Wish(isOn: true, warnPercent: 60, savePercent: 70)

    private var lines: [(String, [String: String])] { logged.value }
    private var links: [FakeServiceLink] { made.value }

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("hats-ccr-\(UUID().uuidString)")
        root = base.appendingPathComponent("state")
        codex = base.appendingPathComponent("codex")
        notes = base.appendingPathComponent(CodexNotes.folderName)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(CodexContinue.folderName),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try Data("note".utf8).write(to: notes.appendingPathComponent("\(session).md"))
        logged.value = []
        made.value = []
        runs = []
    }

    override func tearDown() {
        runs.forEach { $0.stop() }
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
        super.tearDown()
    }

    private func makeRun(lookEvery: TimeInterval = 3600, connect: CodexContinueRun.Connect? = nil) -> CodexContinueRun {
        let run = CodexContinueRun(
            root: root,
            codex: codex,
            notes: notes,
            lookEvery: lookEvery,
            connect: connect ?? { [made] _ in
                let link = FakeServiceLink()
                made.mutate { $0.append(link) }
                return link
            },
            log: { [logged] name, details in logged.mutate { $0.append((name, details)) } },
            now: { [unowned self] in now }
        )
        runs.append(run)
        return run
    }

    private func serviceIsUp() throws {
        let socket = codex.appendingPathComponent(CodexContinueRun.socketPath)
        try FileManager.default.createDirectory(at: socket.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: socket)
    }

    private func window(_ percent: Int, _ event: String = "Stop", ago: TimeInterval = 25) throws {
        let stamp = ISO8601DateFormatter().string(from: now.addingTimeInterval(-ago))
        let text = #"{"session": "\#(session)", "window": 475000, "percent": \#(percent), "event": "\#(event)", "#
            + #""written_at": "\#(stamp)"}"#
        let url = root.appendingPathComponent(CodexContinue.folderName).appendingPathComponent("\(session).json")
        try Data(text.utf8).write(to: url)
    }

    private func settle(_ run: CodexContinueRun, _ wish: CodexContinueRun.Wish) {
        run.configure(wish)
        run.lookNow()
    }

    func testATurnEndedPastTheSaveThresholdIsContinuedOnceAndLogged() throws {
        try serviceIsUp()
        try window(72)
        let run = makeRun()
        settle(run, on)
        XCTAssertEqual(links.first?.steps, [
            "read",
            "read",
            "turns",
            "read",
            "compact",
            "read",
            "turn",
        ])
        XCTAssertEqual(links.first?.isClosed, true)
        XCTAssertEqual(lines.map(\.0), ["codexContinue.done"])
        XCTAssertEqual(lines.first?.1, [
            "session": session,
            "percent": "72",
            "compactedBy": "hats",
        ])
        now += 30
        try window(76, ago: 25)
        run.lookNow()
        XCTAssertEqual(links.count, 1, "past the threshold again after the action: nothing until below the warning")
    }

    func testTheRunLooksByItselfOnceConfigured() throws {
        try serviceIsUp()
        try window(72)
        makeRun(lookEvery: 0.05).configure(on)
        let deadline = Date().addingTimeInterval(3)
        while lines.isEmpty, Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertEqual(lines.map(\.0), ["codexContinue.done"])
    }

    func testWithoutANoteTheThreadIsLeftAlone() throws {
        try serviceIsUp()
        try window(72)
        try FileManager.default.removeItem(at: notes.appendingPathComponent("\(session).md"))
        settle(makeRun(), on)
        XCTAssertTrue(links.isEmpty)
        XCTAssertEqual(lines.map(\.0), ["codexContinue.skipped"])
        XCTAssertEqual(lines.first?.1["reason"], "noNote")
    }

    private func handed(_ offset: Int = 0, at ago: TimeInterval, isStale: Bool) throws {
        var info = stat()
        XCTAssertEqual(lstat(notes.appendingPathComponent("\(session).md").path, &info), 0)
        let written = info.st_mtimespec.tv_sec * 1_000_000_000 + info.st_mtimespec.tv_nsec + offset
        let stamp = ISO8601DateFormatter().string(from: now.addingTimeInterval(-ago))
        let text = #"{"announced": false, "handed": \#(written), "handed_at": "\#(stamp)", "stale": \#(isStale)}"#
        try Data(text.utf8).write(to: notes.appendingPathComponent("\(session).state.json"))
    }

    private func assertSkippedAsStale(line: UInt = #line) {
        XCTAssertTrue(links.isEmpty, line: line)
        XCTAssertEqual(lines.map(\.0), ["codexContinue.skipped"], line: line)
        XCTAssertEqual(lines.first?.1["reason"], "staleNote", line: line)
    }

    func testANoteUnchangedSinceAnEarlierCompactionStartsNoTurn() throws {
        try serviceIsUp()
        try window(72)
        try handed(at: 3600, isStale: false)
        let run = makeRun()
        settle(run, on)
        assertSkippedAsStale()
        run.lookNow()
        XCTAssertEqual(lines.count, 1)
    }

    func testANoteCodexJustHandedBackASecondTimeStartsNoTurn() throws {
        try serviceIsUp()
        try window(72)
        try handed(at: 10, isStale: true)
        settle(makeRun(), on)
        assertSkippedAsStale()
    }

    func testANoteCodexJustHandedBackForTheFirstTimeIsContinued() throws {
        try serviceIsUp()
        try window(72)
        try handed(at: 10, isStale: false)
        settle(makeRun(), on)
        XCTAssertEqual(lines.map(\.0), ["codexContinue.done"])
    }

    func testANoteRewrittenSinceTheLastCompactionIsContinued() throws {
        try serviceIsUp()
        try window(72)
        try handed(-1, at: 3600, isStale: true)
        settle(makeRun(), on)
        XCTAssertEqual(lines.map(\.0), ["codexContinue.done"])
    }

    private func handedAndEnded(_ handedAt: String, _ endedAt: String) throws -> Bool {
        var info = stat()
        XCTAssertEqual(lstat(notes.appendingPathComponent("\(session).md").path, &info), 0)
        let written = info.st_mtimespec.tv_sec * 1_000_000_000 + info.st_mtimespec.tv_nsec
        let text = #"{"handed": \#(written), "handed_at": "\#(handedAt)", "stale": false}"#
        try Data(text.utf8).write(to: notes.appendingPathComponent("\(session).state.json"))

        return CodexNotes.isStale(for: session, endedAt: try XCTUnwrap(CodexContinue.findTime(endedAt)), in: notes)
    }

    func testAHandOverAndTheEndOfATurnInOneSecondAreOrdered() throws {
        XCTAssertTrue(try handedAndEnded("2026-12-01T12:00:00.100Z", "2026-12-01T12:00:00.900Z"), "handed, then the turn ended")
        XCTAssertFalse(try handedAndEnded("2026-12-01T12:00:00.900Z", "2026-12-01T12:00:00.100Z"), "the turn ended, then handed")
    }

    func testTimesInWholeSecondsAreStillRead() throws {
        XCTAssertTrue(try handedAndEnded("2026-12-01T12:00:00Z", "2026-12-01T12:00:01Z"))
        XCTAssertFalse(try handedAndEnded("2026-12-01T12:00:01Z", "2026-12-01T12:00:00Z"))
        XCTAssertFalse(try handedAndEnded("2026-12-01T12:00:00Z", "2026-12-01T12:00:00.900Z"), "the order is not known")
        XCTAssertFalse(try handedAndEnded("2026-12-01T12:00:00.900Z", "2026-12-01T12:00:00Z"), "the order is not known")
        XCTAssertTrue(try handedAndEnded("2026-12-01T12:00:00.100Z", "2026-12-01T12:00:01Z"))
    }

    func testTheNoteOnContinuingNamesTheNoteItNeeds() {
        XCTAssertTrue(HatsCopy.continueCodexNote.contains("a resume note written since its last compaction"))
    }

    func testAStateWithoutAHandOverOrOneThatCannotBeReadChangesNothing() throws {
        try serviceIsUp()
        let state = notes.appendingPathComponent("\(session).state.json")
        for text in ["not json", "[]", #"{"announced": false, "loud": 0}"#, #"{"handed": "x", "stale": true}"#] {
            logged.value = []
            try window(72)
            try Data(text.utf8).write(to: state)
            settle(makeRun(), on)
            XCTAssertEqual(lines.map(\.0), ["codexContinue.done"], text)
        }
    }

    func testANotesFolderOthersCanEnterCountsAsNoNote() throws {
        try serviceIsUp()
        try window(72)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notes.path)
        settle(makeRun(), on)
        XCTAssertTrue(links.isEmpty)
        XCTAssertEqual(lines.first?.1["reason"], "noNote")
    }

    func testWithTheSwitchOffHatsSaysNothingAndDoesNothing() throws {
        try serviceIsUp()
        try window(72)
        settle(makeRun(), CodexContinueRun.Wish(isOn: false, warnPercent: 60, savePercent: 70))
        XCTAssertTrue(links.isEmpty)
        XCTAssertTrue(lines.isEmpty)
    }

    func testWithTheSaveThresholdOffNothingHappens() throws {
        try serviceIsUp()
        try window(72)
        settle(makeRun(), CodexContinueRun.Wish(isOn: true, warnPercent: 60, savePercent: nil))
        XCTAssertTrue(links.isEmpty)
        XCTAssertTrue(lines.isEmpty)
    }

    func testBelowTheSaveThresholdNothingHappens() throws {
        try serviceIsUp()
        try window(65)
        settle(makeRun(), on)
        XCTAssertTrue(links.isEmpty)
        XCTAssertTrue(lines.isEmpty)
    }

    func testWithoutTheServiceItIsSkippedOnceAndTriedAgainLater() throws {
        try window(72)
        let run = makeRun()
        settle(run, on)
        run.lookNow()
        XCTAssertEqual(lines.map(\.0), ["codexContinue.skipped"])
        XCTAssertEqual(lines.first?.1["reason"], "noService")
        try serviceIsUp()
        run.lookNow()
        XCTAssertEqual(lines.map(\.0), ["codexContinue.skipped", "codexContinue.done"])
    }

    func testAConnectionThatCannotBeMadeIsNoService() throws {
        try serviceIsUp()
        try window(72)
        let run = makeRun { _ in throw CodexServiceError.noService("connection refused") }
        settle(run, on)
        run.lookNow()
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines.first?.1["reason"], "noService")
    }

    func testAFailedHandshakeIsConnectFailedAndThatEndOfTurnIsNotTriedAgain() throws {
        try serviceIsUp()
        try window(72)
        let tries = Locked(0)
        let run = makeRun { _ in
            tries.mutate { $0 += 1 }
            throw CodexServiceError.handshake("status 403")
        }
        settle(run, on)
        run.lookNow()
        XCTAssertEqual(tries.value, 1)
        XCTAssertEqual(lines.map(\.0), ["codexContinue.failed"])
        XCTAssertEqual(lines.first?.1["reason"], "connectFailed")
        XCTAssertEqual(lines.first?.1["detail"], "status 403")
    }

    func testACompactionThatTimesOutIsNotRetriedUntilBelowTheWarningThreshold() throws {
        try serviceIsUp()
        try window(72)
        let run = makeRun { [made] _ in
            let link = FakeServiceLink()
            link.compaction = .success(.timedOut)
            made.mutate { $0.append(link) }
            return link
        }
        settle(run, on)
        XCTAssertEqual(lines.first?.1["reason"], "compactTimeout")
        now += 30
        try window(74, ago: 25)
        run.lookNow()
        XCTAssertEqual(links.count, 1, "a later end of turn past the threshold is not tried")
        now += 30
        try window(30, ago: 25)
        run.lookNow()
        now += 30
        try window(73, ago: 25)
        run.lookNow()
        XCTAssertEqual(links.count, 2, "below the warning threshold arms it again")
    }

    func testACompactionThatStopsForAnotherReasonIsWrittenToTheJournalAgain() throws {
        try serviceIsUp()
        let statuses = Locked([
            "systemError",
            "notLoaded",
            "notLoaded",
        ])
        let run = makeRun { _ in
            let link = FakeServiceLink()
            statuses.mutate { link.compaction = .success(.stopped($0.removeFirst())) }
            return link
        }
        run.configure(on)
        for _ in 1...3 {
            try window(30)
            run.lookNow()
            now += 30
            try window(73)
            run.lookNow()
            now += 30
        }

        XCTAssertEqual(statuses.value, [], "every end of turn was acted on")
        XCTAssertEqual(lines.map { $0.1["detail"] }, [
            "the thread went to systemError instead of idle",
            "the thread went to notLoaded instead of idle",
        ])
    }

    func testASecondSessionWhoseTurnEndedAgainWhileTheFirstWasCompactedIsReadAgain() throws {
        let other = "01a1f45d-1f8b-70d2-9802-e99966ada0d3"
        try Data("note".utf8).write(to: notes.appendingPathComponent("\(other).md"))
        try serviceIsUp()
        let folder = root.appendingPathComponent(CodexContinue.folderName)
        let write = { [now] (id: String, percent: Int, ago: TimeInterval) in
            let stamp = ISO8601DateFormatter().string(from: now.addingTimeInterval(-ago))
            let text = #"{"session": "\#(id)", "window": 475000, "percent": \#(percent), "event": "Stop", "#
                + #""written_at": "\#(stamp)"}"#
            try Data(text.utf8).write(to: folder.appendingPathComponent("\(id).json"))
        }
        let first = session
        try write(first, 72, 25)
        try write(other, 74, 25)
        let run = makeRun { [made] _ in
            let link = FakeServiceLink()
            made.mutate { $0.append(link) }
            if made.value.count == 1 {
                try write(first, 30, 21)
                try write(other, 30, 21)
            }
            return link
        }

        settle(run, on)

        XCTAssertEqual(links.count, 1,
                       "the other session ended a new turn below the threshold while the first was compacted")
    }

    func testAnEndOfTurnThatAgedPastTenMinutesWhileWaitingIsLeftAlone() throws {
        try serviceIsUp()
        try window(72, ago: CodexContinue.freshFor + 1)
        settle(makeRun(), on)
        XCTAssertTrue(links.isEmpty)
    }

    private func makeShapedRun(_ shape: @escaping (FakeServiceLink) -> Void) -> CodexContinueRun {
        makeRun { [made] _ in
            let link = FakeServiceLink()
            shape(link)
            made.mutate { $0.append(link) }
            return link
        }
    }

    private static let busy = CodexThreadState(
        status: "active",
        isEphemeral: false,
        hasPath: true,
        isRoot: true
    )

    func testAThreadStillBusyWithTheCompactionOfCodexIsWaitedForAndContinuedWithoutASecondCompaction() throws {
        try serviceIsUp()
        try window(72)
        let run = makeShapedRun { link in
            link.reads = [
                .success(Self.busy),
            ]
            link.lastTurn = .success([
                "userMessage",
                "agentMessage",
                "contextCompaction",
            ])
        }
        settle(run, on)
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links[0].steps.filter { $0 == "compact" }.count, 0)
        XCTAssertEqual(links[0].steps.filter { $0 == "turn" }.count, 1)
        XCTAssertTrue(links[0].steps.contains("wait"))
        XCTAssertEqual(lines.map(\.0), [
            "codexContinue.done",
        ])
        XCTAssertEqual(lines.first?.1, [
            "session": session,
            "percent": "72",
            "compactedBy": "codex",
        ])
        now += 30
        try window(76, ago: 25)
        run.lookNow()
        XCTAssertEqual(
            links.count,
            1,
            "skipping its own compaction still counts as acted on"
        )
    }

    func testAThreadNotIdleWithin60SecondsIsSkippedAsActiveOnce() throws {
        try serviceIsUp()
        try window(72)
        let run = makeShapedRun { link in
            link.reads = [
                .success(Self.busy),
            ]
            link.quiet = .success(.timedOut)
        }
        settle(run, on)
        run.lookNow()
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(lines.map(\.0), ["codexContinue.skipped"])
        XCTAssertEqual(lines.first?.1["reason"], "active")
        XCTAssertEqual(lines.first?.1["detail"], "no idle within 60 s")
        XCTAssertFalse(links[0].steps.contains("compact"))
    }

    func testAUserTurnEndedDuringTheWaitIsSkippedAsANewTurnAndTheOldEndOfTurnIsNotTriedAgain() throws {
        try serviceIsUp()
        try window(72)
        let run = makeShapedRun { [unowned self] link in
            link.reads = [
                .success(FakeServiceLink.idle),
                .success(Self.busy),
            ]
            link.onQuiet = { try? self.window(74, ago: 2) }
        }
        settle(run, on)
        run.lookNow()
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(lines.map(\.0), [
            "codexContinue.skipped",
        ])
        XCTAssertEqual(lines.first?.1["reason"], "newTurn")
        XCTAssertFalse(links[0].steps.contains("compact"))
        XCTAssertFalse(links[0].steps.contains("turn"))
    }

    func testAMarkOtherThanAnEndOfTurnWrittenDuringTheWaitIsNoNewTurn() throws {
        try serviceIsUp()
        try window(72)
        let run = makeShapedRun { [unowned self] link in
            link.reads = [
                .success(Self.busy),
            ]
            link.lastTurn = .success([
                "userMessage",
                "agentMessage",
                "contextCompaction",
            ])
            link.onQuiet = {
                try? self.window(
                    74,
                    "PostToolUse",
                    ago: 2
                )
            }
        }
        settle(run, on)
        XCTAssertEqual(lines.map(\.0), [
            "codexContinue.done",
        ])
    }

    func testTurnsTheServiceDoesNotGiveAreLoggedAsADetailOfTheCompactionByHats() throws {
        try serviceIsUp()
        try window(72)
        settle(makeShapedRun { $0.lastTurn = .failure(.timedOut("thread/turns/list")) }, on)
        XCTAssertEqual(lines.first?.1, [
            "session": session,
            "percent": "72",
            "compactedBy": "hats",
            "detail": "turnsFailed timedOut: thread/turns/list",
        ])
    }

    func testAWaitedThreadCodexDidNotCompactIsSkippedOnceAndNotTriedAgain() throws {
        try serviceIsUp()
        try window(72)
        let run = makeShapedRun {
            $0.reads = [
                .success(Self.busy),
            ]
        }
        settle(run, on)
        run.lookNow()
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(lines.map(\.0), [
            "codexContinue.skipped",
        ])
        XCTAssertEqual(lines.first?.1["reason"], "busyNotCompacted")
        XCTAssertFalse(links[0].steps.contains("compact"))
        XCTAssertFalse(links[0].steps.contains("turn"))
        now += 30
        try window(76, ago: 25)
        run.lookNow()
        XCTAssertEqual(
            links.count,
            2,
            "only that turn end was handled; a later one past the threshold is tried"
        )
    }

    func testAThreadCodexCompactedThatTurnsBusyBeforeTheTurnIsSkippedAsActiveAndCountsAsActedOn() throws {
        try serviceIsUp()
        try window(72)
        let run = makeShapedRun { link in
            link.reads = [
                .success(FakeServiceLink.idle),
                .success(FakeServiceLink.idle),
                .success(Self.busy),
            ]
            link.lastTurn = .success([
                "userMessage",
                "agentMessage",
                "contextCompaction",
            ])
        }
        settle(run, on)
        XCTAssertEqual(lines.map(\.0), [
            "codexContinue.skipped",
        ])
        XCTAssertEqual(lines.first?.1["reason"], "active")
        XCTAssertFalse(links[0].steps.contains("compact"))
        XCTAssertFalse(links[0].steps.contains("turn"))
        now += 30
        try window(76, ago: 25)
        run.lookNow()
        XCTAssertEqual(
            links.count,
            1,
            "acted on: nothing until below the warning threshold"
        )
    }

    func testAUserTurnEndedWhileHatsReadTheTurnsIsSkippedAsANewTurnBeforeTheCompaction() throws {
        try serviceIsUp()
        try window(72)
        let run = makeShapedRun { [unowned self] link in
            link.onTurns = { try? self.window(74, ago: 2) }
        }
        settle(run, on)
        XCTAssertEqual(lines.map(\.0), [
            "codexContinue.skipped",
        ])
        XCTAssertEqual(lines.first?.1["reason"], "newTurn")
        XCTAssertFalse(links[0].steps.contains("compact"))
        XCTAssertFalse(links[0].steps.contains("turn"))
    }

    func testTheSwitchTurnedOffDuringTheWaitStartsNoTurnAndSaysWhy() throws {
        try serviceIsUp()
        try window(72)
        let holder = Locked<CodexContinueRun?>(nil)
        let off = CodexContinueRun.Wish(
            isOn: false,
            warnPercent: 60,
            savePercent: 70
        )
        let run = makeShapedRun { link in
            link.reads = [
                .success(Self.busy),
            ]
            link.lastTurn = .success([
                "userMessage",
                "agentMessage",
                "contextCompaction",
            ])
            link.onQuiet = { holder.value?.configure(off) }
        }
        holder.value = run
        settle(run, on)
        XCTAssertFalse(links[0].steps.contains("compact"))
        XCTAssertFalse(links[0].steps.contains("turn"))
        XCTAssertEqual(lines.map(\.0), [
            "codexContinue.skipped",
        ])
        XCTAssertEqual(lines.first?.1["reason"], "switchedOff")
    }

    func testAnEndOfTurnThatAgesPastTenMinutesDuringTheCompactionByHatsIsStillContinued() throws {
        try serviceIsUp()
        try window(72)
        let run = makeShapedRun { [unowned self] link in
            link.onCompact = { self.now += CodexContinue.freshFor }
        }
        settle(run, on)
        XCTAssertEqual(links[0].steps.filter { $0 == "compact" }.count, 1)
        XCTAssertTrue(links[0].steps.contains("turn"), "a thread Hats compacted itself must get the continue turn")
        XCTAssertEqual(lines.map(\.0), [
            "codexContinue.done",
        ])
        XCTAssertEqual(lines.first?.1["compactedBy"], "hats")
    }

    func testAnEndOfTurnLeftAloneBecauseTheSwitchWentOffIsActedOnWhenItIsBackOn() throws {
        try serviceIsUp()
        try window(72)
        let holder = Locked<CodexContinueRun?>(nil)
        let switchOffs = Locked(0)
        let off = CodexContinueRun.Wish(
            isOn: false,
            warnPercent: 60,
            savePercent: 70
        )
        let run = makeShapedRun { link in
            link.reads = [
                .success(Self.busy),
            ]
            link.lastTurn = .success([
                "userMessage",
                "agentMessage",
                "contextCompaction",
            ])
            link.onQuiet = {
                guard switchOffs.value == 0 else { return }
                switchOffs.value = 1
                holder.value?.configure(off)
            }
        }
        holder.value = run
        settle(run, on)
        XCTAssertFalse(links[0].steps.contains("turn"))
        now += 30
        settle(run, on)
        let second = try XCTUnwrap(links.dropFirst().first, "the end of turn left alone while switched off must be read again")
        XCTAssertTrue(second.steps.contains("turn"), "the end of turn left alone while switched off must be acted on")
        XCTAssertEqual(lines.map(\.0), [
            "codexContinue.skipped",
            "codexContinue.done",
        ])
    }

    func testAnEndOfTurnThatAgedPastTenMinutesDuringTheWaitIsLeftAlone() throws {
        try serviceIsUp()
        try window(72)
        let run = makeShapedRun { [unowned self] link in
            link.reads = [
                .success(Self.busy),
            ]
            link.lastTurn = .success([
                "userMessage",
                "agentMessage",
                "contextCompaction",
            ])
            link.onQuiet = { self.now += CodexContinue.freshFor }
        }
        settle(run, on)
        XCTAssertFalse(links[0].steps.contains("compact"))
        XCTAssertFalse(links[0].steps.contains("turn"))
        XCTAssertEqual(lines.first?.1["reason"], "stale")
    }

    private func makeRunThatGetsAWishWhileWaiting(_ wish: CodexContinueRun.Wish) -> CodexContinueRun {
        let holder = Locked<CodexContinueRun?>(nil)
        let run = makeShapedRun { link in
            link.reads = [
                .success(Self.busy),
            ]
            link.lastTurn = .success([
                "userMessage",
                "agentMessage",
                "contextCompaction",
            ])
            link.onQuiet = { holder.value?.configure(wish) }
        }
        holder.value = run

        return run
    }

    func testTheWarningTurnedOffDuringTheWaitStartsNoTurn() throws {
        try serviceIsUp()
        try window(72)
        let run = makeRunThatGetsAWishWhileWaiting(CodexContinueRun.Wish(
            isOn: true,
            warnPercent: nil,
            savePercent: 70
        ))
        settle(run, on)
        XCTAssertFalse(links[0].steps.contains("compact"))
        XCTAssertFalse(links[0].steps.contains("turn"), "no warning threshold: the continue is off")
        XCTAssertEqual(lines.first?.1["reason"], "switchedOff")
    }

    func testTheSaveThresholdTurnedOffDuringTheWaitStartsNoTurn() throws {
        try serviceIsUp()
        try window(72)
        let run = makeRunThatGetsAWishWhileWaiting(CodexContinueRun.Wish(
            isOn: true,
            warnPercent: 60,
            savePercent: nil
        ))
        settle(run, on)
        XCTAssertFalse(links[0].steps.contains("compact"))
        XCTAssertFalse(links[0].steps.contains("turn"), "no save threshold: the continue is off")
        XCTAssertEqual(lines.first?.1["reason"], "switchedOff")
    }

    func testAUserMessageSentWhileHatsReadTheTurnsIsANewTurnEvenWithoutAStop() throws {
        try serviceIsUp()
        try window(72)
        let run = makeShapedRun { [unowned self] link in
            link.onTurns = {
                try? self.window(
                    74,
                    CodexContinue.turnStart,
                    ago: 2
                )
            }
        }
        settle(run, on)
        XCTAssertEqual(lines.first?.1["reason"], "newTurn")
        XCTAssertFalse(links[0].steps.contains("compact"))
        XCTAssertFalse(links[0].steps.contains("turn"))
    }

    func testAnEndOfTurnThatAgedPastTenMinutesWhileHatsReadTheCompactionOfCodexIsLeftAlone() throws {
        try serviceIsUp()
        try window(72)
        let run = makeShapedRun { [unowned self] link in
            link.lastTurn = .success([
                "userMessage",
                "agentMessage",
                "contextCompaction",
            ])
            link.onTurns = { self.now += CodexContinue.freshFor }
        }
        settle(run, on)
        XCTAssertFalse(links[0].steps.contains("turn"), "Hats compacted nothing itself, so a stale end of turn is not continued")
        XCTAssertEqual(lines.first?.1["reason"], "stale")
    }

    func testAnEndOfTurnLeftAloneAfterTheCompactionOfCodexBecauseTheSwitchWentOffIsActedOnWhenItIsBackOn() throws {
        try serviceIsUp()
        try window(72)
        let holder = Locked<CodexContinueRun?>(nil)
        let switchOffs = Locked(0)
        let off = CodexContinueRun.Wish(
            isOn: false,
            warnPercent: 60,
            savePercent: 70
        )
        let run = makeShapedRun { link in
            link.lastTurn = .success([
                "userMessage",
                "agentMessage",
                "contextCompaction",
            ])
            link.onTurns = {
                guard switchOffs.value == 0 else { return }
                switchOffs.value = 1
                holder.value?.configure(off)
            }
        }
        holder.value = run
        settle(run, on)
        XCTAssertFalse(links[0].steps.contains("turn"))
        now += 30
        settle(run, on)
        let second = try XCTUnwrap(links.dropFirst().first, "the end of turn left alone while switched off must be read again")
        XCTAssertTrue(second.steps.contains("turn"), "the end of turn left alone while switched off must be acted on")
        XCTAssertEqual(lines.map(\.0), [
            "codexContinue.skipped",
            "codexContinue.done",
        ])
    }

    func testASaveThresholdRaisedAboveTheFillDuringTheWaitStartsNoTurn() throws {
        try serviceIsUp()
        try window(72)
        let run = makeRunThatGetsAWishWhileWaiting(CodexContinueRun.Wish(
            isOn: true,
            warnPercent: 60,
            savePercent: 80
        ))
        settle(run, on)
        XCTAssertFalse(links[0].steps.contains("compact"))
        XCTAssertFalse(links[0].steps.contains("turn"), "72% is below the new save threshold of 80%")
        XCTAssertEqual(lines.first?.1["reason"], CodexContinueRun.belowThreshold)
    }

    func testAConnectionClosedWhileReadingTheTurnsIsMadeAgainAndHatsCompactsAsWhenTheTurnsFail() throws {
        try serviceIsUp()
        try window(72)
        let run = makeShapedRun { [made] link in
            guard made.value.isEmpty else { return }
            link.reads = [
                .success(FakeServiceLink.idle),
                .success(FakeServiceLink.idle),
                .failure(.closed),
            ]
            link.lastTurn = .failure(.closed)
        }
        settle(run, on)
        XCTAssertEqual(
            links.count,
            2,
            "the closed connection must be made again"
        )
        XCTAssertEqual(links.first?.isClosed, true)
        XCTAssertEqual(links.last?.steps, [
            "read",
            "compact",
            "read",
            "turn",
        ])
        XCTAssertEqual(lines.map(\.0), [
            "codexContinue.done",
        ])
        XCTAssertEqual(lines.first?.1["detail"], "turnsFailed closed: the service closed the connection")
        now += 30
        try window(76, ago: 25)
        run.lookNow()
        XCTAssertEqual(
            links.count,
            2,
            "the end of turn was acted on"
        )
    }
}
