import Foundation

struct CodexLook {
    private var unanswered: [SkippedCopy] = []
    private var answered: String?
    private var timedOut: Set<String> = []
    private var refused: Set<String> = []

    mutating func findAnswering(_ targets: [CodexPluginTarget], in world: PluginWorld) -> CodexPluginTarget? {
        for target in targets where !timedOut.contains(target.cli) && !refused.contains(target.cli) {
            if let trouble = world.findOwnerTrouble(target.cli) {
                refused.insert(target.cli)
                unanswered.append(SkippedCopy(path: target.cli, reason: trouble))
                continue
            }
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

    func findFallback(among targets: [CodexPluginTarget]) -> CodexPluginTarget? {
        let startable = targets.filter { !refused.contains($0.cli) }
        if let target = startable.first(where: { !timedOut.contains($0.cli) }) { return target }
        guard var hung = startable.first else { return nil }
        let reason = unanswered.first { $0.path == hung.cli }?.reason ?? "no answer"
        hung.trouble = "\(hung.cli): \(reason)"

        return hung
    }

    func write(to notes: SkippedCopyNotes) {
        if let answered { notes.forget(answered) }
        unanswered.forEach(notes.write)
    }
}
