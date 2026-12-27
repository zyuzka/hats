import Foundation

struct ClaudeCopyProbe {
    let world: PluginWorld
    let limits: ClaudeCopyLimits
    let skippedNotes: SkippedCopyNotes

    func findSearch(
        of paths: [String],
        failed: Set<String>,
        lastResort: String?,
        choice: Int
    ) -> ClaudeCopySearch {
        let known = InstalledCLIs.getKnownPaths(home: world.home())
        var search = ClaudeCopySearch()
        let groups = getGroups(
            of: paths,
            failed: failed,
            lastResort: lastResort
        )
        let turns = groups.flatMap { group in
            [
                group.filter { known.contains($0) },
                group.filter { !known.contains($0) },
            ]
        }
        for turn in turns where search.best == nil {
            for path in turn {
                ask(
                    path,
                    choice: choice,
                    into: &search
                )
            }
        }

        return search
    }

    private func getGroups(
        of paths: [String],
        failed: Set<String>,
        lastResort: String?
    ) -> [[String]] {
        let untried = paths.filter { !failed.contains($0) && $0 != lastResort }
        let spares = untried.filter { path in failed.contains { world.isSameFile($0, path) } }

        return [
            untried.filter { !spares.contains($0) },
            spares,
            paths.filter { failed.contains($0) && $0 != lastResort },
            paths.filter { $0 == lastResort },
        ]
    }

    private func ask(
        _ path: String,
        choice: Int,
        into search: inout ClaudeCopySearch
    ) {
        guard !search.answered.contains(where: { world.isSameFile($0, path) }) else { return }
        if let trouble = world.findOwnerTrouble(path) { return skip(path, because: trouble, in: &search) }
        if let hung = search.hung.first(where: { world.isSameFile($0.path, path) }) {
            return skip(path, because: hung.reason, in: &search)
        }
        let outcome = world.run(createLine(
            ClaudeCopy.versionArguments,
            path: path,
            seconds: limits.version
        ))
        guard outcome.end == .exited(0) else {
            let reason = outcome.trouble ?? "no answer"
            if outcome.end == .timedOut { search.hung.append(SkippedCopy(path: path, reason: reason)) }
            return skip(path, because: reason, in: &search)
        }
        skippedNotes.forget(path)
        search.add(ClaudeCopy(
            path: path,
            version: ClaudeCopy.findVersion(in: outcome.stdoutText ?? "") ?? [],
            choice: choice
        ))
    }

    private func skip(
        _ path: String,
        because reason: String,
        in search: inout ClaudeCopySearch
    ) {
        let copy = SkippedCopy(path: path, reason: reason)
        search.skipped.append(copy)
        skippedNotes.write(copy)
    }

    func getOutcome(of arguments: [String], from copy: ClaudeCopy) -> PluginCommandOutcome {
        if let trouble = world.findOwnerTrouble(copy.path) { return PluginCommandOutcome(end: .notStarted(trouble)) }

        return world.run(createLine(
            arguments,
            path: copy.path,
            seconds: limits.command
        ))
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
