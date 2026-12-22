import Foundation

final class ClaudeCopies {
    static let real = ClaudeCopies(world: .real)

    private let world: PluginWorld
    private let limits: ClaudeCopyLimits
    private let journal: (String, [String: String]) -> Void
    private let skippedNotes: SkippedCopyNotes
    private let lock = NSLock()
    private let failure = RememberedFor<SwitchError>()
    private var chosen: ClaudeCopy?
    private var choices = 0
    private var lastPath = NoteOnChange()
    private var lastFailedCommand = NoteOnChange()

    init(
        world: PluginWorld,
        limits: ClaudeCopyLimits = ClaudeCopyLimits(),
        journal: @escaping (String, [String: String]) -> Void = { Journal.log($0, $1) }
    ) {
        self.world = world
        self.limits = limits
        self.journal = journal
        skippedNotes = SkippedCopyNotes(operation: "claudeCopy.skipped", journal: journal)
    }

    func findForSignIn(insteadOf failedPath: String?) throws -> ClaudeCopy {
        lock.lock()
        defer { lock.unlock() }

        return try findNewest(insteadOf: failedPath, because: "a sign-in looks for a copy again")
    }

    func findOutcome(of arguments: [String]) -> PluginCommandOutcome? {
        guard let copy = try? findChosen() else { return nil }
        let first = getOutcome(of: arguments, from: copy)
        guard first.end.asksForAnotherCopy else {
            noteAnAnswer()
            return first
        }
        let trouble = "\(copy.path): \(first.trouble ?? "no answer")"
        guard let next = try? findReplacement(for: copy, because: trouble) else { return nil }
        let second = getOutcome(of: arguments, from: next)
        guard second.end.asksForAnotherCopy else {
            noteAnAnswer()
            return second
        }
        giveUp(on: next, arguments: arguments, outcome: second)

        return second
    }

    private func noteAnAnswer() {
        lock.lock()
        defer { lock.unlock() }
        lastFailedCommand.clear()
    }

    private func findChosen() throws -> ClaudeCopy {
        lock.lock()
        defer { lock.unlock() }
        if let refusal = failure.value(within: limits.failureKept) { throw refusal }
        if let chosen { return chosen }

        return try findNewest(insteadOf: nil, because: "no copy was chosen before")
    }

    private func findReplacement(for failed: ClaudeCopy, because reason: String) throws -> ClaudeCopy {
        lock.lock()
        defer { lock.unlock() }
        if let refusal = failure.value(within: limits.failureKept) { throw refusal }
        if let chosen, chosen.choice != failed.choice { return chosen }

        return try findNewest(insteadOf: failed.path, because: reason)
    }

    private func giveUp(
        on copy: ClaudeCopy,
        arguments: [String],
        outcome: PluginCommandOutcome
    ) {
        lock.lock()
        defer { lock.unlock() }
        guard chosen?.choice == copy.choice else { return }
        let reason = outcome.trouble ?? "no answer"
        failure.keep(.cliDoesNotStart([SkippedCopy(path: copy.path, reason: reason)]))
        guard lastFailedCommand.shouldWrite(copy.path + reason) else { return }
        journal("claudeCopy.commandFailed", [
            "command": arguments.joined(separator: " "),
            "path": copy.path,
            "reason": reason,
        ])
    }

    private func findNewest(insteadOf failedPath: String?, because reason: String) throws -> ClaudeCopy {
        choices += 1
        var best: ClaudeCopy?
        var skipped: [SkippedCopy] = []
        let paths = world.installedCLIs()
        for path in paths.filter({ $0 != failedPath }) + paths.filter({ $0 == failedPath }) {
            if path == failedPath, best != nil { break }
            switch findVersion(of: path) {
            case .failure(let refusal):
                let copy = SkippedCopy(path: path, reason: refusal.text)
                skipped.append(copy)
                skippedNotes.write(copy)
            case .success(let version):
                skippedNotes.forget(path)
                if let best, !best.version.lexicographicallyPrecedes(version) { continue }
                best = ClaudeCopy(path: path, version: version, choice: choices)
            }
        }
        chosen = best
        guard let best else {
            lastPath.clear()
            let refusal = skipped.isEmpty ? SwitchError.cliNotFound : .cliDoesNotStart(skipped)
            failure.keep(refusal)
            throw refusal
        }
        failure.forget()
        if lastPath.shouldWrite(best.path) {
            journal("claudeCopy.chosen", [
                "path": best.path,
                "reason": reason,
                "version": best.version.isEmpty ? "unknown" : best.version.map(String.init).joined(separator: "."),
            ])
        }

        return best
    }

    private func findVersion(of path: String) -> Result<[Int], GroupRunRefusal> {
        let outcome = world.run(createLine(["--version"], path: path, seconds: limits.version))
        guard outcome.end == .exited(0) else {
            return .failure(GroupRunRefusal(text: outcome.trouble ?? "no answer"))
        }

        return .success(ClaudeCopy.findVersion(in: outcome.stdoutText ?? "") ?? [])
    }

    private func getOutcome(of arguments: [String], from copy: ClaudeCopy) -> PluginCommandOutcome {
        world.run(createLine(arguments, path: copy.path, seconds: limits.command))
    }

    private func createLine(
        _ arguments: [String],
        path: String,
        seconds: TimeInterval
    ) -> PluginCommandLine {
        PluginCommandLine(
            executable: path,
            arguments: arguments,
            environment: ClaudeCopy.createEnvironment(for: path, from: world.ownEnvironment()),
            seconds: seconds
        )
    }
}
