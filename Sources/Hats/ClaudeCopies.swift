import Foundation

final class ClaudeCopies {
    static let real = ClaudeCopies(world: .real)

    private let world: PluginWorld
    private let limits: ClaudeCopyLimits
    private let journal: (String, [String: String]) -> Void
    private let probe: ClaudeCopyProbe
    private let lock = NSLock()
    private let failure = RememberedFor<SwitchError>()
    private var failures = ClaudeCopyFailures()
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
        failures.removeAll()
    }

    func findForSignIn(after tried: [SkippedCopy]) throws -> ClaudeCopy {
        lock.lock()
        defer { lock.unlock() }
        choices += 1
        failures.removeAll()
        let installed = world.installedCLIs()
        let search = probe.findSearch(
            of: installed.filter { path in !tried.contains { $0.path == path } },
            failed: [],
            lastResort: nil,
            choice: choices
        )
        if search.best == nil, !tried.isEmpty { throw SwitchError.cliDoesNotStart(tried + search.skipped) }
        failures.noteSearch(of: installed, skipping: search.skipped)

        return try findChoice(in: search, because: "a sign-in looks for a copy again")
    }

    func findOutcome(of arguments: [String]) throws -> PluginCommandOutcome {
        let copy = try findChosen()
        let first = probe.getOutcome(of: arguments, from: copy)
        guard first.asksForAnotherCopy else {
            noteAnAnswer(of: copy)
            return first
        }
        let next = try findReplacement(
            for: copy,
            arguments: arguments,
            outcome: first
        )
        let second = probe.getOutcome(of: arguments, from: next)
        guard second.asksForAnotherCopy else {
            noteAnAnswer(of: next)
            return second
        }
        throw giveUp(
            on: next,
            arguments: arguments,
            outcome: second
        )
    }

    private func noteAnAnswer(of copy: ClaudeCopy) {
        lock.lock()
        defer { lock.unlock() }
        failures.remove(copy.path)
        if chosen?.path == copy.path { failure.forget() }
        lastFailedCommand.clear()
    }

    private func findChosen() throws -> ClaudeCopy {
        lock.lock()
        defer { lock.unlock() }
        if let refusal = failure.value(within: limits.failureKept) { throw refusal }
        guard let chosen else { return try findNewest(insteadOf: nil, because: "no copy was chosen before") }
        guard let failed = failures.find(chosen.path) else { return chosen }

        return try findNewest(insteadOf: failed.path, because: "\(failed.path): \(failed.reason)")
    }

    private func findReplacement(
        for copy: ClaudeCopy,
        arguments: [String],
        outcome: PluginCommandOutcome
    ) throws -> ClaudeCopy {
        lock.lock()
        defer { lock.unlock() }
        if let refusal = failure.value(within: limits.failureKept) { throw refusal }
        if let chosen, chosen.choice != copy.choice, failures.find(chosen.path) == nil { return chosen }
        let failed = SkippedCopy(path: copy.path, reason: outcome.trouble ?? "no answer")
        if chosen?.choice == copy.choice { failures.add(failed) }
        do {
            return try findNewest(insteadOf: failed.path, because: "\(failed.path): \(failed.reason)")
        } catch {
            note(failed, of: arguments)
            throw error
        }
    }

    private func giveUp(
        on copy: ClaudeCopy,
        arguments: [String],
        outcome: PluginCommandOutcome
    ) -> SwitchError {
        lock.lock()
        defer { lock.unlock() }
        let failed = SkippedCopy(path: copy.path, reason: outcome.trouble ?? "no answer")
        guard chosen?.choice == copy.choice else { return .cliDoesNotStart([failed]) }
        failures.add(failed)
        note(failed, of: arguments)
        let refusal = SwitchError.cliDoesNotStart(failures.everyRefusal)
        guard failures.hasEveryCopy else { return refusal }
        failure.keep(refusal)
        failures.removeAll()

        return refusal
    }

    private func note(_ failed: SkippedCopy, of arguments: [String]) {
        guard lastFailedCommand.shouldWrite(failed.path + failed.reason) else { return }
        journal("claudeCopy.commandFailed", [
            "command": arguments.joined(separator: " "),
            "path": failed.path,
            "reason": failed.reason,
        ])
    }

    private func findNewest(insteadOf failedPath: String?, because reason: String) throws -> ClaudeCopy {
        choices += 1
        let installed = world.installedCLIs()
        let search = probe.findSearch(
            of: installed,
            failed: failures.paths,
            lastResort: failedPath,
            choice: choices
        )
        failures.noteSearch(of: installed, skipping: search.skipped)

        return try findChoice(in: search, because: reason)
    }

    private func findChoice(in search: ClaudeCopySearch, because reason: String) throws -> ClaudeCopy {
        chosen = search.best
        chosen?.skipped = search.skipped
        guard let best = chosen else {
            lastPath.clear()
            failures.removeAll()
            let refusal = search.skipped.isEmpty ? SwitchError.cliNotFound : .cliDoesNotStart(search.skipped)
            failure.keep(refusal)
            throw refusal
        }
        failure.forget()
        failures.remove(best.path)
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
