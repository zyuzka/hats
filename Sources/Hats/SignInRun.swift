import Foundation

final class SignInRun {
    enum Ending: Equatable {
        case signedIn
        case failed(Int32)
        case cancelled
    }

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let unread = NSLock()
    private var unreadOutput = Data()
    private var wasCancelled = false
    private var wasSentACode = false
    private var hasEnded = false
    private var end: PluginCommandEnd?
    private var askedPath: String?

    private(set) var transcript = SignInTranscript()
    private(set) var ending: Ending?
    private(set) var hasStarted = false

    var isInFlight: Bool { hasStarted && ending == nil }
    var hasSignedIn: Bool { ending == .signedIn }

    var isEndedWithoutRunning: Bool {
        guard case .failed = ending, let end, !hasReachedThePerson else { return false }

        return end.asksForAnotherCopy
    }

    private var hasReachedThePerson: Bool { wasSentACode || transcript.hasAskedThePerson }

    var skippedCopy: SkippedCopy? {
        guard isEndedWithoutRunning, let end, let askedPath else { return nil }
        let outcome = PluginCommandOutcome(end: end, stderr: Data(transcript.textWithoutAddresses.utf8))

        return SkippedCopy(
            path: askedPath,
            reason: outcome.trouble ?? "no answer",
            couldNotStart: end.couldNotStart
        )
    }

    var changed: (SignInTranscript) -> Void = { _ in Journal.log("signIn.outputIgnored") }
    var ended: (Ending) -> Void = { _ in Journal.log("signIn.endingIgnored") }

    var onMain: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }

    var isRunning: Bool { process.isRunning }
    var processID: Int32 { process.processIdentifier }

    func start(_ command: SignInCommand) throws {
        askedPath = command.executable
        process.executableURL = URL(fileURLWithPath: command.executable)
        process.arguments = command.arguments
        process.environment = command.environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output

        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            guard let self, hasKept({ handle.availableData }) else {
                handle.readabilityHandler = nil
                return
            }
            onMain { [weak self] in self?.readTheKeptOutput(isLast: false) }
        }
        process.terminationHandler = { [weak self] process in
            let status = process.terminationStatus
            DispatchQueue.main.async { self?.finish(status: status) }
        }

        try process.run()
        hasStarted = true
    }

    func hasSent(_ code: String) -> Bool {
        guard process.isRunning, let data = (code + "\n").data(using: .utf8) else { return false }
        guard PipeSignal.hasWritten(data, to: input.fileHandleForWriting) else {
            Journal.log("signIn.codeNotDelivered")
            return false
        }
        wasSentACode = true
        transcript.sent(code)
        changed(transcript)

        return true
    }

    func cancel() {
        wasCancelled = true
        guard process.isRunning else { return finish(status: process.terminationStatus) }
        process.terminate()
    }

    private func hasKept(_ read: () -> Data) -> Bool {
        unread.lock()
        defer { unread.unlock() }
        let data = read()
        unreadOutput.append(data)

        return !data.isEmpty
    }

    private func readTheKeptOutput(isLast: Bool) {
        unread.lock()
        let (chunk, tail) = SignInTranscript.getText(of: unreadOutput, isLast: isLast)
        unreadOutput = tail
        unread.unlock()
        guard !chunk.isEmpty else { return }
        transcript.read(chunk)
        changed(transcript)
    }

    private func finish(status: Int32) {
        guard !hasEnded else { return }
        hasEnded = true
        output.fileHandleForReading.readabilityHandler = nil
        try? input.fileHandleForWriting.close()
        try? output.fileHandleForWriting.close()
        _ = hasKept { (try? output.fileHandleForReading.readToEnd()) ?? Data() }
        readTheKeptOutput(isLast: true)
        writeTheLog()
        end = process.terminationReason == .uncaughtSignal ? .signalled(status) : .exited(status)
        let ending = endingOf(status: status)
        self.ending = ending
        Journal.log("signIn.ended", ["ending": String(describing: ending)])
        self.ended(ending)
    }

    private func writeTheLog() {
        do {
            try SignInLog().write(transcript)
        } catch {
            Journal.log("signIn.logNotWritten", ["reason": error.localizedDescription])
        }
    }

    private func endingOf(status: Int32) -> Ending {
        guard !wasCancelled else { return .cancelled }
        return status == 0 ? .signedIn : .failed(status)
    }
}
