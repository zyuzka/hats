import Foundation

struct ClaudeCopyProbe {
    let world: PluginWorld
    let limits: ClaudeCopyLimits
    let skippedNotes: SkippedCopyNotes

    func getSearch(of paths: [String], choice: Int) -> ClaudeCopySearch {
        var search = ClaudeCopySearch()
        for path in paths {
            switch findVersion(of: path) {
            case .failure(let refusal):
                let copy = SkippedCopy(path: path, reason: refusal.text)
                search.skipped.append(copy)
                skippedNotes.write(copy)
            case .success(let version):
                skippedNotes.forget(path)
                search.add(ClaudeCopy(path: path, version: version, choice: choice))
            }
        }

        return search
    }

    private func findVersion(of path: String) -> Result<[Int], GroupRunRefusal> {
        let outcome = world.run(createLine(ClaudeCopy.versionArguments, path: path, seconds: limits.version))
        guard outcome.end == .exited(0) else {
            return .failure(GroupRunRefusal(text: outcome.trouble ?? "no answer"))
        }

        return .success(ClaudeCopy.findVersion(in: outcome.stdoutText ?? "") ?? [])
    }

    func getOutcome(of arguments: [String], from copy: ClaudeCopy) -> PluginCommandOutcome {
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
