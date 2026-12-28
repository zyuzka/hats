import Foundation

typealias AnswerTest = (Data) -> Bool

final class ClaudeCopies {
    static let real = ClaudeCopies(world: .real)

    private let world: PluginWorld
    private let limits: ClaudeCopyLimits
    private let probe: ClaudeCopyProbe
    private let lock = NSLock()
    private let refusal = RememberedFor<Void>()
    private var failures: ClaudeCopyFailures
    private var latest = ClaudeCopySearch()
    private var isChoiceSpent = false
    private var choices = 0
    private var notes: ClaudeCopyNotes

    init(
        world: PluginWorld,
        limits: ClaudeCopyLimits = ClaudeCopyLimits(),
        journal: @escaping (String, [String: String]) -> Void = { Journal.log($0, $1) }
    ) {
        self.world = world
        self.limits = limits
        notes = ClaudeCopyNotes(journal: journal)
        failures = ClaudeCopyFailures(kept: limits.failureKept)
        probe = ClaudeCopyProbe(
            world: world,
            limits: limits,
            skippedNotes: SkippedCopyNotes(operation: "claudeCopy.skipped", journal: journal)
        )
    }

    var current: ClaudeCopy? {
        lock.lock()
        defer { lock.unlock() }

        return latest.best
    }

    func forgetTheFailure() {
        lock.lock()
        defer { lock.unlock() }
        choices += 1
        latest.best?.choice = choices
        isChoiceSpent = false
        refusal.forget()
        failures.removeAll()
    }

    func findForSignIn(after tried: [SkippedCopy]) throws -> ClaudeCopy {
        lock.lock()
        defer { lock.unlock() }
        choices += 1
        failures.removeAll()
        let installed = world.installedCLIs()
        var hung: [String: SkippedCopy] = [:]
        var search = probe.findSearch(
            in: [
                installed.compactMap { $0.findUntried(after: tried) },
            ],
            choice: choices,
            hung: &hung
        )
        search.installed = installed
        if search.best == nil, !tried.isEmpty {
            throw SwitchError.cliDoesNotStart((tried + search.skipped).getOnePerFile(world.isSameFile))
        }
        guard let copy = choose(from: search, because: "a sign-in looks for a copy again") else {
            throw search.skipped.isEmpty ? SwitchError.cliNotFound : .cliDoesNotStart(search.skipped)
        }

        return copy
    }

    func findOutcome(
        of arguments: [String],
        using configuration: CLIConfiguration?,
        isReadable: AnswerTest
    ) -> PluginCommandOutcome? {
        var hung: [String: SkippedCopy] = [:]
        guard let copy = findChosen(hung: &hung) else { return nil }
        let first = probe.getOutcome(
            of: arguments,
            from: copy,
            using: configuration
        )
        guard let failed = findFailure(in: first, of: copy, isReadable: isReadable) else { return first }
        guard let next = findReplacement(
            for: copy,
            failed: failed,
            arguments: arguments,
            hung: &hung
        ) else {
            return nil
        }
        let second = probe.getOutcome(
            of: arguments,
            from: next,
            using: configuration
        )
        guard let failedToo = findFailure(in: second, of: next, isReadable: isReadable) else { return second }
        giveUp(
            on: next,
            failed: failedToo,
            arguments: arguments
        )

        return nil
    }

    private func findFailure(
        in outcome: PluginCommandOutcome,
        of copy: ClaudeCopy,
        isReadable: AnswerTest
    ) -> SkippedCopy? {
        let isCutOff = outcome.end == .exited(0) && outcome.isTruncated && !isReadable(outcome.stdout)
        guard outcome.end.asksForAnotherCopy || isCutOff else {
            noteAnAnswer(of: copy)
            return nil
        }

        return SkippedCopy(
            path: copy.path,
            reason: outcome.trouble ?? "no answer",
            couldNotStart: outcome.end.couldNotStart
        )
        .createEntry(following: copy.passedOver)
    }

    private func noteAnAnswer(of copy: ClaudeCopy) {
        lock.lock()
        defer { lock.unlock() }
        failures.remove(copy.file)
        failures.isRoundOpen = false
        refusal.forget()
        notes.forgetTheFailures()
    }

    private func findChosen(hung: inout [String: SkippedCopy]) -> ClaudeCopy? {
        lock.lock()
        defer { lock.unlock() }
        guard refusal.value(within: limits.failureKept) == nil else { return nil }
        if let chosen = latest.best, !isChoiceSpent { return chosen }
        let failed = latest.best.flatMap { failures.find($0.file) }

        return findNewest(
            insteadOf: nil,
            because: failed?.text ?? "no copy was chosen before",
            hung: &hung
        )
    }

    private func findReplacement(
        for copy: ClaudeCopy,
        failed: SkippedCopy,
        arguments: [String],
        hung: inout [String: SkippedCopy]
    ) -> ClaudeCopy? {
        lock.lock()
        defer { lock.unlock() }
        guard refusal.value(within: limits.failureKept) == nil else { return nil }
        if let chosen = latest.best, chosen.choice != copy.choice, !isChoiceSpent { return chosen }
        failures.add(failed, file: copy.file)
        let next = findNewest(
            insteadOf: copy.file,
            because: failed.text,
            hung: &hung
        )
        if next == nil { notes.write(failed, of: arguments) }

        return next
    }

    private func giveUp(
        on copy: ClaudeCopy,
        failed: SkippedCopy,
        arguments: [String]
    ) {
        lock.lock()
        defer { lock.unlock() }
        guard refusal.value(within: limits.failureKept) == nil, latest.best?.choice == copy.choice else { return }
        failures.add(failed, file: copy.file)
        isChoiceSpent = true
        notes.write(failed, of: arguments)
        let refused = latest.installed.compactMap(findRefusal)
        failures.isRoundOpen = refused.count < latest.installed.count
        guard !failures.isRoundOpen else { return }
        refusal.keep(())
        notes.write(everyFailure: refused, of: arguments)
    }

    private func findRefusal(of cli: InstalledCLI) -> SkippedCopy? {
        let mark = failures.find(cli.file)
        guard let refused = latest.findSkipped(cli)?.createEntry(following: mark) ?? mark else { return nil }

        return cli.findUntried(after: [refused]) == nil ? refused : nil
    }

    private func findNewest(
        insteadOf justFailed: String?,
        because reason: String,
        hung: inout [String: SkippedCopy]
    ) -> ClaudeCopy? {
        choices += 1
        let installed = world.installedCLIs()
        failures.dropOutdated(installed: installed, except: justFailed)
        var search = probe.findSearch(
            in: failures.getGroups(of: installed, justFailed: justFailed),
            choice: choices,
            hung: &hung
        )
        search.installed = installed

        return choose(from: search, because: reason)
    }

    private func choose(from search: ClaudeCopySearch, because reason: String) -> ClaudeCopy? {
        latest = search
        isChoiceSpent = false
        guard let best = search.best else {
            notes.forgetTheChoice()
            refusal.keep(())
            return nil
        }
        refusal.forget()
        notes.write(choice: best, because: reason)

        return best
    }
}
