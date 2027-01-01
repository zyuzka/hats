import XCTest
@testable import Hats

final class SignInProcessTests: OffMainCase {
    private var children: [Process] = []
    private var processFile: URL { home.appendingPathComponent(SignInProcess.name) }

    override func tearDown() {
        for child in children where child.isRunning {
            child.terminate()
            child.waitUntilExit()
        }
        super.tearDown()
    }

    private func startAChild() throws -> (child: Process, seen: SignInProcess) {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["120"]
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
            XCTAssertFalse(other.hasBeenStopped(), "\(other)")
        }
        XCTAssertTrue(child.isRunning, "a process with a reused number is not touched")

        child.terminate()
        child.waitUntilExit()

        XCTAssertFalse(seen.isRunning)
        XCTAssertNil(SignInProcess.find(seen.pid))
    }

    func testNoNumberThatMeansManyProcessesIsTaken() {
        for pid in [Int32.min, -1, 0, 1] { XCTAssertNil(SignInProcess.find(pid), "\(pid)") }
    }

    func testASignInIsAwaitedAsLongAsItsWatchWouldLast() throws {
        let (_, seen) = try startAChild()
        let start = getStart(of: seen)

        XCTAssertTrue(seen.isStillAwaited(at: start.addingTimeInterval(SignInProcess.longestWait - 1)))
        XCTAssertFalse(seen.isStillAwaited(at: start.addingTimeInterval(SignInProcess.longestWait)))
        XCTAssertFalse(seen.isStillAwaited(at: start.addingTimeInterval(-SignInProcess.longestWait)))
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

        var hasResumed = false
        flow.abandonTheSignIn { hasResumed = true }

        XCTAssertTrue(hasResumed)
        XCTAssertTrue(flow.canStartALogin())
        XCTAssertNil(SignInProcess.findSaved(in: processFile))
        child.waitUntilExit()
        XCTAssertEqual(child.terminationReason, .uncaughtSignal)
        XCTAssertEqual(child.terminationStatus, SIGTERM)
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
