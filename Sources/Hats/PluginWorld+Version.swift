enum VersionRefusalCause {
    case owner
    case timedOut
    case other
}

enum VersionAnswer {
    case said(String)
    case refused(SkippedCopy, VersionRefusalCause)
}

extension PluginWorld {
    func getVersionAnswer(to line: PluginCommandLine) -> VersionAnswer {
        if let trouble = findOwnerTrouble(line.executable) {
            return .refused(
                SkippedCopy(
                    path: line.executable,
                    reason: trouble,
                    couldNotStart: true
                ),
                .owner
            )
        }
        let outcome = run(line)
        guard outcome.end != .exited(0) else { return .said(outcome.stdoutText ?? "") }
        let copy = SkippedCopy(
            path: line.executable,
            reason: outcome.trouble ?? "no answer",
            couldNotStart: outcome.end.couldNotStart
        )

        return .refused(copy, outcome.end == .timedOut ? .timedOut : .other)
    }
}
