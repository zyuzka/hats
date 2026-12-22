import Foundation

struct ClaudeCopyProbe {
    let world: PluginWorld
    let limits: ClaudeCopyLimits
    let skippedNotes: SkippedCopyNotes

    func findSearch(
        of paths: [String],
        lastResort: String?,
        choice: Int
    ) -> ClaudeCopySearch {
        let known = InstalledCLIs.getKnownPaths(home: world.home())
        let first = paths.filter { $0 != lastResort }
        let turns = [
            first.filter { known.contains($0) },
            first.filter { !known.contains($0) },
            paths.filter { $0 == lastResort },
        ]
        var search = ClaudeCopySearch()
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

    private func ask(
        _ path: String,
        choice: Int,
        into search: inout ClaudeCopySearch
    ) {
        switch findVersion(of: path) {
        case .failure(let refusal):
            let copy = SkippedCopy(path: path, reason: refusal.text)
            search.skipped.append(copy)
            skippedNotes.write(copy)
        case .success(let version):
            skippedNotes.forget(path)
            search.add(ClaudeCopy(
                path: path,
                version: version,
                choice: choice
            ))
        }
    }

    private func findVersion(of path: String) -> Result<[Int], GroupRunRefusal> {
        if let trouble = world.findOwnerTrouble(path) { return .failure(GroupRunRefusal(text: trouble)) }
        let outcome = world.run(createLine(
            ClaudeCopy.versionArguments,
            path: path,
            seconds: limits.version
        ))
        guard outcome.end == .exited(0) else {
            return .failure(GroupRunRefusal(text: outcome.trouble ?? "no answer"))
        }

        return .success(ClaudeCopy.findVersion(in: outcome.stdoutText ?? "") ?? [])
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
