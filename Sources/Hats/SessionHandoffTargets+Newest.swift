import Foundation

struct SessionHandoffLook {
    var hung: [String] = []
    var skipped: [SkippedCopy] = []
}

extension SessionHandoffTargets {
    static func findNewest(
        _ candidates: [SessionHandoffCLI],
        in world: PluginWorld,
        look: inout SessionHandoffLook
    ) -> SessionHandoffCLI? {
        var best: (cli: SessionHandoffCLI, version: [Int])?
        var settled: [String] = []
        for candidate in candidates {
            guard !(look.hung + settled).contains(where: { world.isSameFile($0, candidate.path) }) else { continue }
            let answer = world.getVersionAnswer(to: PluginCommandLine(
                executable: candidate.path,
                arguments: ClaudeCopy.versionArguments,
                environment: candidate.environment,
                seconds: commandSeconds
            ))
            guard case .said(let text) = answer else {
                note(answer, look: &look, settled: &settled)
                continue
            }
            settled.append(candidate.path)
            guard let version = getVersion(text) else {
                look.skipped.append(SkippedCopy(
                    path: candidate.path,
                    reason: "its answer to --version holds no version",
                    couldNotStart: false
                ))
                continue
            }
            if let held = best, !held.version.lexicographicallyPrecedes(version) { continue }
            best = (candidate, version)
        }

        return best?.cli
    }

    private static func note(
        _ answer: VersionAnswer,
        look: inout SessionHandoffLook,
        settled: inout [String]
    ) {
        guard case .refused(let copy, let cause) = answer else { return }
        look.skipped.append(copy)
        if cause == .timedOut { look.hung.append(copy.path) }
        if !copy.couldNotStart { settled.append(copy.path) }
    }

    static func getVersion(_ text: String) -> [Int]? {
        guard let token = text.split(whereSeparator: \.isWhitespace).first else { return nil }
        let parts = token.split(separator: ".").map { Int($0) }
        guard parts.count >= 2, !parts.contains(nil) else { return nil }

        return parts.compactMap { $0 }
    }
}
