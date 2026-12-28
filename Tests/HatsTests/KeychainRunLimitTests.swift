import Darwin
import XCTest
@testable import Hats

final class KeychainRunLimitTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    private var note: String { folder.appendingPathComponent("pid").path }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let pid = try? notedPID() { kill(pid, SIGKILL) }
        try? FileManager.default.removeItem(at: folder)
    }

    private func notedPID() throws -> pid_t {
        let text = try String(contentsOfFile: note, encoding: .utf8)

        return try XCTUnwrap(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    private func run(
        _ script: String,
        input: Data? = nil,
        within limit: TimeInterval,
        stoppingWithin pause: TimeInterval = 0.4,
        polling poll: @escaping CommandTalk.Poll = { Darwin.poll($0, $1, $2) }
    ) -> (result: Keychain.Result, seconds: TimeInterval) {
        let started = DispatchTime.now().uptimeNanoseconds
        let arguments = ["-c", script, note]
        let returned = DispatchSemaphore(value: 0)
        let answer = Locked<Keychain.Result?>(nil)
        DispatchQueue.global().async {
            let result = Keychain.run(
                arguments,
                input: input,
                executable: "/bin/sh",
                within: limit,
                stoppingWithin: pause,
                polling: poll
            )
            answer.value = result
            returned.signal()
        }
        XCTAssertEqual(returned.wait(timeout: .now() + limit + pause + 3), .success, "the call never returned")
        let result = answer.value ?? .createForATest(status: -99)

        return (result, TimeInterval(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000)
    }

    private func assertGone(_ pid: pid_t, line: UInt = #line) {
        XCTAssertEqual(kill(pid, 0), -1, "the process is still there", line: line)
        XCTAssertEqual(errno, ESRCH, line: line)
    }

    func testAnAnswerInTimeKeepsItsStatusAndBothStreams() {
        let (result, _) = run("echo out; echo err >&2; exit 3", within: 10)

        XCTAssertEqual(result.status, 3)
        XCTAssertEqual(result.stdout, "out")
        XCTAssertEqual(result.stderr, "err\n")
        XCTAssertNil(result.unansweredAfter)
    }

    func testTheLimitLeavesTimeToTypeAPassword() {
        XCTAssertEqual(Keychain.answerLimit, 60)
    }

    func testACommandThatDoesNotAnswerIsAskedToStop() throws {
        let (result, seconds) = run(
            "echo $$ > \"$0\"; exec sleep 30",
            within: 0.5,
            stoppingWithin: 6
        )

        XCTAssertEqual(result.unansweredAfter, 0.5)
        XCTAssertNotEqual(result.status, 0)
        XCTAssertLessThan(seconds, 2, "SIGTERM ends it; SIGKILL would come only after 3 seconds")
        assertGone(try notedPID())
    }

    func testACommandDeafToTheRequestIsKilled() throws {
        let (result, seconds) = run("trap '' TERM; echo $$ > \"$0\"; exec sleep 30", within: 0.5)

        XCTAssertEqual(result.unansweredAfter, 0.5)
        XCTAssertGreaterThanOrEqual(seconds, 0.7, "it gets half of the pause to clean up before SIGKILL")
        XCTAssertLessThan(seconds, 1.5, "the limit and the pause, with room for a busy machine")
        assertGone(try notedPID())
    }

    func testADescendantHoldingThePipesDoesNotDelayTheAnswer() {
        for status in [0, 3] {
            let (result, seconds) = run(
                "echo answer; echo why >&2; sleep 30 & echo $! > \"$0\"; exit \(status)",
                within: 10
            )
            if let pid = try? notedPID() { kill(pid, SIGKILL) }

            XCTAssertEqual(result.status, Int32(status))
            XCTAssertEqual(result.stdout, "answer")
            XCTAssertEqual(result.stderr, "why\n")
            XCTAssertLessThan(seconds, 1)
        }
    }

    func testWhatWasWrittenJustBeforeTheExitIsReadWhileADescendantHoldsThePipes() throws {
        let streams = [Pipe(), Pipe()]
        let unused = Pipe()
        let written = Data(repeating: UInt8(ascii: "x"), count: 4096)
        for stream in streams { try stream.fileHandleForWriting.write(contentsOf: written) }
        let exited = DispatchSemaphore(value: 0)
        exited.signal()
        var talk = CommandTalk(
            output: streams[0].fileHandleForReading,
            errors: streams[1].fileHandleForReading,
            input: nil,
            writer: unused.fileHandleForWriting,
            poll: createInterruptedPoll(times: 40, code: EINTR)
        )

        XCTAssertEqual(talk.getEnd(exited, by: .now() + 1), .exited)

        XCTAssertEqual(talk.output, written)
        XCTAssertEqual(talk.errors, written)
        talk.close()
        withExtendedLifetime(streams) {}
    }

    private func createInterruptedPoll(times: Int, code: Int32) -> CommandTalk.Poll {
        let left = Locked(times)

        return { descriptors, count, milliseconds in
            guard left.mutate({ $0 -= 1; return $0 < 0 }) else {
                errno = code
                return -1
            }
            return Darwin.poll(
                descriptors,
                count,
                milliseconds
            )
        }
    }

    func testAnInterruptedWaitIsTriedAgain() {
        for code in [EAGAIN, EINTR] {
            let (result, _) = run(
                "echo answer",
                within: 10,
                polling: createInterruptedPoll(times: 3, code: code)
            )

            XCTAssertEqual(result.status, 0)
            XCTAssertEqual(result.stdout, "answer")
        }
    }

    func testAWaitThatIsAlwaysInterruptedEndsAtTheLimit() {
        let (result, seconds) = run(
            "echo answer; exec sleep 30",
            within: 0.3,
            polling: createInterruptedPoll(times: .max, code: EAGAIN)
        )

        XCTAssertEqual(result.unansweredAfter, 0.3)
        XCTAssertLessThan(seconds, 1.3)
    }

    func testABrokenWaitIsAnErrorAndNotAShortAnswer() {
        let (result, seconds) = run(
            "echo answer; exec sleep 30",
            within: 10,
            polling: createInterruptedPoll(times: .max, code: EINVAL)
        )

        XCTAssertEqual(result.status, -1)
        XCTAssertNil(result.unansweredAfter)
        XCTAssertEqual(result.stdout, "")
        XCTAssertTrue(result.stderr.contains("talking to the command failed"), result.stderr)
        XCTAssertLessThan(seconds, 1.5)
    }

    func testNoWaitIsLongerThanTheTimeLeft() {
        let longest = Locked<Int32>(0)

        _ = run(
            "exec sleep 30",
            within: 0.03,
            polling: { descriptors, count, milliseconds in
                longest.mutate { $0 = max($0, milliseconds) }
                return Darwin.poll(
                    descriptors,
                    count,
                    milliseconds
                )
            }
        )

        XCTAssertLessThanOrEqual(longest.value, 30)
    }

    func testTwoMegabytesInEachStreamAreReadWhole() {
        let size = 2 << 20
        let fill = "head -c \(size) /dev/zero | tr '\\0' "

        for script in ["\(fill) e >&2; \(fill) o", "\(fill) o; \(fill) e >&2"] {
            let (result, _) = run(script, within: 10)

            XCTAssertEqual(result.status, 0, "neither stream may block the other")
            XCTAssertEqual(result.stdout.utf8.count, size)
            XCTAssertEqual(result.stderr.utf8.count, size)
        }
    }

    func testInputLargerThanThePipeGoesInWhileTheOutputComesOut() {
        let input = Data(repeating: UInt8(ascii: "i"), count: 1 << 20)

        let (result, _) = run(
            "cat",
            input: input,
            within: 10
        )

        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(Data(result.stdout.utf8), input)
    }

    func testACommandThatDoesNotReadItsInputIsStoppedInTimeAndTheInputIsNotQuoted() {
        let input = Data(String(repeating: "secret", count: 1 << 17).utf8)

        let (result, seconds) = run(
            "exec sleep 30",
            input: input,
            within: 0.5
        )

        XCTAssertEqual(result.unansweredAfter, 0.5)
        XCTAssertLessThan(seconds, 1.5)
        XCTAssertFalse(result.stderr.contains("secret"))
    }

    func testEveryKindOfCallSaysThatTheKeychainDidNotAnswer() {
        let silent = Keychain.Result.createUnanswered(after: 60)
        let record = KeychainSilence()
        let calls: [(String, () throws -> Void)] = [
            ("read S", {
                _ = try Keychain.read(
                    service: "S",
                    account: "me",
                    find: { _ in silent },
                    silence: record
                )
            }),
            ("delete S", {
                try Keychain.delete(
                    service: "S",
                    account: "me",
                    remove: { _ in silent },
                    silence: record
                )
            }),
            ("list parked logins", { _ = try Keychain.parkedAccountIDs(account: "me", dump: { silent }) }),
            ("write S", {
                try Keychain.writeLiveItem(
                    service: "S",
                    account: "me",
                    data: Data("x".utf8),
                    runInteractive: { _ in silent },
                    silence: record
                )
            }),
        ]
        for (operation, call) in calls {
            XCTAssertThrowsError(try call()) {
                XCTAssertEqual($0 as? KeychainUnanswered, KeychainUnanswered(operation: operation, seconds: 60))
                XCTAssertEqual(
                    $0.localizedDescription,
                    "\(operation) failed: the keychain command did not answer within 60 seconds"
                )
            }
        }
    }
}
