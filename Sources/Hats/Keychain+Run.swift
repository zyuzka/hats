import Darwin
import Foundation

struct KeychainUnanswered: LocalizedError, Equatable {
    let operation: String
    let seconds: TimeInterval

    var errorDescription: String? { "\(operation) failed: \(Self.getDetail(after: seconds))" }

    static func getDetail(after seconds: TimeInterval) -> String {
        "the keychain command did not answer within \(String(format: "%g", seconds)) seconds"
    }
}

extension Keychain {
    static let answerLimit: TimeInterval = 60
    static let stopPause: TimeInterval = 2

    struct Result {
        let status: Int32
        let stdout: String
        let stderr: String
        private(set) var unansweredAfter: TimeInterval?

        init(status: Int32, stdout: String, stderr: String) {
            self.status = status
            self.stdout = stdout
            self.stderr = stderr
        }

        static func createUnanswered(after seconds: TimeInterval) -> Result {
            var result = Result(status: -1, stdout: "", stderr: KeychainUnanswered.getDetail(after: seconds))
            result.unansweredAfter = seconds

            return result
        }

        func createError(in operation: String) -> Error {
            if let unansweredAfter { return KeychainUnanswered(operation: operation, seconds: unansweredAfter) }

            return KeychainError(operation: operation, detail: stderr)
        }
    }

    static func run(
        _ arguments: [String],
        input: Data? = nil,
        executable: String = "/usr/bin/security",
        within limit: TimeInterval = answerLimit,
        stoppingWithin pause: TimeInterval = stopPause
    ) -> Result {
        let deadline = DispatchTime.now() + limit
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let out = Pipe()
        let err = Pipe()
        let stdin = Pipe()
        process.standardOutput = out
        process.standardError = err
        if input != nil { process.standardInput = stdin }
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }

        do { try process.run() } catch {
            return Result(status: -1, stdout: "", stderr: error.localizedDescription)
        }
        var talk = CommandTalk(
            output: out.fileHandleForReading,
            errors: err.fileHandleForReading,
            input: input,
            writer: stdin.fileHandleForWriting
        )
        defer { talk.close() }
        guard talk.hasSeenTheExit(exited, by: deadline) else {
            stop(process, exited: exited, within: pause)
            return .createUnanswered(after: limit)
        }
        guard talk.isDelivered || process.terminationStatus != 0 else {
            return Result(status: -1, stdout: "", stderr: "the command did not take its input")
        }

        return Result(
            status: process.terminationStatus,
            stdout: String(data: talk.output, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            stderr: String(data: talk.errors, encoding: .utf8) ?? ""
        )
    }

    private static func stop(_ process: Process, exited: DispatchSemaphore, within pause: TimeInterval) {
        let end = DispatchTime.now() + pause
        process.terminate()
        guard exited.wait(timeout: .now() + pause / 2) == .timedOut else { return }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        _ = exited.wait(timeout: end)
    }
}
