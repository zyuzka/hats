import Foundation

struct SkippedCopy: Equatable {
    let path: String
    let reason: String
}

final class SkippedCopyNotes {
    static let codex = SkippedCopyNotes(operation: "codexCopy.skipped")

    private let operation: String
    private let journal: (String, [String: String]) -> Void
    private let lock = NSLock()
    private var written: [String: String] = [:]

    init(
        operation: String,
        journal: @escaping (String, [String: String]) -> Void = { Journal.log($0, $1) }
    ) {
        self.operation = operation
        self.journal = journal
    }

    func write(_ copy: SkippedCopy) {
        lock.lock()
        defer { lock.unlock() }
        guard written[copy.path] != copy.reason else { return }
        written[copy.path] = copy.reason
        journal(operation, [
            "path": copy.path,
            "reason": copy.reason,
        ])
    }

    func forget(_ path: String) {
        lock.lock()
        defer { lock.unlock() }
        written.removeValue(forKey: path)
    }
}
