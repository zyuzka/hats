import XCTest
@testable import Hats

final class SignInRunTests: XCTestCase {
    private func command(_ executable: String, _ arguments: [String]) -> SignInCommand {
        SignInCommand(executable: executable, arguments: arguments, environment: [:])
    }

    private func endingOf(_ run: SignInRun, _ command: SignInCommand) throws -> SignInRun.Ending {
        let ended = expectation(description: "the sign-in ended")
        var seen: SignInRun.Ending?
        run.ended = { seen = $0; ended.fulfill() }

        try run.start(command)
        wait(for: [ended], timeout: 10)

        return try XCTUnwrap(seen)
    }

    func testWhatTheCommandPrintsReachesTheTranscript() throws {
        let run = SignInRun()

        let ending = try endingOf(run, command("/bin/echo", ["Paste code here"]))

        XCTAssertEqual(ending, .signedIn)
        XCTAssertTrue(run.transcript.text.contains("Paste code here"))
        XCTAssertTrue(run.transcript.awaitsTheCode,
                      "the transcript is read as it arrives, so the window knows to ask without "
                          + "waiting for the command to finish")
    }

    func testACommandThatFailsCarriesItsStatusRatherThanASignedInVerdict() throws {
        let run = SignInRun()

        let ending = try endingOf(run, command("/bin/sh", ["-c", "exit 3"]))

        XCTAssertEqual(ending, .failed(3),
                       "a non-zero exit is the only thing that separates a refused sign-in from a "
                           + "successful one, and calling it success would store nothing and say "
                           + "it worked")
    }

    func testAClosedOutputQueuesNothingMore() throws {
        let run = SignInRun()
        let lock = NSLock()
        var queued = 0
        run.onMain = { work in
            lock.lock()
            queued += 1
            lock.unlock()
            DispatchQueue.main.async(execute: work)
        }

        _ = try endingOf(run, command("/bin/sh", ["-c", "echo one; exec >&- 2>&-; /bin/sleep 1"]))

        lock.lock()
        defer { lock.unlock() }
        XCTAssertLessThan(queued, 10, "the end of the output was read again and again")
        XCTAssertTrue(run.transcript.text.contains("one"))
    }

    func testACodeForACommandThatClosedItsInputDoesNotEndHats() throws {
        let run = SignInRun()
        let ready = expectation(description: "the command closed its input")
        run.changed = { if $0.text.contains("ready") { ready.fulfill() } }
        let ended = expectation(description: "the command ended")
        run.ended = { _ in ended.fulfill() }
        ready.assertForOverFulfill = false
        try run.start(command("/bin/sh", [
            "-c",
            "exec 0<&-; echo '\(SignInTranscript.prompt)'; echo ready; exec /bin/sleep 60",
        ]))
        wait(for: [ready], timeout: 10)
        XCTAssertTrue(run.isRunning)

        XCTAssertFalse(run.hasSent("the-code"))

        XCTAssertTrue(run.transcript.awaitsTheCode, "a code nobody received is not shown as sent")
        run.cancel()
        wait(for: [ended], timeout: 10)
    }

    func testTheCodeAPersonTypesReachesTheCommandsInput() throws {
        let run = SignInRun()
        let echoed = expectation(description: "the code came back out")
        run.changed = { transcript in
            guard transcript.text.contains("a-pasted-code") else { return }
            echoed.fulfill()
        }

        try run.start(command("/bin/cat", []))
        XCTAssertTrue(run.hasSent("a-pasted-code"))
        wait(for: [echoed], timeout: 10)

        run.cancel()
    }

    func testCancellingEndsTheRunAndStopsTheProcess() throws {
        let run = SignInRun()
        let ended = expectation(description: "the sign-in ended")
        var seen: SignInRun.Ending?
        run.ended = { seen = $0; ended.fulfill() }

        try run.start(command("/bin/cat", []))
        run.cancel()
        wait(for: [ended], timeout: 10)

        XCTAssertEqual(seen, .cancelled,
                       "a cancelled sign-in is not a failed one: the window closes without an "
                           + "error, and nothing is stored either way")
        XCTAssertFalse(run.isRunning)
    }
}
