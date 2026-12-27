struct ClaudeCopyNotes {
    let journal: (String, [String: String]) -> Void
    private var lastPath = NoteOnChange()
    private var lastFailedCommand = NoteOnChange()
    private var lastRefusal = NoteOnChange()

    init(journal: @escaping (String, [String: String]) -> Void) { self.journal = journal }

    mutating func write(choice copy: ClaudeCopy, because reason: String) {
        guard lastPath.shouldWrite(copy.path) else { return }
        journal("claudeCopy.chosen", [
            "path": copy.path,
            "reason": reason,
            "version": copy.version.isEmpty ? "unknown" : copy.version.map(String.init).joined(separator: "."),
        ])
    }

    mutating func write(_ failed: SkippedCopy, of arguments: [String]) {
        guard lastFailedCommand.shouldWrite(failed.text) else { return }
        journal("claudeCopy.commandFailed", [
            "command": arguments.joined(separator: " "),
            "path": failed.path,
            "reason": failed.reason,
        ])
    }

    mutating func write(everyFailure refused: [SkippedCopy], of arguments: [String]) {
        let reasons = refused.map(\.text).joined(separator: "\n")
        guard lastRefusal.shouldWrite(reasons) else { return }
        journal("claudeCopy.allFailed", [
            "command": arguments.joined(separator: " "),
            "reasons": reasons,
        ])
    }

    mutating func forgetTheChoice() { lastPath.clear() }

    mutating func forgetTheFailures() {
        lastFailedCommand.clear()
        lastRefusal.clear()
    }
}
