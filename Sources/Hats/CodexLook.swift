import Foundation

struct CodexLook {
    private var unanswered: [SkippedCopy] = []
    private var answered: String?
    private var timedOut: Set<String> = []

    mutating func findAnswering(_ targets: [CodexPluginTarget], in world: PluginWorld) -> CodexPluginTarget? {
        for target in targets where !timedOut.contains(target.cli) {
            let outcome = world.run(target.createLine(
                ClaudeCopy.versionArguments,
                seconds: CodexPluginTargets.versionSeconds
            ))
            unanswered.removeAll { $0.path == target.cli }
            guard outcome.end != .exited(0) else {
                answered = target.cli
                return target
            }
            if outcome.end == .timedOut { timedOut.insert(target.cli) }
            unanswered.append(SkippedCopy(path: target.cli, reason: outcome.trouble ?? "no answer"))
        }

        return nil
    }

    func write(to notes: SkippedCopyNotes) {
        if let answered { notes.forget(answered) }
        unanswered.forEach(notes.write)
    }
}
