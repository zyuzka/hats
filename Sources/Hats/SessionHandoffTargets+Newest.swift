import Foundation

extension SessionHandoffTargets {
    static func findNewest(
        _ candidates: [SessionHandoffCLI],
        in world: PluginWorld,
        settled: inout [String]
    ) -> SessionHandoffCLI? {
        var best: (cli: SessionHandoffCLI, version: [Int])?
        for candidate in candidates {
            let isSettled = settled.contains { world.isSameFile($0, candidate.path) }
            guard !isSettled, world.findOwnerTrouble(candidate.path) == nil else { continue }
            let outcome = world.run(PluginCommandLine(
                executable: candidate.path,
                arguments: ["--version"],
                environment: candidate.environment,
                seconds: commandSeconds
            ))
            if !outcome.end.couldNotStart { settled.append(candidate.path) }
            guard outcome.end == .exited(0), let version = getVersion(outcome.stdoutText ?? "") else { continue }
            if let held = best, !held.version.lexicographicallyPrecedes(version) { continue }
            best = (candidate, version)
        }

        return best?.cli
    }

    static func getVersion(_ text: String) -> [Int]? {
        guard let token = text.split(whereSeparator: \.isWhitespace).first else { return nil }
        let parts = token.split(separator: ".").map { Int($0) }
        guard parts.count >= 2, !parts.contains(nil) else { return nil }

        return parts.compactMap { $0 }
    }
}
