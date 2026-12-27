import Foundation

struct CodexLook {
    private var unanswered: [SkippedCopy] = []
    private var answered: String?
    private var timedOut: Set<String> = []
    private var refused: Set<String> = []

    mutating func findAnswering(_ targets: [CodexPluginTarget], in world: PluginWorld) -> CodexPluginTarget? {
        for target in targets where !timedOut.contains(target.cli) && !refused.contains(target.cli) {
            let line = target.createLine(ClaudeCopy.versionArguments, seconds: CodexPluginTargets.versionSeconds)
            let answer = world.getVersionAnswer(to: line)
            unanswered.removeAll { $0.path == target.cli }
            guard case .refused(let copy, let cause) = answer else {
                answered = target.cli
                return target
            }
            if cause == .owner { refused.insert(target.cli) }
            if cause == .timedOut { timedOut.insert(target.cli) }
            unanswered.append(copy)
        }

        return nil
    }

    func findFallback(among targets: [CodexPluginTarget]) -> CodexPluginTarget? {
        let startable = targets.filter { !refused.contains($0.cli) }
        if let target = startable.first(where: { !timedOut.contains($0.cli) }) { return target }
        guard var target = startable.first else { return nil }
        target.hung = unanswered.first { $0.path == target.cli }

        return target
    }

    func write(to notes: SkippedCopyNotes) {
        if let answered { notes.forget(answered) }
        unanswered.forEach(notes.write)
    }
}
