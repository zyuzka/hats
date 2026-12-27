import Foundation

struct ClaudeCopyProbe {
    let world: PluginWorld
    let limits: ClaudeCopyLimits
    let skippedNotes: SkippedCopyNotes

    func findSearch(
        in groups: [[InstalledCLI]],
        choice: Int,
        hung: inout [String: SkippedCopy]
    ) -> ClaudeCopySearch {
        let known = InstalledCLIs.getKnownPaths(home: world.home())
        let turns = groups.flatMap { group in
            [
                group.filter { known.contains($0.links[0]) },
                group.filter { !known.contains($0.links[0]) },
            ]
        }
        var search = ClaudeCopySearch()
        for turn in turns where search.best == nil {
            for cli in turn {
                if let copy = hung[cli.file] {
                    search.skipped.append(copy)
                    continue
                }
                ask(
                    cli,
                    choice: choice,
                    hung: &hung,
                    into: &search
                )
            }
        }
        search.best?.skipped = search.skipped

        return search
    }

    private func ask(
        _ cli: InstalledCLI,
        choice: Int,
        hung: inout [String: SkippedCopy],
        into search: inout ClaudeCopySearch
    ) {
        var failed: SkippedCopy?
        for link in cli.links {
            let trouble = world.findOwnerTrouble(link)
            let outcome = trouble.map { PluginCommandOutcome(end: .notStarted($0)) } ?? getVersionOutcome(of: link)
            guard outcome.end != .exited(0) else {
                cli.links.forEach(skippedNotes.forget)
                search.add(ClaudeCopy(
                    path: link,
                    file: cli.file,
                    version: ClaudeCopy.findVersion(in: outcome.stdoutText ?? "") ?? [],
                    choice: choice
                ))
                return
            }
            let copy = SkippedCopy(
                path: link,
                reason: trouble ?? outcome.trouble ?? "no answer",
                couldNotStart: outcome.end.couldNotStart
            )
            failed = copy
            if outcome.end == .timedOut { hung[cli.file] = copy }
            guard copy.couldNotStart else { break }
        }
        guard let failed else { return }
        search.skipped.append(failed)
        skippedNotes.write(failed)
    }

    private func getVersionOutcome(of link: String) -> PluginCommandOutcome {
        world.run(createLine(
            ClaudeCopy.versionArguments,
            path: link,
            seconds: limits.version
        ))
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
