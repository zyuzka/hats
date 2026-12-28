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
            for cli in turn { ask(cli, choice: choice, hung: &hung, into: &search) }
        }
        search.best?.skipped = search.skipped + search.passedOver

        return search
    }

    private func ask(
        _ cli: InstalledCLI,
        choice: Int,
        hung: inout [String: SkippedCopy],
        into search: inout ClaudeCopySearch
    ) {
        if let copy = hung[cli.file] { return search.skipped.append(copy) }
        var failed: SkippedCopy?
        for link in cli.links {
            let line = createLine(
                ClaudeCopy.versionArguments,
                path: link,
                environment: world.ownEnvironment(),
                seconds: limits.version
            )
            switch world.getVersionAnswer(to: line) {
            case .said(let text):
                cli.links.filter { $0 != failed?.path }.forEach(skippedNotes.forget)
                failed.map(skippedNotes.write)
                return search.add(ClaudeCopy(
                    path: link,
                    file: cli.file,
                    version: ClaudeCopy.findVersion(in: text) ?? [],
                    choice: choice,
                    passedOver: failed
                ))
            case .refused(let copy, let cause):
                failed = copy.createEntry(following: failed)
                if cause == .timedOut { hung[cli.file] = failed }
            }
            if failed?.couldNotStart == false { break }
        }
        guard let failed else { return }
        search.skipped.append(failed)
        skippedNotes.write(failed)
    }

    func getOutcome(
        of arguments: [String],
        from copy: ClaudeCopy,
        using configuration: CLIConfiguration?
    ) -> PluginCommandOutcome {
        if let trouble = world.findOwnerTrouble(copy.path) { return PluginCommandOutcome(end: .notStarted(trouble)) }

        let own = world.ownEnvironment()

        return world.run(createLine(
            arguments,
            path: copy.path,
            environment: configuration?.getEnvironment(replacingIn: own) ?? own,
            seconds: limits.command
        ))
    }

    private func createLine(
        _ arguments: [String],
        path: String,
        environment: [String: String],
        seconds: TimeInterval
    ) -> PluginCommandLine {
        PluginCommandLine(
            executable: path,
            arguments: arguments,
            environment: ClaudeCopy.createEnvironment(for: path, from: environment),
            seconds: seconds
        )
    }
}
