import Foundation

final class ClaudeCopies {
    static let real = ClaudeCopies(world: .real)

    private let world: PluginWorld
    private let limits: ClaudeCopyLimits
    private let journal: (String, [String: String]) -> Void
    private let probe: ClaudeCopyProbe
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
        probe = ClaudeCopyProbe(
            world: world,
            limits: limits,
            skippedNotes: SkippedCopyNotes(operation: "claudeCopy.skipped", journal: journal)
        )
    }

    var current: ClaudeCopy? {
        lock.lock()
        defer { lock.unlock() }

        return chosen
    }

    func forgetTheFailure() {
        lock.lock()
        defer { lock.unlock() }
        choices += 1
        chosen?.choice = choices
        failure.forget()
    }

    func findForSignIn(after tried: [SkippedCopy]) throws -> ClaudeCopy {
        lock.lock()
        defer { lock.unlock() }
        choices += 1
        let untried = world.installedCLIs().filter { path in !tried.contains { $0.path == path } }
        let search = probe.findSearch(
            of: untried,
            lastResort: nil,
            choice: choices
        )
        if search.best == nil, !tried.isEmpty { throw SwitchError.cliDoesNotStart(tried + search.skipped) }

        return try findChoice(in: search, because: "a sign-in looks for a copy again")
    }

    func findOutcome(of arguments: [String]) -> PluginCommandOutcome? {
        guard let copy = try? findChosen() else { return nil }
        let first = probe.getOutcome(of: arguments, from: copy)
        guard first.end.asksForAnotherCopy else {
            noteAnAnswer(of: copy)
            return first
        }
        let failed = SkippedCopy(path: copy.path, reason: first.trouble ?? "no answer")
        guard let next = try? findReplacement(for: copy, because: "\(failed.path): \(failed.reason)") else { return nil }
        let second = probe.getOutcome(of: arguments, from: next)
        guard second.end.asksForAnotherCopy else {
            noteAnAnswer(of: next)
            return second
        }
        giveUp(
            on: next,
            arguments: arguments,
            outcome: second
        )

        return second
    }

    private func noteAnAnswer(of copy: ClaudeCopy) {
        lock.lock()
        defer { lock.unlock() }
        if chosen?.path == copy.path { failure.forget() }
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
        let failed = SkippedCopy(path: copy.path, reason: outcome.trouble ?? "no answer")
        failure.keep(.cliDoesNotStart([
            failed,
        ]))
        guard lastFailedCommand.shouldWrite(failed.path + failed.reason) else { return }
        journal("claudeCopy.commandFailed", [
            "command": arguments.joined(separator: " "),
            "path": failed.path,
            "reason": failed.reason,
        ])
    }

    private func findNewest(insteadOf failedPath: String?, because reason: String) throws -> ClaudeCopy {
        choices += 1
        let search = probe.findSearch(
            of: world.installedCLIs(),
            lastResort: failedPath,
            choice: choices
        )

        return try findChoice(in: search, because: reason)
    }

    private func findChoice(in search: ClaudeCopySearch, because reason: String) throws -> ClaudeCopy {
        chosen = search.best
        chosen?.skipped = search.skipped
        guard let best = chosen else {
            lastPath.clear()
            let refusal = search.skipped.isEmpty ? SwitchError.cliNotFound : .cliDoesNotStart(search.skipped)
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
}
