import XCTest
@testable import Hats

final class SignInProcessTests: OffMainCase {
    private var children: [Process] = []
    private var processFile: URL { home.appendingPathComponent(SignInProcess.name) }

    override func tearDown() {
        for child in children where child.isRunning {
            kill(child.processIdentifier, SIGKILL)
            child.waitUntilExit()
        }
        super.tearDown()
    }

    private func startAChild() throws -> (child: Process, seen: SignInProcess) {
        try start("/bin/sleep", ["120"], writingTo: nil)
    }

    private func startAChildThatDoesNotStop() throws -> (child: Process, seen: SignInProcess) {
        let output = Pipe()
        let started = try start("/bin/sh", ["-c", "trap '' TERM; echo ready; exec sleep 120"], writingTo: output)
        XCTAssertEqual(output.fileHandleForReading.availableData, Data("ready\n".utf8))

        return started
    }

    private func start(
        _ path: String,
        _ arguments: [String],
        writingTo output: Pipe?
    ) throws -> (child: Process, seen: SignInProcess) {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: path)
        child.arguments = arguments
        if let output { child.standardOutput = output }
        try child.run()
        children.append(child)

        return (child, try XCTUnwrap(SignInProcess.find(child.processIdentifier)))
    }

    private func launch() -> LoginFlow {
        LoginFlow(store: store, window: FakeSignInWindow(), processFile: processFile)
    }

    private func getStart(of seen: SignInProcess) -> Date { Date(timeIntervalSince1970: TimeInterval(seen.seconds)) }

    func testAProcessIsKnownByItsNumberAndItsStart() throws {
        let (child, seen) = try startAChild()
        let others = [
            SignInProcess(pid: seen.pid, seconds: seen.seconds - 1, microseconds: seen.microseconds),
            SignInProcess(pid: seen.pid, seconds: seen.seconds, microseconds: seen.microseconds + 1),
        ]
        XCTAssertTrue(seen.isRunning)
        for other in others {
            XCTAssertFalse(other.isRunning, "\(other)")
            other.stop()
        }
        XCTAssertFalse(seen.hasEnded(within: 0.3), "a process with a reused number is not touched")

        child.terminate()
        child.waitUntilExit()

        XCTAssertFalse(seen.isRunning)
        XCTAssertNil(SignInProcess.find(seen.pid))
    }

    func testNoNumberThatMeansManyProcessesIsTaken() {
        for pid in [Int32.min, -1, 0, 1] { XCTAssertNil(SignInProcess.find(pid), "\(pid)") }
    }

    func testAnEarlierSignInIsLeftAloneAsLongAsItsWatchWouldLast() throws {
        let (_, seen) = try startAChild()
        seen.save(to: processFile)
        let flow = launch()
        for passed in [SignInProcess.longestWait - 1, -SignInProcess.longestWait] {
            flow.inFlight.now = { [self] in getStart(of: seen).addingTimeInterval(passed) }

            XCTAssertFalse(flow.canStartALogin())
            XCTAssertFalse(seen.hasEnded(within: 0.3), "\(passed)")
        }
    }

    func testAnOverdueSignInIsStoppedAndFreesTheNextOneWhenItEnds() throws {
        let (child, seen) = try startAChild()
        seen.save(to: processFile)
        let flow = launch()
        flow.inFlight.now = { [self] in getStart(of: seen).addingTimeInterval(SignInProcess.longestWait) }

        XCTAssertFalse(flow.canStartALogin())
        XCTAssertTrue(seen.hasEnded(within: 5))
        child.terminate()
        child.waitUntilExit()

        XCTAssertTrue(flow.canStartALogin())
    }

    func testAnEarlierSignInIsStoppedInTimeWhenNobodyAsks() throws {
        let (child, seen) = try startAChild()
        seen.save(to: processFile)
        let inFlight = launch().inFlight
        var checks: [(end: Date, check: () -> Void)] = []
        inFlight.waiting = { checks.append(($0, $1)) }

        inFlight.endTheEarlierInTime()

        XCTAssertEqual(checks.map(\.end), [getStart(of: seen).addingTimeInterval(SignInProcess.longestWait)])
        XCTAssertTrue(child.isRunning)
        inFlight.now = { checks[0].end }
        checks[0].check()
        child.waitUntilExit()
        XCTAssertEqual(child.terminationReason, .uncaughtSignal)
    }

    func testWithNoEarlierSignInNothingIsWaitedFor() {
        let inFlight = launch().inFlight
        inFlight.waiting = { _, _ in XCTFail("a check was planned") }

        inFlight.endTheEarlierInTime()
    }

    func testAnEndThatHasPassedIsCheckedAtOnce() {
        let isChecked = expectation(description: "checked")

        launch().inFlight.waiting(.distantPast) { isChecked.fulfill() }

        wait(for: [isChecked], timeout: 2)
    }

    func testAnOverdueSignInThatDoesNotStopStillHoldsTheNextOne() throws {
        let (_, seen) = try startAChildThatDoesNotStop()
        seen.save(to: processFile)
        let flow = launch()
        flow.inFlight.now = { [self] in getStart(of: seen).addingTimeInterval(SignInProcess.longestWait) }

        XCTAssertFalse(flow.canStartALogin())
        XCTAssertFalse(seen.hasEnded(within: 0.3))
        XCTAssertFalse(flow.canStartALogin(), "two processes would write one login")
        XCTAssertEqual(SignInProcess.findSaved(in: processFile), seen)
    }

    func testAMissingOrDamagedFileBlocksNothing() throws {
        let (_, seen) = try startAChild()
        XCTAssertNil(SignInProcess.findSaved(in: processFile))
        XCTAssertTrue(launch().canStartALogin())
        seen.save(to: processFile)
        XCTAssertEqual(SignInProcess.findSaved(in: processFile), seen)
        XCTAssertFalse(launch().canStartALogin())

        for damaged in ["", "{", "[]", #"{"pid":\#(seen.pid)}"#, #"{"pid":-1,"seconds":1,"microseconds":1}"#] {
            try Data(damaged.utf8).write(to: processFile)

            XCTAssertTrue(launch().canStartALogin(), damaged)
        }
    }

    func testTheFileIsPrivateAndHoldsNoLogin() throws {
        try startAChild().seen.save(to: processFile)

        let facts = try FileManager.default.attributesOfItem(atPath: processFile.path)
        XCTAssertEqual(facts[.posixPermissions] as? Int, 0o600)
        let kept = try JSONSerialization.jsonObject(with: Data(contentsOf: processFile)) as? [String: Any]
        XCTAssertEqual(kept?.keys.sorted(), ["microseconds", "pid", "seconds"])
    }

    func testAFlowWithoutAFileLeavesTheSavedSignInOfThePersonAlone() throws {
        let (child, seen) = try startAChild()
        let real = SignInProcess.url
        XCTAssertFalse(FileManager.default.fileExists(atPath: real.path), "no other test writes the real file")
        seen.save(to: real)
        defer { SignInProcess.forget(in: real) }
        try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        let flow = LoginFlow(store: store, window: window, processFile: nil)
        desk.attach(to: flow)

        XCTAssertTrue(flow.canStartALogin())
        flow.abandonTheSignIn {}
        try flow.begin(b.id, expecting: b.email)
        flow.generations.standDown(flow.generations.dutyHolder)
        flow.cancelTheSignIn()
        runTheMainLoop(until: { !flow.inFlight.isInFlight })

        XCTAssertEqual(SignInProcess.findSaved(in: real), seen)
        XCTAssertTrue(child.isRunning)
    }

    func testTheEndOfTheEarlierSignInFreesTheNextOne() throws {
        let (child, seen) = try startAChild()
        seen.save(to: processFile)
        let flow = launch()
        XCTAssertEqual(flow.duty(), .orphanSignIn)

        child.terminate()
        child.waitUntilExit()

        XCTAssertEqual(flow.duty(), LoginWatchDuty.none)
        XCTAssertTrue(flow.canStartALogin())
        XCTAssertNil(SignInProcess.findSaved(in: processFile), "the next launch has nothing to look at")
    }

    func testThePersonCanCancelTheEarlierSignIn() throws {
        let (child, seen) = try startAChild()
        seen.save(to: processFile)
        let flow = launch()
        XCTAssertEqual(flow.question.title, SignInInFlightQuestion.ofAnEarlierLaunch.title)
        XCTAssertEqual((0...2).map(flow.question.getChoice), [.abandonIt, .leaveItAlone, .leaveItAlone])

        var resumed: [String] = []
        for wish in ["first", "second"] {
            flow.abandonTheSignIn {
                XCTAssertFalse(seen.isRunning, "a second sign-in would start beside it")
                resumed.append(wish)
            }
        }
        XCTAssertEqual(resumed, [])
        runTheMainLoop(until: { !resumed.isEmpty })

        XCTAssertEqual(resumed, ["second"], "one wait goes on, and the last wish of the person counts")
        XCTAssertTrue(flow.canStartALogin())
        XCTAssertNil(SignInProcess.findSaved(in: processFile))
        child.waitUntilExit()
        XCTAssertEqual(child.terminationReason, .uncaughtSignal)
        XCTAssertEqual(child.terminationStatus, SIGTERM)
    }

    func testThePersonHearsThatTheEarlierSignInDidNotStop() throws {
        let (child, seen) = try startAChildThatDoesNotStop()
        seen.save(to: processFile)
        let flow = launch()
        flow.inFlight.longestStop = 0.3
        var said: [String] = []
        flow.sayItDidNotStart = { said.append($0.localizedDescription) }

        flow.abandonTheSignIn { XCTFail("a second sign-in would start beside it") }
        runTheMainLoop(until: { !said.isEmpty })

        XCTAssertEqual(said, [HatsCopy.earlierSignInStillRunning(seen.pid)])
        XCTAssertFalse(flow.canStartALogin())

        kill(child.processIdentifier, SIGKILL)
        child.waitUntilExit()
        var hasResumed = false
        flow.abandonTheSignIn { hasResumed = true }
        XCTAssertTrue(hasResumed, "the person who ended the process by hand can go on")
    }

    func testASignInOfThisLaunchIsSavedWhileItRunsAndAskedAboutAsBefore() throws {
        try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        let flow = launch()
        desk.attach(to: flow)
        try flow.begin(b.id, expecting: b.email)
        let attempt = try XCTUnwrap(flow.inFlight.attempt)

        XCTAssertEqual(SignInProcess.findSaved(in: processFile)?.pid, attempt.run.processID)
        XCTAssertEqual(flow.question.title, SignInInFlightQuestion.of(isPreparing: false).title)

        flow.generations.standDown(flow.generations.dutyHolder)
        flow.cancelTheSignIn()
        runTheMainLoop(until: { !flow.inFlight.isInFlight })
        XCTAssertNil(SignInProcess.findSaved(in: processFile))
    }

    func testASignInThatIsBeingPreparedIsAskedAboutFirst() throws {
        try startAChild().seen.save(to: processFile)
        let flow = launch()
        flow.isStarting = true

        XCTAssertEqual(flow.question.title, SignInInFlightQuestion.of(isPreparing: true).title)
    }
}
